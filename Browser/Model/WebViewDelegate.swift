import AppKit
import WebKit

/// Shared WebKit delegate for every tab: popups, modifier-clicks, file pickers and JS panels.
final class WebViewDelegate: NSObject, WKUIDelegate, WKNavigationDelegate {
    weak var store: BrowserStore?

    // MARK: WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let store else { return nil }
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
        store.insert(tab, after: opener, select: true)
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

    /// Titled with the frame's origin, not its URL: an about:blank or data: frame can't pose as its parent.
    private func alert(_ message: String, host: String, buttons: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = host.isEmpty ? "This page says" : host
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert
    }

    // MARK: External apps

    /// Schemes WebKit loads itself; anything else (mailto:, msteams:, zoommtg:…) belongs to another app.
    private static let webSchemes: Set<String> = ["http", "https", "about", "blob", "data", "file", "javascript"]

    static func isExternal(_ url: URL) -> Bool {
        url.scheme.map { !webSchemes.contains($0.lowercased()) } ?? false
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
        alert.messageText = "Open in \(name)?"
        alert.informativeText = "\(webView.url?.host() ?? "This page") wants to open \(name)."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        Task {
            if await alert.beginSheetModal(for: window) == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if let url = navigationAction.request.url, Self.isExternal(url) {
            openExternally(url, from: webView, userClicked: navigationAction.navigationType == .linkActivated)
            return .cancel
        }
        if navigationAction.shouldPerformDownload { return .download }
        // Cmd-click or middle-click opens a background tab. On macOS WebKit reports
        // NSEvent button numbers here (middle = 2), unlike the iOS button mask.
        let wantsNewTab = navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 2
        if wantsNewTab, navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased()), let store {
            store.insert(BrowserTab(url: url), after: store.tab(for: webView), select: false)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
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
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        SitePermissions.shared.applyZoom(to: webView)
        guard let store else { return }
        Task { await Favicons.refresh(webView, in: store) }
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

enum DownloadState { case running, finished, failed }

@Observable
final class DownloadItem: Identifiable {
    let id = UUID()
    let filename: String
    let destination: URL
    var state = DownloadState.running
    /// Nil while the total size is unknown.
    var fraction: Double?

    init(filename: String, destination: URL) {
        self.filename = filename
        self.destination = destination
    }
}

/// Saves downloads straight into ~/Downloads without prompting and lists them, newest first.
@Observable
final class Downloads: NSObject, WKDownloadDelegate {
    static let shared = Downloads()
    static let limit = 20

    private(set) var items: [DownloadItem] = []
    var hasActive: Bool { items.contains { $0.state == .running } }

    @ObservationIgnored private var active: [ObjectIdentifier: (item: DownloadItem, observation: NSKeyValueObservation)] = [:]
    /// Paths handed to downloads still in flight, so two same-named files can't pick the same one.
    @ObservationIgnored private var reserved: Set<String> = []

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var url = folder.appending(path: Self.safeFilename(suggestedFilename))
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) || reserved.contains(url.path) {
            n += 1
            url = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
        }
        reserved.insert(url.path)

        let item = DownloadItem(filename: url.lastPathComponent, destination: url)
        let observation = Self.observe(download.progress) { [weak item] fraction in
            Task { @MainActor in
                if let item, item.state == .running, item.fraction != fraction { item.fraction = fraction }
            }
        }
        active[ObjectIdentifier(download)] = (item, observation)
        items.insert(item, at: 0)
        // Forget the oldest settled entries past the limit; running ones always stay.
        let settled = items.filter { $0.state != .running }.dropFirst(Self.limit).map(\.id)
        items.removeAll { settled.contains($0.id) }
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let item = active[ObjectIdentifier(download)]?.item {
            Self.quarantine(item.destination, from: download.originalRequest?.url, page: download.webView?.url)
        }
        settle(download, as: .finished)
        NSSound(named: "Glass")?.play()
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        settle(download, as: .failed)
    }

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
                                         kLSQuarantineAgentNameKey as String: "Browser"]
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

    /// Nonisolated so the KVO callback carries no main-actor assumption: progress may change on any thread.
    /// Reports whole percents only (nil while the size is unknown) to keep UI updates rare.
    nonisolated private static func observe(_ progress: Progress,
                                            _ update: @escaping @Sendable (Double?) -> Void) -> NSKeyValueObservation {
        progress.observe(\.fractionCompleted, options: [.initial]) { progress, _ in
            update(progress.totalUnitCount > 0 ? (progress.fractionCompleted * 100).rounded() / 100 : nil)
        }
    }

    private func settle(_ download: WKDownload, as state: DownloadState) {
        guard let (item, _) = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        reserved.remove(item.destination.path)
        item.state = state
        if state == .finished { item.fraction = 1 }
    }
}
