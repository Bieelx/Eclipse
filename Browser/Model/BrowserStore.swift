import SwiftUI
import Observation
import WebKit

enum CommandMode { case navigate }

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
    /// Traffic-light cluster in window coordinates (top-left origin); the sidebar aligns to it.
    var windowControls = CGRect(x: 14, y: 12, width: 54, height: 16)
    /// Bumped to put the keyboard back in the start page's search field.
    var startPageFocusRequest = 0
    /// Direction of the last Space switch, so the sidebar slides the right way.
    var spaceSwitchEdge: Edge = .trailing
    /// Non-nil while the sidebar's rename-folder prompt is up.
    var folderToRename: TabFolder?

    @ObservationIgnored let delegate = WebViewDelegate()
    @ObservationIgnored private var recentlyClosed: [(spaceID: UUID, tab: TabState)] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(session: SessionSnapshot? = SessionFile.load()) {
        let session = session ?? .fresh
        spaces = session.spaces.map(Space.init(state:))
        activeSpaceID = session.activeSpaceID
        isSidebarVisible = session.sidebarVisible
        if !spaces.contains(where: { $0.id == activeSpaceID }) { activeSpaceID = spaces[0].id }
        delegate.store = self
        save()
        startIdleUnloading()
        Task { await TrackerBlocker.shared.setup(with: self) }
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

    var activeSpace: Space { spaces.first { $0.id == activeSpaceID } ?? spaces[0] }
    var selectedTab: BrowserTab? { activeSpace.selectedTab }


    // MARK: Command field

    func submit(_ text: String) {
        guard let url = AddressInput.url(for: text) else { return }
        if selectedTab == nil {
            insert(BrowserTab(url: url), after: nil, select: true)
        } else {
            selectedTab?.load(url)
        }
        commandMode = nil
        focusWebView()
    }

    /// Cmd+T: a blank tab whose start page holds the search field; an already blank tab is reused.
    func newTab() {
        commandMode = nil
        if let tab = selectedTab, tab.url == nil {
            startPageFocusRequest += 1
        } else {
            insert(BrowserTab(url: nil), after: nil, select: true)
        }
    }

    func focusWebView() {
        guard let webView = selectedTab?.webView else { return }
        webView.window?.makeFirstResponder(webView)
    }

    // MARK: Tabs

    func select(_ tab: BrowserTab) {
        guard let space = space(of: tab) else { return }
        if space.id != activeSpaceID { switchSpace(to: space) }
        if let leaving = space.selectedTab, leaving.id != tab.id {
            leaving.lastActive = Date() // idle time counts from when the user left it
            Task { await leaving.refreshMediaState() }
        }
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
        guard let space = space(of: tab) else { return }
        if space.section(of: tab) != .tabs {
            // Closing an Essential or pinned tab only unloads it; it stays until unpinned.
            tab.unload()
            if space.selectedTabID == tab.id { space.selectedTabID = space.tabs.first?.id }
            return
        }
        guard let i = space.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        recentlyClosed.append((space.id, TabState(tab)))
        space.tabs.remove(at: i)
        tab.unload()
        if space.selectedTabID == tab.id {
            // A closing popup (e.g. a sign-in window) hands focus back to the page that opened it.
            let opener = space.allTabs.first { $0.id == tab.openerID }
            let neighbor = space.tabs.indices.contains(i) ? space.tabs[i] : space.tabs.last
            space.selectedTabID = (opener ?? neighbor)?.id
        }
    }

    func closeSelectedTab() {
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
        withAnimation(.snappy) {
            detach(tab, from: space)
            space[keyPath: section.list].insert(tab, at: min(index, space[keyPath: section.list].count))
        }
    }

    private func detach(_ tab: BrowserTab, from space: Space) {
        for other in TabSection.allCases { space[keyPath: other.list].removeAll { $0.id == tab.id } }
        for folder in space.folders { folder.tabs.removeAll { $0.id == tab.id } }
    }

    // MARK: Folders

    /// Appends `tab` to `folder`, out of wherever it was; tabs never cross Spaces this way.
    func place(_ tab: BrowserTab, in folder: TabFolder) {
        guard let space = space(of: tab), space.folders.contains(where: { $0.id == folder.id }) else { return }
        withAnimation(.snappy) {
            detach(tab, from: space)
            folder.tabs.append(tab)
            folder.isOpen = true
        }
    }

    /// Creates an empty folder in the active Space and asks for its name.
    func newFolder() {
        let folder = TabFolder(name: "New Folder")
        withAnimation(.snappy) { activeSpace.folders.append(folder) }
        folderToRename = folder
    }

    /// Deleting a folder keeps its tabs: they return to the top of the pinned rows.
    func delete(_ folder: TabFolder) {
        guard let space = spaces.first(where: { s in s.folders.contains { $0.id == folder.id } }) else { return }
        withAnimation(.snappy) {
            space.folders.removeAll { $0.id == folder.id }
            space.pinnedTabs.insert(contentsOf: folder.tabs, at: 0)
        }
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
        spaces.lazy.flatMap(\.allTabs).first { $0.webView === webView }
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
        let from = spaces.firstIndex { $0.id == activeSpaceID } ?? 0
        let to = spaces.firstIndex { $0.id == space.id } ?? 0
        spaceSwitchEdge = to > from ? .trailing : .leading
        withAnimation(.snappy(duration: 0.28)) { activeSpaceID = space.id }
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
        let space = Space(name: "Space \(spaces.count + 1)", hue: hue)
        TrackerBlocker.shared.apply(to: space)
        spaces.append(space)
        switchSpace(to: space)
    }

    func delete(_ space: Space) {
        guard spaces.count > 1, let i = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        if space.id == activeSpaceID { switchSpace(to: spaces[i == 0 ? 1 : i - 1]) }
        space.allTabs.forEach { $0.unload() }
        spaces.remove(at: i)
        recentlyClosed.removeAll { $0.spaceID == space.id }
        let id = space.id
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

    func unloadIdleTabs() async {
        guard let timeout = Self.unloadAfter else { return }
        // Background media that stopped no longer needs to stay attached to the window.
        for tab in spaces.flatMap(\.allTabs) where tab.isPlayingMedia && tab.id != selectedTab?.id {
            await tab.refreshMediaState()
        }
        let now = Date()
        for space in spaces {
            for tab in space.allTabs where tab.isLoaded && tab.id != selectedTab?.id
                && now.timeIntervalSince(tab.lastActive) > timeout {
                // Keep anything playing audio/video or using camera/mic.
                guard let webView = tab.webView,
                      await webView.requestMediaPlaybackState() != .playing,
                      webView.cameraCaptureState == .none, webView.microphoneCaptureState == .none
                else { continue }
                tab.unload()
            }
        }
    }

    // MARK: Persistence

    /// Re-snapshots on any observed change (tabs, URLs, titles, Spaces) and writes after a short debounce.
    func save() {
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
        Task {
            while true {
                try? await Task.sleep(for: .seconds(60))
                await unloadIdleTabs()
            }
        }
    }
}
