import AppKit
import WebKit

/// Picture in picture without private WebKit API: the tab's own web view moves into a small
/// floating panel and its main video is styled to fill it. Closing the panel puts it back.
final class PopOutPlayer: NSObject, NSWindowDelegate {
    static let shared = PopOutPlayer()

    private var panel: NSPanel?
    private weak var tab: BrowserTab?

    func toggle(_ tab: BrowserTab) {
        if self.tab === tab { close() } else { open(tab) }
    }

    func open(_ tab: BrowserTab) {
        guard let webView = tab.webView else { return }
        close()
        let size = NSSize(width: 480, height: 270)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let panel = NSPanel(contentRect: NSRect(x: screen.maxX - size.width - 20, y: screen.minY + 20,
                                                width: size.width, height: size.height),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.title = tab.displayTitle
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.contentAspectRatio = size
        panel.backgroundColor = .black
        panel.delegate = self

        tab.isPoppedOut = true // the main window lets go of this web view
        webView.removeFromSuperview()
        webView.alphaValue = 1
        panel.contentView = webView
        webView.evaluateJavaScript(Self.fillScript)
        panel.orderFrontRegardless()
        self.panel = panel
        self.tab = tab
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
        video[data-browser-pip]{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;z-index:2147483647!important;background:#000!important;object-fit:contain!important}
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
