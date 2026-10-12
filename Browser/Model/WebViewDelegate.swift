import AppKit
import WebKit

/// Shared WebKit delegate for every tab: popups, modifier-clicks, file pickers and JS panels.
final class WebViewDelegate: NSObject, WKUIDelegate, WKNavigationDelegate {
    weak var store: BrowserStore?

    // MARK: WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let store else { return nil }
        let popup = WKWebView(frame: .zero, configuration: configuration)
        let tab = BrowserTab(url: navigationAction.request.url)
        tab.attach(popup, delegate: self)
        store.insert(tab, after: store.tab(for: webView), select: true)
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
        _ = await alert(message, host: frame.request.url?.host(), buttons: ["OK"]).beginSheetModal(for: window)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard let window = webView.window else { return false }
        let panel = alert(message, host: frame.request.url?.host(), buttons: ["OK", "Cancel"])
        return await panel.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard let window = webView.window else { return nil }
        let panel = alert(prompt, host: frame.request.url?.host(), buttons: ["OK", "Cancel"])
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

    private func alert(_ message: String, host: String?, buttons: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = host ?? "This page says"
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Cmd-click or middle-click opens a background tab. On macOS WebKit reports
        // NSEvent button numbers here (middle = 2), unlike the iOS button mask.
        let wantsNewTab = navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 2
        if wantsNewTab, navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url, let store {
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

/// Saves downloads straight into ~/Downloads without prompting.
final class Downloads: NSObject, WKDownloadDelegate {
    static let shared = Downloads()

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var url = folder.appending(path: suggestedFilename)
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            n += 1
            url = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
        }
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        NSSound(named: "Glass")?.play()
    }
}
