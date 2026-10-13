import AppKit
import WebKit

/// One BrowserTab as WebKit's extension tab (`chrome.tabs`). Kept for as long as the tab exists.
final class ExtensionTab: NSObject, WKWebExtensionTab {
    weak var tab: BrowserTab?

    init(_ tab: BrowserTab) { self.tab = tab }

    private var store: BrowserStore? { ExtensionManager.shared.store }
    private var space: Space? { tab.flatMap { store?.space(of: $0) } }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        space.map(ExtensionManager.shared.window(for:))
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        guard let tab, let space else { return NSNotFound }
        return space.allTabs.firstIndex { $0.id == tab.id } ?? NSNotFound
    }

    func parentTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        guard let opener = tab?.openerID, let parent = space?.allTabs.first(where: { $0.id == opener }) else { return nil }
        return ExtensionManager.shared.adapter(for: parent)
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? { tab?.webView }
    func title(for context: WKWebExtensionContext) -> String? { tab?.displayTitle }
    func url(for context: WKWebExtensionContext) -> URL? { tab?.webView?.url ?? tab?.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !(tab?.isLoading ?? false) }
    func size(for context: WKWebExtensionContext) -> CGSize { tab?.webView?.bounds.size ?? .zero }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { Double(tab?.webView?.pageZoom ?? 1) }

    func isPinned(for context: WKWebExtensionContext) -> Bool {
        guard let tab, let space else { return false }
        return space.section(of: tab) != .tabs
    }

    func isSelected(for context: WKWebExtensionContext) -> Bool {
        guard let tab, let space else { return false }
        return space.selectedTabID == tab.id
    }

    func setPinned(_ pinned: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let tab, isPinned(for: context) != pinned { store?.togglePin(tab) }
        completionHandler(nil)
    }

    func setZoomFactor(_ zoomFactor: Double, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.webView?.pageZoom = zoomFactor
        completionHandler(nil)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.load(url)
        completionHandler(nil)
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if fromOrigin { tab?.webView?.reloadFromOrigin() } else { tab?.webView?.reload() }
        completionHandler(nil)
    }

    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.webView?.goBack()
        completionHandler(nil)
    }

    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        tab?.webView?.goForward()
        completionHandler(nil)
    }

    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let tab { store?.select(tab) }
        completionHandler(nil)
    }

    func setSelected(_ selected: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if selected, let tab { store?.select(tab) }
        completionHandler(nil)
    }

    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let tab { store?.close(tab) }
        completionHandler(nil)
    }

    func takeSnapshot(using configuration: WKSnapshotConfiguration, for context: WKWebExtensionContext,
                      completionHandler: @escaping (NSImage?, (any Error)?) -> Void) {
        guard let webView = tab?.webView else { return completionHandler(nil, ExtensionError("Tab is not loaded")) }
        webView.takeSnapshot(with: configuration) { image, error in completionHandler(image, error) }
    }
}

/// A Space as WebKit's extension window: Spaces are where tabs and the active tab live.
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    weak var space: Space?

    init(_ space: Space) { self.space = space }

    private var nsWindow: NSWindow? { ExtensionManager.shared.browserWindow }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        space?.allTabs.map(ExtensionManager.shared.adapter(for:)) ?? []
    }

    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        space?.selectedTab.map(ExtensionManager.shared.adapter(for:))
    }

    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }

    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        guard let nsWindow else { return .normal }
        if nsWindow.isMiniaturized { return .minimized }
        if nsWindow.styleMask.contains(.fullScreen) { return .fullscreen }
        return nsWindow.isZoomed ? .maximized : .normal
    }

    func frame(for context: WKWebExtensionContext) -> CGRect { nsWindow?.frame ?? .null }

    func screenFrame(for context: WKWebExtensionContext) -> CGRect {
        (nsWindow?.screen ?? NSScreen.main)?.frame ?? .null
    }

    func focus(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let space { ExtensionManager.shared.store?.switchSpace(to: space) }
        nsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        completionHandler(nil)
    }
}

// MARK: - Mirroring the store into WebKit

