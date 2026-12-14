import SwiftUI
import Observation
import WebKit

/// navigate: the field edits the current tab's address. newTab: ⌘T, the result opens in a new tab.
enum CommandMode { case navigate, newTab }

public nonisolated enum IdleUnloadTimeout: Int, CaseIterable, Identifiable, Codable, Sendable {
    case never = 0
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case sixtyMinutes = 60

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .never: return "Never"
        case .fifteenMinutes: return "15 minutes"
        case .thirtyMinutes: return "30 minutes"
        case .sixtyMinutes: return "60 minutes"
        }
    }

    public var timeInterval: TimeInterval? {
        switch self {
        case .never: return nil
        case .fifteenMinutes: return 15 * 60
        case .thirtyMinutes: return 30 * 60
        case .sixtyMinutes: return 60 * 60
        }
    }
}

@Observable
final class BrowserStore {
    var spaces: [Space]
    var activeSpaceID: UUID
    var isSidebarVisible: Bool
    /// Non-nil while the command field is open; tells it whether Enter navigates or opens a tab.
    var commandMode: CommandMode?
    /// The open command field floats over the page (⌘T, or any mode in focus mode) instead of the sidebar.
    var floatsCommandField: Bool { commandMode == .newTab || (commandMode != nil && !isSidebarVisible) }
    /// The tab a Space switch landed on: its blank page waits instead of opening the search field.
    @ObservationIgnored var landedTabID: UUID?
    /// Traffic-light cluster in window coordinates (top-left origin); the sidebar aligns to it.
    var windowControls = CGRect(x: 14, y: 12, width: 54, height: 16)
    /// Direction of the last Space switch, so the sidebar slides the right way.
    var spaceSwitchEdge: Edge = .trailing
    /// Non-nil while the sidebar's rename-folder prompt is up.
    var folderToRename: TabFolder?
    /// Non-nil while the sidebar shows the library (downloads, media, settings…) instead of tabs.
    var library: LibrarySection?
    /// Find-in-page bar for the selected tab.
    var isFindBarVisible = false
    /// ⌘F / ⌘G / ⇧⌘G from the menu, picked up by the find bar.
    var findRequest = FindRequest()
    /// Second tab shown beside the selected one (split view), per Space.
    var splitTabIDs: [UUID: UUID] = [:]
    var linkPreview: BrowserTab?
    var linkPreviewSourceID: UUID?
    var linkPreviewSourceHost: String?
    /// Secondary windows must not overwrite the main window's saved session.
    let persistsSession: Bool
    /// Private window: throwaway website data, nothing saved (session, history, icons).
    let isPrivate: Bool
    /// The persistent (non-private) store, for things outside any window, like notification clicks.
    static weak var main: BrowserStore?

    @ObservationIgnored let delegate = WebViewDelegate()
    /// Tab under the pointer in the sidebar, for middle-click to close.
    @ObservationIgnored var hoveredTab: BrowserTab?
    @ObservationIgnored private var recentlyClosed: [(spaceID: UUID, tab: TabState)] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var memoryPressure: DispatchSourceMemoryPressure?

