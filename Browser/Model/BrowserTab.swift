import AppKit
import Observation
import WebKit

@Observable
final class BrowserTab: Identifiable {
    let id: UUID
    var url: URL? {
        didSet { if url?.host() != oldValue?.host() { favicon = nil } }
    }
    var title: String
    var favicon: NSImage?
    var isLoading = false
    var progress = 0.0
    var canGoBack = false
    var canGoForward = false
    var lastActive = Date()
    var isLoaded = false
    /// Camera or microphone in use (calls). Such tabs stay attached to the window in the background.
    var isCapturing = false
    /// Audio/video was playing when the user last left the tab; also kept attached.
    var isPlayingMedia = false
    /// The web view currently lives in the floating picture-in-picture panel.
    var isPoppedOut = false

    /// Background tabs that must keep running at full speed: calls and playing media. A web view
    /// removed from the window is treated by WebKit as hidden and gets throttled.
    var keepsAlive: Bool { isLoaded && (isCapturing || isPlayingMedia) }

    /// Created lazily on first display so restored sessions cost no WebKit processes.
    @ObservationIgnored private(set) var webView: WKWebView?
    @ObservationIgnored var lastCrashReload = Date.distantPast
    /// The tab whose window.open created this one; selected again when this popup closes.
    @ObservationIgnored var openerID: UUID?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    init(id: UUID = UUID(), url: URL?, title: String = "") {
        self.id = id
        self.url = url
        self.title = title
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host() ?? "New Tab"
    }

    /// Returns the live web view, creating and loading it on first use.
    func loadedWebView(configuration: WKWebViewConfiguration, delegate: WebViewDelegate) -> WKWebView {
        if let webView { return webView }
        let configuration = ExtensionManager.shared.webViewConfiguration(for: url) ?? configuration
        let webView = WKWebView(frame: .zero, configuration: configuration)
        attach(webView, delegate: delegate)
        // Load on the next turn so KVO changes don't land in the middle of a SwiftUI update.
        if let url { DispatchQueue.main.async { webView.load(URLRequest(url: url)) } }
        return webView
    }

    /// Adopts a web view WebKit created for us (window.open / target=_blank).
    func attach(_ webView: WKWebView, delegate: WebViewDelegate) {
        self.webView = webView
        isLoaded = true
        webView.uiDelegate = delegate
        webView.navigationDelegate = delegate
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        #if DEBUG
        webView.isInspectable = true
        #endif
        // WebKit posts these KVO changes on the main thread.
        observations = [
            webView.observe(\.title) { [weak self] wv, _ in
                MainActor.assumeIsolated { if let t = wv.title, !t.isEmpty { self?.title = t } }
            },
            webView.observe(\.url) { [weak self] wv, _ in
                MainActor.assumeIsolated { if let u = wv.url { self?.url = u } }
            },
            webView.observe(\.isLoading) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.isLoading = wv.isLoading }
            },
            webView.observe(\.estimatedProgress) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.progress = wv.estimatedProgress }
            },
            webView.observe(\.canGoBack) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.canGoBack = wv.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.canGoForward = wv.canGoForward }
            },
            webView.observe(\.cameraCaptureState) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.updateCapture(wv) }
            },
            webView.observe(\.microphoneCaptureState) { [weak self] wv, _ in
                MainActor.assumeIsolated { self?.updateCapture(wv) }
            },
        ]
    }

    private func updateCapture(_ webView: WKWebView) {
        isCapturing = webView.cameraCaptureState != .none || webView.microphoneCaptureState != .none
    }

    /// Asks WebKit whether this page is playing media right now.
    func refreshMediaState() async {
        guard let webView else { isPlayingMedia = false; return }
        isPlayingMedia = await webView.requestMediaPlaybackState() == .playing
    }

    func load(_ url: URL) {
        self.url = url
        webView?.load(URLRequest(url: url))
    }

    /// Releases the web view and its content process; the tab reloads on next display.
    func unload() {
        if isPoppedOut { PopOutPlayer.shared.close() }
        observations = []
        isCapturing = false
        isPlayingMedia = false
        webView?.removeFromSuperview()
        webView = nil
        isLoaded = false
        isLoading = false
        progress = 0
    }
}
