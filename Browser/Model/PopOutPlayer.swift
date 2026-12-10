import AppKit
import WebKit

/// Picture in picture. Prefers Safari's native player (the system window shows only the video; needs
/// the private preference set in Space.configuration). Fallback: the tab's own web view moves into a
/// small floating panel with its main video styled to fill it. Closing the panel puts it back.
final class PopOutPlayer: NSObject, NSWindowDelegate {
    static let shared = PopOutPlayer()

    static let autoKey = "settings.autoPictureInPicture"

    private var panel: NSPanel?
    private weak var tab: BrowserTab?
    private var openedAutomatically = false
    private var selectionRevision = 0
    /// Tab whose video went into native picture in picture on its own, to bring back on return.
    private weak var autoNativeTab: BrowserTab?

    /// Automatic picture in picture, like Arc: leaving a tab whose video is playing pops it out, and
    /// coming back to that tab puts it back. Manually popped-out players stay until closed.
    func selectionChanged(from old: BrowserTab?, to new: BrowserTab?) {
        selectionRevision += 1
        let revision = selectionRevision
        if let new, new === tab, openedAutomatically { close() }
        if let new, new === autoNativeTab {
            autoNativeTab = nil
            Task { await native(new, enter: false) }
        }
        // Meetings never pop out on their own (Teams turned every screen into a mini window); they
        // stay live behind the page and the PiP button still opens one on request.
        guard let old, old !== new, old.webView != nil, !old.isPoppedOut, !old.isMeetingSite,
              UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true else { return }
        Task {
            guard (try? await old.webView?.evaluateJavaScript(Self.playingVideoScript)) as? Bool == true,
                  revision == selectionRevision, old.webView != nil, !old.isPoppedOut else { return }
            switch await native(old, enter: true) {
            case "on":
                if revision == selectionRevision { autoNativeTab = old }
                else { await native(old, enter: false) }
            case "unsupported":
                guard revision == selectionRevision else { return }
                open(old); openedAutomatically = true
            default: break
            }
        }
    }

    /// Enters (true), leaves (false) or toggles (nil) native picture in picture for the tab's main
    /// video. Returns "on", "off", "none" (no video) or "unsupported" (use the panel instead).
    @discardableResult
    private func native(_ tab: BrowserTab, enter: Bool?) async -> String {
        guard let webView = tab.webView else { return "none" }
        let result = try? await webView.callAsyncJavaScript(Self.nativeScript, arguments: ["enter": enter ?? NSNull()],
                                                            contentWorld: .page)
        return result as? String ?? "unsupported"
    }

    private static let nativeScript = """
    const videos = [...document.querySelectorAll('video')];
    const v = videos.find(x => x.webkitPresentationMode === 'picture-in-picture') || videos.find(x => !x.paused)
      || videos.sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
    if (!v) return 'none';
    if (!v.webkitSupportsPresentationMode || !v.webkitSupportsPresentationMode('picture-in-picture')) return 'unsupported';
    const on = v.webkitPresentationMode === 'picture-in-picture';
    const want = enter === null ? !on : enter;
    if (want === on) return want ? 'on' : 'off';
    const target = want ? 'picture-in-picture' : 'inline';
    v.webkitSetPresentationMode(target);
    // WebKit can drop the request without an error: report what happened, so a refused pop-out
    // falls back to the panel instead of leaving no player at all.
    const deadline = Date.now() + 1500;
    while (v.webkitPresentationMode !== target && Date.now() < deadline) await new Promise(r => setTimeout(r, 50));
    if (v.webkitPresentationMode !== target) return want ? 'unsupported' : 'on';
    return want ? 'on' : 'off';
    """

    /// A visible video that is actually playing (not audio-only pages, not muted autoplay previews).
    private static let playingVideoScript = """
    [...document.querySelectorAll('video')].some(v => !v.paused && !v.ended && !v.muted && v.readyState > 2 && v.videoWidth > 0)
    """

    func toggle(_ tab: BrowserTab) {
        selectionRevision += 1
        if self.tab === tab { return close() }
        if tab.isMeetingSite { open(tab); return }
        Task {
            if await native(tab, enter: nil) == "unsupported" { open(tab) }
            if autoNativeTab === tab { autoNativeTab = nil } // a manual toggle wins over auto return
        }
    }

    func open(_ tab: BrowserTab) {
        guard self.tab !== tab, let webView = tab.webView else { return }
        close()
        DeveloperTools.close(webView)
        let size = tab.isMeetingSite ? NSSize(width: 640, height: 420) : NSSize(width: 480, height: 270)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let panel = NSPanel(contentRect: NSRect(x: screen.maxX - size.width - 20, y: screen.minY + 20,
                                                width: size.width, height: size.height),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.animationBehavior = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .none : .utilityWindow
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.title = tab.displayTitle
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        if !tab.isMeetingSite { panel.contentAspectRatio = size }
        panel.minSize = NSSize(width: 360, height: 240)
        panel.backgroundColor = .black
        panel.delegate = self

        tab.isPoppedOut = true // the main window lets go of this web view
        webView.removeFromSuperview()
        webView.alphaValue = 1
        panel.contentView = webView
        // Meetings need their participant grid and call controls, including audio-only calls.
        if !tab.isMeetingSite { webView.evaluateJavaScript(Self.fillScript) }
        panel.orderFrontRegardless()
        self.panel = panel
        self.tab = tab
        openedAutomatically = false
    }

    #if DEBUG
    /// Snapshot hook: finds the tab that owns a web view via the app's store.
    static var debugStore: BrowserStore?
    static func debugTab(for webView: WKWebView) -> BrowserTab? { debugStore?.tab(for: webView) }
    #endif

    func close() {
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === self.panel else { return }
        if let webView = panel.contentView as? WKWebView {
            webView.evaluateJavaScript(Self.restoreScript)
            panel.contentView = nil
        }
        tab?.viewAttachmentRevision += 1
        tab?.isPoppedOut = false // the main window takes the web view back on its next update
        self.panel = nil
        tab = nil
    }

    /// Pins the largest video over the whole viewport with native controls, neutralising ancestors
    /// that would trap a fixed element (transforms, containment, stacking).
    private static let fillScript = """
    (() => {
      const videos = [...document.querySelectorAll('video')];
      if (!videos.length) return false;
      const v = videos.find(x => !x.paused) || videos.sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
      v.dataset.browserPip = v.controls ? 'c' : '1';
      v.controls = true;
      for (let e = v.parentElement; e; e = e.parentElement) e.dataset.browserPipAncestor = '1';
      const s = document.createElement('style');
      s.id = 'browser-pip-style';
      s.textContent = `[data-browser-pip-ancestor]{transform:none!important;filter:none!important;contain:none!important;z-index:auto!important;will-change:auto!important}
        video[data-browser-pip]{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;z-index:2147483647!important;background:#000!important;object-fit:contain!important;visibility:visible!important}
        body *:not([data-browser-pip-ancestor]):not([data-browser-pip]){visibility:hidden!important}
        html,body{overflow:hidden!important;background:#000!important}`;
      document.documentElement.appendChild(s);
      return true;
    })()
    """

    private static let restoreScript = """
    (() => {
      document.getElementById('browser-pip-style')?.remove();
      document.querySelectorAll('[data-browser-pip-ancestor]').forEach(e => delete e.dataset.browserPipAncestor);
      const v = document.querySelector('video[data-browser-pip]');
      if (v) { v.controls = v.dataset.browserPip === 'c'; delete v.dataset.browserPip; }
    })()
    """
}
