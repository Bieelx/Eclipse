import AppKit
import Darwin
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
    /// Where a pinned tab or Essential belongs; "Back to Pinned Page" and unloading return it here.
    var pinnedURL: URL?
    /// Muted by the user: every audio/video element on the page stays silent.
    var isMuted = false
    var isLoaded = false
    /// Camera or microphone in use (calls). Such tabs stay attached to the window in the background.
    var isCapturing = false
    /// Audio/video was playing when the user last left the tab; also kept attached.
    var isPlayingMedia = false
    /// Playing with sound right now: what the speaker badges show.
    var isAudible = false
    /// The web view currently lives in the floating picture-in-picture panel.
    var isPoppedOut = false
    /// A video of this page sits in the system's picture-in-picture window, playing or paused.
    var isInPictureInPicture = false
    /// Forces the host to reattach after a PiP round trip, even within one SwiftUI update.
    var viewAttachmentRevision = 0

    /// Background tabs that must keep running at full speed: calls and playing media. A web view
    /// removed from the window is treated by WebKit as hidden and gets throttled.
    // ponytail: keep loaded meeting sites resident, including idle chats, until closed. Replace
    // the host heuristic with call lifecycle detection before allowing silent calls to suspend.
    var keepsAlive: Bool { isLoaded && (isCapturing || isPlayingMedia || isInPictureInPicture || isMeetingSite) }

    var isMeetingSite: Bool {
        guard let host = url?.host()?.lowercased() else { return false }
        return host == "meet.google.com" || host == "teams.microsoft.com"
            || host == "teams.live.com" || host == "teams.cloud.microsoft"
            || host.hasSuffix(".teams.microsoft.com") || host.hasSuffix(".teams.cloud.microsoft")
    }

    /// WebKit has no public per-page RAM API. Guard this optional SPI and report unavailable on failure.
    var contentProcessID: Int32? {
        guard let webView, webView.responds(to: NSSelectorFromString("_webProcessIdentifier")),
              let number = webView.value(forKey: "_webProcessIdentifier") as? NSNumber,
              number.int32Value > 0 else { return nil }
        return number.int32Value
    }

    static func residentBytes(processID: Int32) -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(processID, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return info.pti_resident_size
    }

    /// Created lazily on first display so restored sessions cost no WebKit processes.
    @ObservationIgnored private(set) var webView: WKWebView?
    /// WebKit docks its inspector beside the page inside this host. Move and size the pair together.
    @ObservationIgnored private(set) var pageView: NSView?
    @ObservationIgnored private var didRecoverTeams = false
    @ObservationIgnored var lastCrashReload = Date.distantPast
    /// The tab whose window.open created this one; selected again when this popup closes.
    @ObservationIgnored var openerID: UUID?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    init(id: UUID = UUID(), url: URL?, title: String = "", pinnedURL: URL? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.pinnedURL = pinnedURL
    }

    /// A pinned tab that navigated somewhere else (another host, or another page on it).
    var hasLeftPinnedPage: Bool {
        guard let pinnedURL, let url else { return false }
        return url.host() != pinnedURL.host() || url.path() != pinnedURL.path()
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host() ?? String(localized: "New Tab")
    }

    /// Returns the live web view, creating and loading it on first use.
    func loadedWebView(configuration: WKWebViewConfiguration, delegate: WebViewDelegate) -> WKWebView {
        if let webView { return webView }
        let configuration = ExtensionManager.shared.webViewConfiguration(for: url) ?? configuration
        let webView = WKWebView(frame: .zero, configuration: configuration)
        attach(webView, delegate: delegate)
        if let url { loadWhenReady(url, in: webView) }
        return webView
    }

    func loadedPageView(configuration: WKWebViewConfiguration, delegate: WebViewDelegate) -> NSView {
        let webView = loadedWebView(configuration: configuration, delegate: delegate)
        let host = pageView! // attach creates both together
        // The same page returns here after picture in picture. During element full screen WebKit has
        // moved the web view into its own window and puts it back itself: taking it now (a pause
        // re-renders the panel) would leave the full-screen video black.
        if webView.superview !== host, webView.fullscreenState == .notInFullscreen {
            webView.frame = host.bounds
            webView.autoresizingMask = [.width, .height]
            host.addSubview(webView)
        }
        return host
    }

    /// Adopts a web view WebKit created for us (window.open / target=_blank).
    func attach(_ webView: WKWebView, delegate: WebViewDelegate) {
        self.webView = webView
        let host = PageHost(frame: webView.frame)
        webView.frame = host.bounds
        webView.autoresizingMask = [.width, .height]
        host.addSubview(webView)
        pageView = host
        isLoaded = true
        TrackerBlocker.shared.install(on: webView.configuration.userContentController)
        LinkPreviewGesture.shared.install(on: webView.configuration.userContentController)
        webView.uiDelegate = delegate
        webView.navigationDelegate = delegate
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.isInspectable = BrowserSettings.webInspector
        // WebKit posts these KVO changes on the main thread.
        observations = [
            webView.observe(\.title) { [weak self] wv, _ in
                MainActor.assumeIsolated {
                    guard let t = wv.title, !t.isEmpty else { return }
                    self?.title = t
                    if let u = wv.url, Self.recordsHistory(wv) { Library.shared.updateTitle(t, for: u) }
                }
            },
            webView.observe(\.url) { [weak self] wv, _ in
                MainActor.assumeIsolated {
                    guard let u = wv.url else { return }
                    self?.url = u
                    if let self, !self.didRecoverTeams, let recovery = AddressInput.teamsRecoveryURL(for: u) {
                        self.didRecoverTeams = true
                        // Defer out of KVO; one attempt per tab prevents an unsupported client loop.
                        Task { @MainActor [weak wv] in
                            guard let wv, wv.url == u else { return }
                            wv.load(URLRequest(url: recovery))
                        }
                    }
                    // URL changes include single-page-app navigations, which never "finish" loading.
                    if Self.recordsHistory(wv) { Library.shared.record(u, title: wv.title ?? "") }
                }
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

    private static func recordsHistory(_ webView: WKWebView) -> Bool {
        (webView.navigationDelegate as? WebViewDelegate)?.store?.isPrivate == false
    }

    private func updateCapture(_ webView: WKWebView) {
        isCapturing = webView.cameraCaptureState != .none || webView.microphoneCaptureState != .none
    }

    /// Asks WebKit whether this page is playing media right now.
    func refreshMediaState() async {
        guard let webView else { isPlayingMedia = false; isAudible = false; isInPictureInPicture = false; return }
        let playing = await webView.requestMediaPlaybackState() == .playing
        if playing != isPlayingMedia { isPlayingMedia = playing }
        // A video paused in picture in picture is still on screen: its page must stay loaded.
        let floating = await Self.hasPictureInPicture(webView)
        if floating != isInPictureInPicture { isInPictureInPicture = floating }
        // WebKit's "playing" also covers muted autoplay clips (GitHub, news sites): the badge needs
        // a media element that is actually making sound. Spotify keeps its audio out of the page, so
        // its own play button tells.
        let audible = playing ? ((try? await webView.evaluateJavaScript(Self.audibleScript, in: nil, contentWorld: .defaultClient)) as? Bool ?? false) : false
        if audible != isAudible { isAudible = audible }
    }

    // ponytail: main-frame videos only. WebKit's private _isPictureInPictureActive reads false for a
    // paused video, so it can't cover frames; inject into all frames if embedded players need this.
    private static func hasPictureInPicture(_ webView: WKWebView) async -> Bool {
        let script = "[...document.querySelectorAll('video')].some(v => v.webkitPresentationMode === 'picture-in-picture')"
        return (try? await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)) as? Bool ?? false
    }

    private static let audibleScript = """
        (() => {
          const spotify = document.querySelector('[data-testid="control-button-playpause"]');
          if (location.host === 'open.spotify.com' && spotify) return /pause|pausar/i.test(spotify.getAttribute('aria-label') || '');
          return [...document.querySelectorAll('video, audio')].some(m => !m.paused && !m.muted && m.volume > 0);
        })()
        """

    func load(_ url: URL) {
        self.url = url
        if let webView { loadWhenReady(url, in: webView) }
    }

    // Blank tabs get their first URL from submit(). Both paths must wait for the same cookies.
    private func loadWhenReady(_ url: URL, in webView: WKWebView) {
        Task {
            await SessionCookies.ready(webView.configuration.websiteDataStore)
            await TrackerBlocker.shared.prepare()
            guard self.webView === webView, self.url == url else { return }
            Self.load(url, in: webView)
        }
    }

    /// Local files need read access to their folder (images, styles next to an .html file).
    static func load(_ url: URL, in webView: WKWebView) {
        let url = AddressInput.teamsRecoveryURL(for: url) ?? url
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    /// Mutes every media element, including ones the page adds later. Web Audio isn't covered:
    /// WebKit has no public page-mute API.
    func applyMute() {
        let script = """
            (() => {
              const muted = \(isMuted);
              const apply = () => document.querySelectorAll('audio, video').forEach(m => { m.muted = muted; });
              apply();
              window.__eclipseMute?.disconnect();
              window.__eclipseMute = null;
              if (muted) {
                window.__eclipseMute = new MutationObserver(apply);
                window.__eclipseMute.observe(document.documentElement, { childList: true, subtree: true });
                document.addEventListener('play', e => { if (window.__eclipseMute) e.target.muted = true; }, true);
              }
            })()
            """
        webView?.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
    }

    /// Releases the web view and its content process; the tab reloads on next display.
    func unload() {
        if isPoppedOut { PopOutPlayer.shared.close() }
        isAudible = false
        observations = []
        isCapturing = false
        isPlayingMedia = false
        isInPictureInPicture = false
        if let webView { DeveloperTools.close(webView) }
        webView?.removeFromSuperview()
        pageView?.removeFromSuperview()
        pageView = nil
        webView = nil
        isLoaded = false
        isLoading = false
        progress = 0
    }
}
