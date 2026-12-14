import AppKit
import WebKit
import UniformTypeIdentifiers

/// Shared WebKit delegate for every tab: popups, modifier-clicks, file pickers and JS panels.
final class WebViewDelegate: NSObject, WKUIDelegate, WKNavigationDelegate {
    weak var store: BrowserStore?

    /// Allowed hosts for HTTP navigations during this session (user chose "Continue to HTTP site").
    var allowedHTTPHosts: Set<String> = []
    /// Hosts upgraded to HTTPS in-flight, mapped to original HTTP URL for fallback.
    var upgradedHosts: [String: URL] = [:]

    static let httpsOnlyKey = "settings.httpsOnly"
    static var isHTTPSOnly: Bool {
        UserDefaults.standard.object(forKey: httpsOnlyKey) as? Bool ?? true
    }

    // MARK: WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let store else { return nil }
        if LinkPreviewGesture.previewNavigation(navigationAction, in: webView) { return nil }
        if let url = navigationAction.request.url, Self.isExternal(url) {
            openExternally(url, from: webView, userClicked: navigationAction.navigationType == .linkActivated)
            return nil
        }
        // Popups stay tabs, built on WebKit's copy of the opener's configuration (same Space, same user agent).
        let popup = WKWebView(frame: .zero, configuration: configuration)
        let tab = BrowserTab(url: navigationAction.request.url)
        let opener = store.tab(for: webView)
        tab.openerID = opener?.id
        tab.attach(popup, delegate: self)
        // A target="_blank" link opened with Cmd or the middle button stays in the background too.
        store.insert(tab, after: opener, select: !Self.wantsBackgroundTab(navigationAction))
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let store, let tab = store.tab(for: webView) else { return }
        store.close(tab)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        guard let window = webView.window else { return nil }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    // JS dialogs are window sheets, never app-modal, and tabs that aren't on screen
    // (no window) get the default answer so a background page can't block the browser.

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        guard let window = webView.window else { return }
        _ = await alert(message, host: frame.securityOrigin.host, buttons: ["OK"]).beginSheetModal(for: window)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard let window = webView.window else { return false }
        let panel = alert(message, host: frame.securityOrigin.host, buttons: ["OK", "Cancel"])
        return await panel.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard let window = webView.window else { return nil }
        let panel = alert(prompt, host: frame.securityOrigin.host, buttons: ["OK", "Cancel"])
        let field = NSTextField(string: defaultText ?? "")
        field.frame.size.width = 260
        panel.accessoryView = field
        return await panel.beginSheetModal(for: window) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    /// Stored per-host choices answer directly; anything undecided falls back to WebKit's own prompt.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        SitePermissions.shared.permission(for: type, host: origin.host.lowercased())
    }

    /// Location: WebKit asks the user itself, per site (macOS 27 lets the app take part; older ones prompt anyway).
    @available(macOS 27.0, *)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo) async -> WKPermissionDecision {
        webView.window == nil ? .deny : .prompt
    }

    /// Titled with the frame's origin, not its URL: an about:blank or data: frame can't pose as its parent.
    private func alert(_ message: String, host: String, buttons: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = host.isEmpty ? String(localized: "This page says") : host
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: NSLocalizedString($0, comment: "JavaScript dialog button")) }
        return alert
    }

    // MARK: External apps

    /// Schemes WebKit loads itself; anything else (mailto:, msteams:, zoommtg:…) belongs to another app.
    private static let webSchemes: Set<String> = ["http", "https", "about", "blob", "data", "file", "javascript"]

    static func isExternal(_ url: URL) -> Bool {
        url.scheme.map { !webSchemes.contains($0.lowercased()) } ?? false
    }

    static func isPrivateOrLocal(host: String) -> Bool {
        let lower = host.lowercased()
        if lower == "localhost" || lower.hasSuffix(".local") || lower == "127.0.0.1" || lower == "::1" {
            return true
        }
        let parts = lower.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, let o0 = UInt8(parts[0]), let o1 = UInt8(parts[1]),
           let _ = UInt8(parts[2]), let _ = UInt8(parts[3]) {
            if o0 == 127 { return true }
            if o0 == 10 { return true }
            if o0 == 172 && (16...31).contains(o1) { return true }
            if o0 == 192 && o1 == 168 { return true }
            if o0 == 169 && o1 == 254 { return true }
        }
        return false
    }

    /// mailto:/tel: links open on a click; any other app, or a page opening one by script, needs a yes.
    /// Only the on-screen tab may ask, one sheet at a time, so pages can't pile up prompts.
    private func openExternally(_ url: URL, from webView: WKWebView, userClicked: Bool) {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }
        if userClicked, ["mailto", "tel"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
            return
        }
        guard let window = webView.window, window.attachedSheet == nil else { return }
        let name = app.deletingPathExtension().lastPathComponent
        let alert = NSAlert()
        alert.messageText = String(localized: "Open in \(name)?")
        alert.informativeText = String(localized: "\(webView.url?.host() ?? String(localized: "This page")) wants to open \(name).")
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        Task {
            if await alert.beginSheetModal(for: window) == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        await TrackerBlocker.shared.prepare()
        // Includes popups and extension-created configurations; never removes other blockers.
        TrackerBlocker.shared.install(on: webView.configuration.userContentController)
        // JavaScript follows the destination site's choice (Settings › Websites, or the lock popover).
        if navigationAction.targetFrame?.isMainFrame != false {
            preferences.allowsContentJavaScript = SitePermissions.shared.allowsJavaScript(SitePermissions.host(of: navigationAction.request.url))
        }
        return (await policy(for: navigationAction, in: webView), preferences)
    }

    private func policy(for navigationAction: WKNavigationAction, in webView: WKWebView) async -> WKNavigationActionPolicy {
        if let url = navigationAction.request.url, Self.isExternal(url) {
            openExternally(url, from: webView, userClicked: navigationAction.navigationType == .linkActivated)
            return .cancel
        }
        if navigationAction.shouldPerformDownload { return .download }
        if LinkPreviewGesture.previewNavigation(navigationAction, in: webView) { return .cancel }

        // Clicked links drop ad/analytics tags (utm_*, fbclid, gclid…). Only clicks: a server that
        // redirects back with its tags must not loop.
        if BrowserSettings.cleanLinks, navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url, let clean = AddressInput.cleaned(url) {
            webView.load(URLRequest(url: clean))
            return .cancel
        }

        if let url = navigationAction.request.url,
           Self.isHTTPSOnly,
           url.scheme?.lowercased() == "http",
           // Only this view's own main frame: a nil target is a new window, which gets upgraded
           // when it navigates in the web view WebKit creates for it.
           navigationAction.targetFrame?.isMainFrame == true,
           let host = url.host(),
           !Self.isPrivateOrLocal(host: host),
           !allowedHTTPHosts.contains(host.lowercased()) {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.scheme = "https"
            if let httpsURL = components?.url {
                upgradedHosts[host.lowercased()] = url
                webView.load(URLRequest(url: httpsURL))
                return .cancel
            }
        }

        if Self.wantsBackgroundTab(navigationAction), navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased()), let store {
            store.insert(BrowserTab(url: url), after: store.tab(for: webView), select: false)
            return .cancel
        }
        return .allow
    }

    /// Cmd-click or middle-click. WebKit has reported the middle button both as the NSEvent number (2)
    /// and, on macOS 27, as the button mask (4); 2 in the mask is the right button, which never follows links.
    static func wantsBackgroundTab(_ action: WKNavigationAction) -> Bool {
        action.modifierFlags.contains(.command) || action.buttonNumber == 2 || action.buttonNumber == 4
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }

    // The native PDF toolbar delivers the loaded document through this WebKit SPI, not WKDownload.
    @objc(_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:)
    func savePDF(_ webView: WKWebView, data: Data, filename: String, mimeType: String, source: URL?) {
        guard mimeType.lowercased() == "application/pdf" else { return }
        let name = filename.lowercased().hasSuffix(".pdf") ? filename : filename + ".pdf"
        let page = webView.url
        let window = webView.window
        Task { await Downloads.shared.savePDF(data, name: name, source: source, page: page, window: window) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = Downloads.shared
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = Downloads.shared
    }

    // Zoom is reapplied at commit so the page draws at its size, and again at finish in case
    // a same-document navigation changed host without a commit.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        SitePermissions.shared.applyZoom(to: webView)
        ElementZapper.shared.applyBackground(to: webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let host = webView.url?.host()?.lowercased() {
            upgradedHosts.removeValue(forKey: host)
        }
        SitePermissions.shared.applyZoom(to: webView)
        guard let store, let tab = store.tab(for: webView) else { return }
        if tab.isMuted { tab.applyMute() }
        Translator.shared.pageChanged(tab)
        // Private windows keep no icons on disk.
        if !store.isPrivate { Task { await Favicons.refresh(webView, in: store) } }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        handleNavigationFailure(webView: webView, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        handleNavigationFailure(webView: webView, error: error)
    }

    private func handleNavigationFailure(webView: WKWebView, error: any Error) {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return }
        let tlsOrConnectionErrors = [
            NSURLErrorCannotConnectToHost,
            NSURLErrorCannotFindHost,
            NSURLErrorSecureConnectionFailed,
            NSURLErrorServerCertificateHasBadDate,
            NSURLErrorServerCertificateUntrusted,
            NSURLErrorServerCertificateHasUnknownRoot,
            NSURLErrorServerCertificateNotYetValid,
            NSURLErrorClientCertificateRejected,
            NSURLErrorClientCertificateRequired,
            NSURLErrorTimedOut
        ]
        guard tlsOrConnectionErrors.contains(nsError.code) else { return }
        guard let failingURL = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? webView.url,
              let host = failingURL.host()?.lowercased(),
              let originalHttpURL = upgradedHosts.removeValue(forKey: host) else { return }

        guard let window = webView.window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Secure Connection Not Available")
        alert.informativeText = String(localized: "The site “\(host)” does not support HTTPS. Loading this site over HTTP may expose your information to attackers.")
        alert.addButton(withTitle: String(localized: "Continue to HTTP site"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        Task { @MainActor in
            let response = await alert.beginSheetModal(for: window)
            if response == .alertFirstButtonReturn {
                self.allowedHTTPHosts.insert(host)
                webView.load(URLRequest(url: originalHttpURL))
            }
        }
    }

    /// A visible tab reloads once its process dies; background tabs just unload, so memory
    /// reclaimed by the system stays reclaimed and a crash-looping page can't spin forever.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let tab = store?.tab(for: webView) else { return }
        if webView.window != nil, Date().timeIntervalSince(tab.lastCrashReload) > 10 {
            tab.lastCrashReload = Date()
            webView.reload()
        } else {
            tab.unload()
        }
    }
}

enum DownloadState { case running, paused, finished, failed, cancelled }

@Observable
final class DownloadItem: Identifiable {
    let id = UUID()
    let filename: String
    let destination: URL
    var state = DownloadState.running
    /// Bytes written so far, and the expected size (nil while the server hasn't said).
    var received: Int64 = 0
    var total: Int64?
    /// Smoothed bytes per second while running.
    var speed: Double = 0
    /// What WebKit needs to continue a paused (or dropped) download.
    @ObservationIgnored var resumeData: Data?

    init(filename: String, destination: URL) {
        self.filename = filename
        self.destination = destination
    }

    /// Nil while the total size is unknown.
    var fraction: Double? {
        if state == .finished { return 1 }
        guard let total, total > 0 else { return nil }
        return min(1, Double(received) / Double(total))
    }

    /// Nil until there is a size and a measured speed to estimate from.
    var secondsRemaining: Double? {
        guard state == .running, let total, speed > 1 else { return nil }
        return max(0, Double(total - received)) / speed
    }
}

/// Saves downloads straight into ~/Downloads without prompting and lists them, newest first.
@Observable
final class Downloads: NSObject, WKDownloadDelegate {
    static let shared = Downloads()
    static let limit = 100
    /// Any live web view: WebKit resumes downloads through one.
    @ObservationIgnored weak var resumer: WKWebView?

    private(set) var items: [DownloadItem] = []
    var hasActive: Bool { items.contains { $0.state == .running } }

    @ObservationIgnored private var active: [ObjectIdentifier: (item: DownloadItem, download: WKDownload)] = [:]
    /// Samples every running download's progress twice a second (cheaper than KVO on every chunk).
    @ObservationIgnored private var ticker: Timer?
    /// Paths handed to downloads still in flight, so two same-named files can't pick the same one.
    @ObservationIgnored private var reserved: Set<String> = []

    static let askWhereToSaveKey = "settings.askWhereToSaveDownloads"

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        guard let (item, _) = await reserve(suggestedFilename, window: download.webView?.window) else { return nil }
        if let webView = download.webView { resumer = webView }
        active[ObjectIdentifier(download)] = (item, download)
        startTicker()
        record(item)
        return item.destination
    }

    func savePDF(_ data: Data, name: String, source: URL?, page: URL?, window: NSWindow?) async {
        guard let (item, confirmed) = await reserve(name, window: window, pdf: true) else { return }
        let url = item.destination
        defer { reserved.remove(url.path) }
        do {
            let options: Data.WritingOptions = confirmed ? .atomic : .withoutOverwriting
            try await Task.detached(priority: .userInitiated) {
                try data.write(to: url, options: options)
            }.value
            Self.quarantine(url, from: source, page: page)
            item.received = Int64(data.count)
            item.total = item.received
            item.state = .finished
            NSSound(named: "Glass")?.play()
        } catch {
            item.state = .failed
            NSAlert(error: error).runModal()
        }
        record(item)
    }

    private func reserve(_ suggestedFilename: String, window: NSWindow?, pdf: Bool = false) async -> (DownloadItem, Bool)? {
        let askWhereToSave = UserDefaults.standard.bool(forKey: Self.askWhereToSaveKey)
        let destinationURL: URL
        if askWhereToSave {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = Self.safeFilename(suggestedFilename)
            panel.canCreateDirectories = true
            panel.directoryURL = BrowserSettings.downloadFolder
            if pdf { panel.allowedContentTypes = [.pdf] }
            let window = window ?? NSApp.keyWindow ?? NSApp.mainWindow
            let modalResponse: NSApplication.ModalResponse
            if let window {
                modalResponse = await panel.beginSheetModal(for: window)
            } else {
                modalResponse = panel.runModal()
            }
            guard modalResponse == .OK, let chosen = panel.url else { return nil }
            destinationURL = chosen
        } else {
            let folder = BrowserSettings.downloadFolder
            var url = folder.appending(path: Self.safeFilename(suggestedFilename))
            let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
            var n = 1
            while FileManager.default.fileExists(atPath: url.path) || reserved.contains(url.path) {
                n += 1
                url = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            }
            destinationURL = url
        }
        reserved.insert(destinationURL.path)

        let item = DownloadItem(filename: destinationURL.lastPathComponent, destination: destinationURL)
        return (item, askWhereToSave)
    }

    private func record(_ item: DownloadItem) {
        items.insert(item, at: 0)
        // Forget the oldest settled entries past the limit; running ones always stay.
        let settled = items.filter { $0.state != .running }.dropFirst(Self.limit).map(\.id)
        items.removeAll { settled.contains($0.id) }
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let item = active[ObjectIdentifier(download)]?.item {
            Self.quarantine(item.destination, from: download.originalRequest?.url, page: download.webView?.url)
        }
        settle(download, as: .finished)
        NSSound(named: "Glass")?.play()
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        // A dropped connection keeps its progress: Resume continues where it stopped.
        if let item = active[ObjectIdentifier(download)]?.item { item.resumeData = resumeData }
        settle(download, as: .failed)
    }

    func pause(_ item: DownloadItem) {
        guard let (key, entry) = active.first(where: { $0.value.item === item }) else { return }
        resumer = resumer ?? entry.download.webView
        settle(key, as: .paused)
        entry.download.cancel { data in
            Task { @MainActor in item.resumeData = data }
        }
    }

    func resume(_ item: DownloadItem) {
        guard let data = item.resumeData, let webView = resumer else { return }
        item.resumeData = nil
        item.state = .running
        reserved.insert(item.destination.path)
        webView.resumeDownload(fromResumeData: data) { download in
            download.delegate = self
            self.active[ObjectIdentifier(download)] = (item, download)
            self.startTicker()
        }
    }

    var canResume: Bool { resumer != nil }

    /// One plain file name inside ~/Downloads: no path separators, no hidden or ".." names.
    static func safeFilename(_ suggested: String) -> String {
        let name = suggested.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        return name.isEmpty ? "download" : name
    }

    /// WebKit's network process normally quarantines downloads itself; this covers any it didn't,
    /// so Gatekeeper always checks downloaded apps and scripts before they first run.
    private static func quarantine(_ file: URL, from source: URL?, page: URL?) {
        var file = file
        guard (try? file.resourceValues(forKeys: [.quarantinePropertiesKey]))?.quarantineProperties == nil else { return }
        var properties: [String: Any] = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
                                         kLSQuarantineAgentNameKey as String: "Eclipse"]
        properties[kLSQuarantineDataURLKey as String] = source
        properties[kLSQuarantineOriginURLKey as String] = page
        var values = URLResourceValues()
        values.quarantineProperties = properties
        do { try file.setResourceValues(values) } catch { NSLog("%@", "Quarantine failed for \(file.path): \(error)") }
    }

    /// Removes finished and failed entries from the list; files on disk are untouched.
    func clear() {
        items.removeAll { $0.state != .running }
    }

    /// Stops the transfer and deletes the partial file (its path was reserved for it, nothing else lives there).
    func cancel(_ item: DownloadItem) {
        guard let (key, entry) = active.first(where: { $0.value.item === item }) else {
            // Paused: nothing in flight, just drop the partial file.
            guard item.state == .paused else { return }
            item.state = .cancelled
            item.resumeData = nil
            try? FileManager.default.removeItem(at: item.destination)
            return
        }
        settle(key, as: .cancelled)
        entry.download.cancel { _ in
            Task { @MainActor in try? FileManager.default.removeItem(at: item.destination) }
        }
    }

    private static let tick = 0.5

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { _ in
            MainActor.assumeIsolated { Downloads.shared.sample() }
        }
    }

    private func sample() {
        for (item, download) in active.values {
            let progress = download.progress
            let received = max(0, progress.completedUnitCount)
            let rate = Double(received - item.received) / Self.tick
            // Exponential smoothing so the speed (and time left) doesn't jump with every chunk.
            item.speed = item.speed == 0 ? rate : item.speed * 0.8 + rate * 0.2
            item.received = received
            item.total = progress.totalUnitCount > 0 ? progress.totalUnitCount : nil
        }
        if active.isEmpty { ticker?.invalidate(); ticker = nil }
    }

    private func settle(_ download: WKDownload, as state: DownloadState) {
        settle(ObjectIdentifier(download), as: state)
    }

    private func settle(_ key: ObjectIdentifier, as state: DownloadState) {
        guard let (item, download) = active.removeValue(forKey: key) else { return }
        reserved.remove(item.destination.path)
        item.received = max(item.received, download.progress.completedUnitCount)
        item.speed = 0
        if state == .finished { item.total = item.received }
        item.state = state
    }
}
