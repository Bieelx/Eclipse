import SwiftUI
import WebKit

/// Hover information stays in an isolated world; only native trackpad contact opens an internal link.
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
        guard let webView = message.webView as? LinkPreviewWebView,
              let value = message.body as? String else { return (false, nil) }
        webView.hoveredLink = URL(string: value).flatMap { Self.isWebLink($0) ? $0 : nil }
        webView.hoveredPage = webView.url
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
      let previous = '';
      const send = url => {
        if (url === previous) return;
        previous = url;
        window.webkit.messageHandlers.eclipseLinkPreview.postMessage(url).catch(() => {});
      };
      const hover = event => {
        if (!event.isTrusted) return;
        const link = event.composedPath().find(node => node instanceof Element && node.matches('a[href], area[href]'));
        if (!link || link.hasAttribute('download') || link.isContentEditable) { send(''); return; }
        let url;
        try { url = new URL(link.href, document.baseURI); } catch { send(''); return; }
        const current = new URL(location.href);
        if (url.origin === current.origin && url.pathname === current.pathname &&
            url.search === current.search && url.hash) { send(''); return; }
        send(['http:', 'https:'].includes(url.protocol) ? url.href : '');
      };
      window.addEventListener('pointerover', hover, true);
      window.addEventListener('pointermove', hover, true);
      window.addEventListener('pointerout', event => { if (event.isTrusted) send(''); }, true);
      for (const type of ['scroll', 'wheel', 'blur', 'pagehide'])
        window.addEventListener(type, () => send(''), true);
    })();
    """
}

/// NSGestureRecognizer does not receive indirect trackpad touches. Observe the native view instead.
final class LinkPreviewWebView: WKWebView {
    var hoveredLink: URL?
    var hoveredPage: URL?
    private var hold: DispatchWorkItem?
    private var contactOrigin: NSPoint?
    private var pointerOrigin: NSPoint?
    private var blockedUntilLift = false
    private var revision = 0

    override init(frame: NSRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func touchesBegan(with event: NSEvent) {
        super.touchesBegan(with: event)
        updateContact(event)
    }

    override func touchesMoved(with event: NSEvent) {
        super.touchesMoved(with: event)
        updateContact(event)
    }

    override func touchesEnded(with event: NSEvent) {
        super.touchesEnded(with: event)
        updateContact(event)
    }

    override func touchesCancelled(with event: NSEvent) {
        super.touchesCancelled(with: event)
        cancelHold()
        blockedUntilLift = false
    }

    override func mouseDown(with event: NSEvent) {
        cancelHold()
        blockedUntilLift = true
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        cancelHold()
        blockedUntilLift = true
        super.scrollWheel(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        cancelHold()
        super.viewWillMove(toWindow: newWindow)
    }

    private func updateContact(_ event: NSEvent) {
        let touches = event.touches(matching: .touching, in: self).filter { $0.type == .indirect }
        let position = touches.first.map {
            NSPoint(x: $0.normalizedPosition.x * $0.deviceSize.width,
                    y: $0.normalizedPosition.y * $0.deviceSize.height)
        }
        trackContact(count: touches.count, position: position)
    }

    /// The native sample is separate from the timer so cancellation can be checked without faking NSTouch.
    func trackContact(count: Int, position: NSPoint?) {
        guard count > 0 else {
            cancelHold()
            blockedUntilLift = false
            return
        }
        guard count == 1, NSEvent.pressedMouseButtons == 0 else {
            cancelHold()
            blockedUntilLift = true
            return
        }
        guard !blockedUntilLift, let position else { return }
        let pointer = NSEvent.mouseLocation
        if let origin = contactOrigin, let cursor = pointerOrigin,
           hypot(position.x - origin.x, position.y - origin.y) < 2,
           hypot(pointer.x - cursor.x, pointer.y - cursor.y) < 4 { return }
        cancelHold()
        contactOrigin = position
        pointerOrigin = pointer
        let expected = revision
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.revision == expected, NSEvent.pressedMouseButtons == 0,
                  NSEvent.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
                  self.hoveredPage == self.url, let url = self.hoveredLink,
                  hypot(NSEvent.mouseLocation.x - pointer.x, NSEvent.mouseLocation.y - pointer.y) < 4,
                  let (store, source) = LinkPreviewGesture.source(in: self) else { return }
            self.blockedUntilLift = true
            store.openLinkPreview(url, from: source)
        }
        hold = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    private func cancelHold() {
        revision += 1
        hold?.cancel()
        hold = nil
        contactOrigin = nil
        pointerOrigin = nil
    }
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

    /// Move the existing page into a real browser window without reloading it or changing its profile.
    func detachLinkPreview() -> UUID? {
        guard let tab = linkPreview else { return nil }
        let original = activeSpace
        let space = Space(id: original.id, name: original.name, hue: original.hue, color: original.color,
                          tabs: [tab], selectedTabID: tab.id)
        space.isPrivate = isPrivate
        space.configuration = original.configuration
        let session = SessionSnapshot(spaces: [SpaceState(space)], activeSpaceID: space.id, sidebarVisible: true)
        let detached = BrowserStore(session: session, isPrivate: isPrivate, persistsSession: false)
        detached.spaces = [space]
        tab.webView?.uiDelegate = detached.delegate
        tab.webView?.navigationDelegate = detached.delegate
        tab.viewAttachmentRevision += 1
        linkPreview = nil
        linkPreviewSourceID = nil
        linkPreviewSourceHost = nil
        let id = UUID()
        LinkPreviewWindows.stores[id] = detached
        return id
    }
}

enum LinkPreviewWindows {
    // ponytail: detached windows last for this session; restoring them needs a multi-window session format.
    static var stores: [UUID: BrowserStore] = [:]
}