/// What WebKit was last told about each tab, to report only differences.
struct SyncState {
    struct Tab: Equatable {
        var space: UUID
        var index: Int
        var url: URL?
        var title: String
        var loading: Bool
        var pinned: Bool
    }
    var spaces: [UUID] = []
    var tabs: [UUID: Tab] = [:]
    var selected: [UUID: UUID] = [:]
    var focused: UUID?
    var objects: [UUID: BrowserTab] = [:]
}

extension ExtensionManager {
    func adapter(for tab: BrowserTab) -> ExtensionTab {
        if let adapter = tabAdapters[tab.id] { return adapter }
        let adapter = ExtensionTab(tab)
        tabAdapters[tab.id] = adapter
        return adapter
    }

    func window(for space: Space) -> ExtensionWindow {
        if let window = windowAdapters[space.id] { return window }
        let window = ExtensionWindow(space)
        windowAdapters[space.id] = window
        return window
    }

    /// Re-reads the store whenever anything it observes changes, like the session save does.
    func trackStore() {
        guard let store else { return }
        let state = withObservationTracking { Self.state(of: store) } onChange: { [weak self] in
            Task { @MainActor in self?.trackStore() }
        }
        apply(state)
    }

    /// Reports pending changes right away, e.g. before handing a new tab back to an extension.
    func syncNow() {
        if let store { apply(Self.state(of: store)) }
    }

    private static func state(of store: BrowserStore) -> SyncState {
        var state = SyncState()
        state.focused = store.activeSpaceID
        for space in store.spaces {
            state.spaces.append(space.id)
            let all = space.allTabs
            let pinnedCount = all.count - space.tabs.count
            for (index, tab) in all.enumerated() {
                state.tabs[tab.id] = SyncState.Tab(space: space.id, index: index, url: tab.url, title: tab.title,
                                                   loading: tab.isLoading, pinned: index < pinnedCount)
                state.objects[tab.id] = tab
            }
            if let id = space.selectedTabID, state.objects[id] != nil { state.selected[space.id] = id }
        }
        return state
    }

    private func apply(_ new: SyncState) {
        let old = synced
        synced = new
        let spaces = Dictionary(uniqueKeysWithValues: (store?.spaces ?? []).map { ($0.id, $0) })

        for id in new.spaces where !old.spaces.contains(id) {
            if let space = spaces[id] { controller.didOpenWindow(window(for: space)) }
        }
        for (id, _) in new.tabs where old.tabs[id] == nil {
            if let tab = new.objects[id] { controller.didOpenTab(adapter(for: tab)) }
        }
        for (id, was) in old.tabs where new.tabs[id] == nil {
            guard let adapter = tabAdapters.removeValue(forKey: id) else { continue }
            controller.didCloseTab(adapter, windowIsClosing: !new.spaces.contains(was.space))
        }
        // A pure reorder keeps the count; inserts and removals shift indices without moving anything.
        let reordered = old.tabs.count == new.tabs.count
        for (id, now) in new.tabs {
            guard let was = old.tabs[id], let tab = new.objects[id] else { continue }
            if was.space != now.space || (reordered && was.index != now.index) {
                controller.didMoveTab(adapter(for: tab), from: was.index, in: windowAdapters[was.space])
            }
            var changed: WKWebExtension.TabChangedProperties = []
            if was.url != now.url { changed.insert(.URL) }
            if was.title != now.title { changed.insert(.title) }
            if was.loading != now.loading { changed.insert(.loading) }
            if was.pinned != now.pinned { changed.insert(.pinned) }
            if !changed.isEmpty { controller.didChangeTabProperties(changed, for: adapter(for: tab)) }
        }
        for (spaceID, id) in new.selected where old.selected[spaceID] != id {
            guard let tab = new.objects[id] else { continue }
            let previous = old.selected[spaceID].flatMap { tabAdapters[$0] }
            controller.didActivateTab(adapter(for: tab), previousActiveTab: previous)
            if let previous { controller.didDeselectTabs([previous]) }
            controller.didSelectTabs([adapter(for: tab)])
        }
        for id in old.spaces where !new.spaces.contains(id) {
            if let window = windowAdapters.removeValue(forKey: id) { controller.didCloseWindow(window) }
        }
        if new.focused != old.focused {
            controller.didFocusWindow(new.focused.flatMap { spaces[$0] }.map(window(for:)))
        }
    }
}