    init(session: SessionSnapshot? = SessionFile.load(), isPrivate: Bool = false, persistsSession: Bool = true) {
        let session = session ?? .fresh
        self.isPrivate = isPrivate
        self.persistsSession = persistsSession
        spaces = session.spaces.map { Space(state: $0, isPrivate: isPrivate) }
        activeSpaceID = session.activeSpaceID
        isSidebarVisible = session.sidebarVisible
        if !spaces.contains(where: { $0.id == activeSpaceID }) { activeSpaceID = spaces[0].id }
        if !BrowserSettings.restoreTabs {
            // "Start with a new tab": Spaces, Essentials, folders and pinned tabs stay; open tabs go.
            for space in spaces {
                space.tabs = []
                if !space.allTabs.contains(where: { $0.id == space.selectedTabID }) { space.selectedTabID = nil }
            }
        }
        delegate.store = self
        startIdleUnloading()
        Task { await TrackerBlocker.shared.setup(with: self) }
        guard !isPrivate, persistsSession else { return }
        Self.main = self
        // Prepare the local command index during startup, before the first ⌘T keystroke.
        Task { _ = await Library.shared.search("", limit: 6) }
        save()
        #if DEBUG
        PopOutPlayer.debugStore = self
        Snapshot.scheduleIfRequested()
        #endif
        // Flush the debounced save on quit; owned by the store so it doesn't depend on any view.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    /// A new private window's store: one dark Space on a non-persistent data store.
    static func makePrivate() -> BrowserStore {
        let space = SpaceState(id: UUID(), name: String(localized: "Private"), hue: 0.75, color: "#1D1430",
                               pinned: [], tabs: [], selectedTabID: nil)
        return BrowserStore(session: SessionSnapshot(spaces: [space], activeSpaceID: space.id, sidebarVisible: true),
                            isPrivate: true)
    }

    /// Releases every page (and its WebKit process) when a private window closes.
    func closeAll() {
        closeLinkPreview()
        spaces.flatMap(\.allTabs).forEach { $0.unload() }
        spaces.forEach { $0.tabs = [] }
    }

    var activeSpace: Space { spaces.first { $0.id == activeSpaceID } ?? spaces[0] }
    var selectedTab: BrowserTab? { activeSpace.selectedTab }


    // MARK: Command field

    func submit(_ text: String) {
        guard let url = AddressInput.url(for: text) else { return }
        // A new-tab search reuses a blank tab instead of leaving it behind.
        if let tab = selectedTab, commandMode != .newTab || tab.url == nil {
            tab.load(url)
        } else {
            insert(BrowserTab(url: url), after: nil, select: true)
        }
        commandMode = nil
        focusWebView()
    }

    /// Cmd+T: the search field floats over the blurred page; the tab only opens once something is chosen.
    func newTab() {
        commandMode = .newTab
    }

    func focusWebView() {
        guard let webView = (linkPreview ?? selectedTab)?.webView else { return }
        webView.window?.makeFirstResponder(webView)
    }

    // MARK: Tabs

    func select(_ tab: BrowserTab) {
        if selectedTab?.id != tab.id { closeLinkPreview() }
        guard let space = space(of: tab) else { return }
        if space.id != activeSpaceID { switchSpace(to: space) }
        if let leaving = space.selectedTab, leaving.id != tab.id {
            leaving.lastActive = Date() // idle time counts from when the user left it
            Task { await leaving.refreshMediaState() }
        }
        if splitTabIDs[space.id] == tab.id { splitTabIDs[space.id] = space.selectedTabID }
        space.selectedTabID = tab.id
        tab.lastActive = Date()
    }

    /// Inserts below `anchor` when it is a regular tab, otherwise at the top of the list.
    func insert(_ tab: BrowserTab, after anchor: BrowserTab?, select shouldSelect: Bool) {
        let space = anchor.flatMap(space(of:)) ?? activeSpace
        let index = anchor.flatMap { a in space.tabs.firstIndex { $0.id == a.id } }.map { $0 + 1 } ?? 0
        space.tabs.insert(tab, at: index)
        if shouldSelect { select(tab) }
    }

    func close(_ tab: BrowserTab) {
        if tab === linkPreview { closeLinkPreview(); return }
        guard let space = space(of: tab) else { return }
        // Closing a sign-in popup restores its opener, even when another pane is visible.
        if space.selectedTabID == tab.id, let opener = tab.openerID,
           space.allTabs.contains(where: { $0.id == opener }) {
            space.selectedTabID = opener
            if splitTabIDs[space.id] == opener { splitTabIDs[space.id] = nil }
        }
        removeFromView(tab, in: space)
        if space.section(of: tab) != .tabs {
            // Closing an Essential or pinned tab only unloads it and sends it back to its pinned page.
            tab.unload()
            if let pinned = tab.pinnedURL { tab.url = pinned }
            if space.selectedTabID == tab.id { space.selectedTabID = space.tabs.first?.id }
            return
        }
        guard let i = space.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        recentlyClosed.append((space.id, TabState(tab)))
        if recentlyClosed.count > 50 { recentlyClosed.removeFirst() }
        space.tabs.remove(at: i)
        tab.unload()
        if space.selectedTabID == tab.id {
            space.selectedTabID = (space.tabs.indices.contains(i) ? space.tabs[i] : space.tabs.last)?.id
        }
    }

    /// Close only the regular tabs captured when the sweep started. Tabs opened, pinned, or moved
    /// during the animation are left alone. Reuse normal close for PiP, split view, and reopening.
    func closeUnpinnedTabs(in space: Space, matching ids: Set<UUID>) {
        for tab in space.tabs where ids.contains(tab.id) { close(tab) }
    }

    func closeSelectedTab() {
        if linkPreview != nil { closeLinkPreview(); return }
        if let tab = selectedTab { close(tab) }
    }

    func reopenClosedTab() {
        // Entries whose Space was deleted are skipped, not allowed to swallow the keystroke.
        var space: Space?, state: TabState?
        while space == nil, let entry = recentlyClosed.popLast() {
            space = spaces.first { $0.id == entry.spaceID }
            state = entry.tab
        }
        guard let space, let state else { return }
        let tab = BrowserTab(state: state)
        space.tabs.insert(tab, at: 0)
        select(tab)
    }

    /// Essentials count as pinned: Cmd+D sends them, like pins, to the top of the regular list.
    func togglePin(_ tab: BrowserTab) {
        if space(of: tab)?.section(of: tab) == .tabs {
            place(tab, in: .pinned, at: .max)
        } else {
            place(tab, in: .tabs, at: 0)
        }
    }

    /// Puts `tab` at position `index` in `section`, moving it out of its current one or reordering it.
    func place(_ tab: BrowserTab, in section: TabSection, at index: Int) {
        guard let space = space(of: tab) else { return }
        withAnimation(Theme.motion) {
            detach(tab, from: space)
            space[keyPath: section.list].insert(tab, at: min(index, space[keyPath: section.list].count))
        }
        // Pinning remembers the page; unpinning forgets it.
        tab.pinnedURL = section == .tabs ? nil : tab.pinnedURL ?? tab.url
    }

    // MARK: Tab actions

    /// "Back to Pinned Page": loads the page the tab was pinned on.
    func resetToPinned(_ tab: BrowserTab) {
        if let url = tab.pinnedURL { tab.load(url) }
    }

    func duplicate(_ tab: BrowserTab) {
        guard let url = tab.url else { return }
        insert(BrowserTab(url: url, title: tab.title), after: tab, select: true)
    }

    /// Closes the other regular tabs of the tab's Space; pins and Essentials stay.
    func closeOthers(_ tab: BrowserTab) {
        guard let space = space(of: tab) else { return }
        space.tabs.filter { $0.id != tab.id }.forEach(close)
    }

    func closeBelow(_ tab: BrowserTab) {
        guard let space = space(of: tab), let i = space.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        space.tabs.suffix(from: i + 1).forEach(close)
    }

    /// Moves a tab to another Space's regular tabs. Its page reloads there: Spaces don't share logins.
    func move(_ tab: BrowserTab, to target: Space) {
        guard let source = space(of: tab), source !== target, spaces.contains(where: { $0 === target }) else { return }
        removeFromView(tab, in: source)
        withAnimation(Theme.motion) {
            detach(tab, from: source)
            if source.selectedTabID == tab.id { source.selectedTabID = source.tabs.first?.id }
            tab.unload()
            tab.pinnedURL = nil
            tab.openerID = nil
            target.tabs.insert(tab, at: 0)
        }
    }

    func toggleMute(_ tab: BrowserTab) {
        tab.isMuted.toggle()
        tab.applyMute()
    }

    // MARK: Library

    /// ⌘Y and friends: the sidebar turns into the Library at that section.
    func openLibrary(_ section: LibrarySection) {
        withAnimation(Theme.motion) {
            isSidebarVisible = true
            library = section
        }
    }

    // MARK: Find

    func showFind() {
        guard (linkPreview ?? selectedTab)?.isLoaded == true else { return }
        isFindBarVisible = true
        findRequest = FindRequest(id: findRequest.id + 1, focus: true)
    }

    func findNext(backwards: Bool) {
        guard isFindBarVisible else { return showFind() }
        findRequest = FindRequest(id: findRequest.id + 1, backwards: backwards)
    }

    // MARK: Split view

    func splitTab(in space: Space) -> BrowserTab? {
        guard let id = splitTabIDs[space.id], id != space.selectedTabID else { return nil }
        return space.allTabs.first { $0.id == id }
    }

    /// Closing or moving either pane leaves the surviving tab visible.
    private func removeFromView(_ tab: BrowserTab, in space: Space) {
        if tab.id == linkPreviewSourceID { closeLinkPreview() }
        guard let right = splitTabIDs[space.id] else { return }
        if right == tab.id {
            splitTabIDs[space.id] = nil
        } else if space.selectedTabID == tab.id {
            space.selectedTabID = right
            splitTabIDs[space.id] = nil
        }
    }

    /// Split with the next sidebar tab, wrapping at the end.
    func openInSplit(_ tab: BrowserTab) {
        guard let space = space(of: tab) else { return }
        if space.selectedTab == nil { select(tab) }
        if space.selectedTabID == tab.id {
            let tabs = space.allTabs
            guard tabs.count > 1, let index = tabs.firstIndex(where: { $0 === tab }) else { return }
            splitTabIDs[space.id] = tabs[(index + 1) % tabs.count].id
        } else {
            splitTabIDs[space.id] = tab.id
        }
    }

    func closeSplit() { splitTabIDs[activeSpaceID] = nil }

    func focusSplit() {
        if let right = splitTab(in: activeSpace) { select(right) }
    }

    private func detach(_ tab: BrowserTab, from space: Space) {
        for other in TabSection.allCases { space[keyPath: other.list].removeAll { $0.id == tab.id } }
        for folder in space.allFolders { folder.tabs.removeAll { $0.id == tab.id } }
    }

    // MARK: Folders

    /// Appends `tab` to `folder`, out of wherever it was; tabs never cross Spaces this way.
    func place(_ tab: BrowserTab, in folder: TabFolder) {
        guard let space = space(of: tab), space.allFolders.contains(where: { $0.id == folder.id }) else { return }
        withAnimation(Theme.motion) {
            detach(tab, from: space)
            tab.pinnedURL = tab.pinnedURL ?? tab.url
            folder.tabs.append(tab)
            folder.isOpen = true
        }
    }

    /// Creates an empty folder (inside `parent` when given) and asks for its name.
    func newFolder(in parent: TabFolder? = nil) {
        let folder = TabFolder(name: String(localized: "New Folder"))
        withAnimation(Theme.motion) {
            if let parent {
                parent.folders.append(folder)
                parent.isOpen = true
            } else {
                activeSpace.folders.append(folder)
            }
        }
        folderToRename = folder
    }

    /// Deleting a folder keeps its contents: tabs and subfolders move up one level.
    func delete(_ folder: TabFolder) {
        guard let space = spaces.first(where: { s in s.allFolders.contains { $0.id == folder.id } }) else { return }
        withAnimation(Theme.motion) {
            if let parent = space.parent(of: folder) {
                parent.folders.removeAll { $0.id == folder.id }
                parent.folders.append(contentsOf: folder.folders)
                parent.tabs.insert(contentsOf: folder.tabs, at: 0)
            } else {
                space.folders.removeAll { $0.id == folder.id }
                space.folders.append(contentsOf: folder.folders)
                space.pinnedTabs.insert(contentsOf: folder.tabs, at: 0)
            }
        }
    }

    /// Moves a folder into another one (nil = top level). Refuses to nest a folder inside itself.
    func move(_ folder: TabFolder, into target: TabFolder?) {
        guard let space = spaces.first(where: { s in s.allFolders.contains { $0.id == folder.id } }),
              target.map({ t in space.allFolders.contains { $0 === t } && !folder.allFolders.contains { $0 === t } }) ?? true,
              space.parent(of: folder) !== target
        else { return }
        withAnimation(Theme.motion) {
            if let parent = space.parent(of: folder) {
                parent.folders.removeAll { $0.id == folder.id }
            } else {
                space.folders.removeAll { $0.id == folder.id }
            }
            if let target {
                target.folders.append(folder)
                target.isOpen = true
            } else {
                space.folders.append(folder)
            }
        }
    }

    func folder(id: String) -> TabFolder? {
        spaces.lazy.flatMap(\.allFolders).first { "folder:" + $0.id.uuidString == id }
    }

    func moveTabs(in section: TabSection, from offsets: IndexSet, to destination: Int) {
        activeSpace[keyPath: section.list].move(fromOffsets: offsets, toOffset: destination)
    }

    /// Cmd+1…8 pick by position across Essentials, pins and tabs; Cmd+9 always picks the last tab.
    func selectTab(number: Int) {
        let all = activeSpace.allTabs
        guard !all.isEmpty else { return }
        let tab = number == 9 ? all[all.count - 1] : all.indices.contains(number - 1) ? all[number - 1] : nil
        if let tab { select(tab) }
    }

    func tab(for webView: WKWebView) -> BrowserTab? {
        if let linkPreview, linkPreview.webView === webView { return linkPreview }
        return spaces.lazy.flatMap(\.allTabs).first { $0.webView === webView }
    }

    /// Resolves a sidebar drag payload (the tab's UUID string).
    func tab(id: String) -> BrowserTab? {
        spaces.lazy.flatMap(\.allTabs).first { $0.id.uuidString == id }
    }

    func space(of tab: BrowserTab) -> Space? {
        spaces.first { space in space.allTabs.contains { $0.id == tab.id } }
    }

    // MARK: Spaces

    func switchSpace(to space: Space) {
        guard space.id != activeSpaceID else { return }
        closeLinkPreview()
        let from = spaces.firstIndex { $0.id == activeSpaceID } ?? 0
        let to = spaces.firstIndex { $0.id == space.id } ?? 0
        spaceSwitchEdge = to > from ? .trailing : .leading
        commandMode = nil
        landedTabID = space.selectedTab?.id
        withAnimation(Theme.motion) { activeSpaceID = space.id }
    }

    func switchSpace(number: Int) {
        if spaces.indices.contains(number - 1) { switchSpace(to: spaces[number - 1]) }
    }

    func switchSpace(by offset: Int) {
        guard let i = spaces.firstIndex(where: { $0.id == activeSpaceID }) else { return }
        let j = i + offset
        if spaces.indices.contains(j) { switchSpace(to: spaces[j]) }
    }

    func addSpace() {
        // Golden-ratio hue steps keep consecutive Spaces visually distinct.
        let hue = (activeSpace.hue + 0.618).truncatingRemainder(dividingBy: 1)
        let space = Space(name: String(localized: "Space \(spaces.count + 1)"), hue: hue)
        space.isPrivate = isPrivate
        TrackerBlocker.shared.apply(to: space)
        spaces.append(space)
        switchSpace(to: space)
    }

    func delete(_ space: Space) {
        guard spaces.count > 1, let i = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        if space.id == activeSpaceID { switchSpace(to: spaces[i == 0 ? 1 : i - 1]) }
        space.allTabs.forEach { $0.unload() }
        splitTabIDs[space.id] = nil
        spaces.remove(at: i)
        recentlyClosed.removeAll { $0.spaceID == space.id }
        let id = space.id
        SessionCookies.forget(id, dropMirror: true)
        // WebKit refuses to remove a store while any web view still uses it; let SwiftUI drop
        // its last references first, then retry once before giving up loudly.
        Task {
            for delay in [1, 5] {
                try? await Task.sleep(for: .seconds(delay))
                do { return try await WKWebsiteDataStore.remove(forIdentifier: id) }
                catch { NSLog("%@", "Removing data store for deleted Space \(id) failed: \(error)") }
            }
        }
    }

    // MARK: Memory

    static let idleTimeoutKey = "settings.idleUnloadTimeout"

    static var unloadAfter: TimeInterval? {
        if UserDefaults.standard.object(forKey: idleTimeoutKey) != nil {
            let val = UserDefaults.standard.integer(forKey: idleTimeoutKey)
            if let timeout = IdleUnloadTimeout(rawValue: val) {
                return timeout.timeInterval
            }
        }
        return 30 * 60
    }

    /// Unloads background tabs idle longer than the setting (or `timeout`), keeping media and calls.
    func unloadIdleTabs(olderThan override: TimeInterval? = nil) async {
        guard let timeout = override ?? Self.unloadAfter else { return }
        // Background media that stopped no longer needs to stay attached to the window.
        for tab in spaces.flatMap(\.allTabs) where tab.isPlayingMedia && tab.id != selectedTab?.id {
            await tab.refreshMediaState()
        }
        let now = Date()
        for space in spaces {
            for tab in space.allTabs where tab.isLoaded && tab.id != selectedTab?.id
                && tab.id != splitTab(in: activeSpace)?.id && !tab.isPoppedOut && !tab.keepsAlive
                && now.timeIntervalSince(tab.lastActive) > timeout {
                // Keep anything playing audio/video or using camera/mic.
                guard let webView = tab.webView,
                      await webView.requestMediaPlaybackState() != .playing,
                      webView.cameraCaptureState == .none, webView.microphoneCaptureState == .none
                else { continue }
                // The media query yields: selection, PiP, capture and even the page may change.
                guard tab.webView === webView, tab.id != selectedTab?.id,
                      tab.id != splitTab(in: activeSpace)?.id, !tab.isPoppedOut, !tab.keepsAlive,
                      webView.cameraCaptureState == .none, webView.microphoneCaptureState == .none,
                      Date().timeIntervalSince(tab.lastActive) > timeout else { continue }
                tab.unload()
            }
        }
    }

    // MARK: Persistence

    /// Re-snapshots on any observed change (tabs, URLs, titles, Spaces) and writes after a short debounce.
    func save() {
        guard !isPrivate, persistsSession else { return }
        let snapshot = withObservationTracking { SessionSnapshot(self) } onChange: { [weak self] in
            Task { @MainActor in self?.scheduleSave() }
        }
        SessionFile.write(snapshot)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { save() }
        }
    }

    func startIdleUnloading() {
        // When macOS runs short of memory, free background tabs early instead of letting it swap:
        // a warning drops tabs idle for 5 minutes, critical drops every background tab.
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let critical = source?.data.contains(.critical) == true
            _ = MainActor.assumeIsolated {
                Task { await self?.unloadIdleTabs(olderThan: critical ? 0 : 5 * 60) }
            }
        }
        source.activate()
        memoryPressure = source
        // Weak: a private window's store must go away with its window.
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                await unloadIdleTabs()
                archiveOldTabs()
            }
        }
        Task { [weak self] in
            // Speaker badges: which loaded tabs are playing right now.
            while true {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { return }
                for tab in spaces.flatMap(\.allTabs) where tab.isLoaded { await tab.refreshMediaState() }
            }
        }
    }
}

extension BrowserStore {
    func trackHover(_ tab: BrowserTab, _ inside: Bool) {
        if inside { hoveredTab = tab } else if hoveredTab === tab { hoveredTab = nil }
    }
}

struct FindRequest: Equatable {
    var id = 0
    var backwards = false
    var focus = false
}
