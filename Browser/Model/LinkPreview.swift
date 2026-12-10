import SwiftUI
import WebKit

/// A trusted press-and-hold opens links; resting a finger on the trackpad does nothing.
final class LinkPreviewGesture: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = LinkPreviewGesture()
    static let excludedHostsKey = "linkPreview.excludedHosts"
    private let world = WKContentWorld.world(name: "eclipse-link-preview")
    private let installed = NSHashTable<WKUserContentController>.weakObjects()

    func install(on controller: WKUserContentController) {
        guard !installed.contains(controller) else { return }
        installed.add(controller)
        controller.addScriptMessageHandler(self, contentWorld: world, name: "eclipseLinkPreview")
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false, in: world))
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let webView = message.webView,
              let value = message.body as? String, let url = URL(string: value), Self.isWebLink(url),
              let (store, source) = Self.source(in: webView) else { return (false, nil) }
        store.openLinkPreview(url, from: source)
        return (true, nil)
    }

    static func isWebLink(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host()?.isEmpty == false
    }

    static func source(in webView: WKWebView) -> (BrowserStore, BrowserTab)? {
        guard let store = (webView.navigationDelegate as? WebViewDelegate)?.store,
              let source = store.tab(for: webView),
              source === store.selectedTab || source === store.splitTab(in: store.activeSpace),
              store.linkPreview == nil, store.commandMode == nil,
              ElementZapper.shared.zappingTabID == nil,
              webView.window?.isKeyWindow == true,
              let host = source.url?.host()?.lowercased(),
              !(UserDefaults.standard.stringArray(forKey: excludedHostsKey) ?? []).contains(host)
        else { return nil }
        return (store, source)
    }

    /// Compare hosts, ignoring only the conventional www alias; never guess a public suffix.
    static func changesDomain(from source: URL, to destination: URL) -> Bool {
        func host(_ url: URL) -> String? {
            guard let value = url.host()?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) else { return nil }
            return value.hasPrefix("www.") ? String(value.dropFirst(4)) : value
        }
        guard isWebLink(destination), let from = host(source), let to = host(destination) else { return false }
        return from != to
    }

    static func previewNavigation(_ action: WKNavigationAction, in webView: WKWebView) -> Bool {
        guard action.navigationType == .linkActivated, !action.shouldPerformDownload,
              action.targetFrame?.isMainFrame != false,
              action.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
              !WebViewDelegate.wantsBackgroundTab(action),
              let url = action.request.url,
              let (store, source) = source(in: webView), let original = source.url,
              changesDomain(from: original, to: url) else { return false }
        store.openLinkPreview(url, from: source)
        return true
    }

    static let script = """
    (() => {
      let timer, origin, suppressClick = false;
      const cancel = () => { clearTimeout(timer); timer = null; origin = null; };
      const modified = e => e.metaKey || e.ctrlKey || e.altKey || e.shiftKey;
      window.addEventListener('pointerdown', event => {
        if (!event.isTrusted) return;
        cancel();
        suppressClick = false;
        if (event.button !== 0 || modified(event)) return;
        const link = event.composedPath().find(node => node instanceof Element && node.matches('a[href], area[href]'));
        if (!link || link.hasAttribute('download') || link.isContentEditable) return;
        let url;
        try { url = new URL(link.href, document.baseURI); } catch { return; }
        if (!['http:', 'https:'].includes(url.protocol)) return;
        const current = new URL(location.href);
        if (url.origin === current.origin && url.pathname === current.pathname &&
            url.search === current.search && url.hash) return;
        origin = { x: event.clientX, y: event.clientY };
        timer = setTimeout(() => {
          timer = null;
          suppressClick = true;
          window.webkit.messageHandlers.eclipseLinkPreview.postMessage(url.href)
            .then(opened => { if (!opened) suppressClick = false; })
            .catch(() => { suppressClick = false; });
        }, 550);
      }, true);
      window.addEventListener('pointermove', event => {
        if (!event.isTrusted || !origin) return;
        if (event.buttons !== 1 || modified(event) ||
            Math.hypot(event.clientX - origin.x, event.clientY - origin.y) >= 4) cancel();
      }, true);
      window.addEventListener('click', event => {
        if (!event.isTrusted || !suppressClick) return;
        suppressClick = false;
        event.preventDefault();
        event.stopImmediatePropagation();
      }, true);
      for (const type of ['pointerup', 'pointercancel', 'dragstart', 'contextmenu', 'wheel', 'scroll', 'blur', 'pagehide', 'keydown'])
        window.addEventListener(type, cancel, true);
    })();
    """
}

extension BrowserStore {
    func openLinkPreview(_ url: URL, from source: BrowserTab) {
        closeLinkPreview()
        linkPreviewSourceID = source.id
        linkPreviewSourceHost = source.url?.host()?.lowercased()
        let destination = BrowserSettings.cleanLinks ? (AddressInput.cleaned(url) ?? url) : url
        linkPreview = BrowserTab(url: destination)
    }

    func closeLinkPreview() {
        guard let preview = linkPreview else { return }
        linkPreview = nil
        linkPreviewSourceID = nil
        linkPreviewSourceHost = nil
        preview.webView?.stopLoading()
        // Keep the rendered page alive through the 180 ms exit instead of fading an empty rectangle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { preview.unload() }
        focusWebView()
    }

    func excludeLinkPreviewHost() {
        guard let host = linkPreviewSourceHost else { return }
        var hosts = Set(UserDefaults.standard.stringArray(forKey: LinkPreviewGesture.excludedHostsKey) ?? [])
        hosts.insert(host)
        UserDefaults.standard.set(hosts.sorted(), forKey: LinkPreviewGesture.excludedHostsKey)
        closeLinkPreview()
    }

    /// Promote the loaded preview to a tab in its source Space without reloading the page.
    func expandLinkPreview() {
        guard let tab = linkPreview else { return }
        let source = activeSpace.allTabs.first { $0.id == linkPreviewSourceID }
        // Transfer ownership atomically: an animating outgoing overlay could reclaim the page.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            // Clear before select(): closing would schedule this same page for unloading.
            linkPreview = nil
            linkPreviewSourceID = nil
            linkPreviewSourceHost = nil
            tab.viewAttachmentRevision += 1
            insert(tab, after: source, select: true)
        }
    }
}
