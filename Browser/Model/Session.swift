import Foundation

/// On-disk session. Only URLs, titles and layout: never page content, cookies or credentials.
nonisolated struct SessionSnapshot: Codable, Equatable {
    var spaces: [SpaceState]
    var activeSpaceID: UUID
    var sidebarVisible: Bool

    static var fresh: SessionSnapshot {
        let space = SpaceState(id: UUID(), name: "Personal", hue: 0.6, pinned: [], tabs: [], selectedTabID: nil)
        return SessionSnapshot(spaces: [space], activeSpaceID: space.id, sidebarVisible: true)
    }
}

nonisolated struct SpaceState: Codable, Equatable {
    var id: UUID
    var name: String
    var hue: Double
    var pinned: [TabState]
    var tabs: [TabState]
    var selectedTabID: UUID?
}

nonisolated struct TabState: Codable, Equatable {
    var id: UUID
    var url: URL?
    var title: String
}

extension TabState {
    init(_ tab: BrowserTab) { self.init(id: tab.id, url: tab.url, title: tab.title) }
}

extension SpaceState {
    init(_ space: Space) {
        self.init(id: space.id, name: space.name, hue: space.hue,
                  pinned: space.pinnedTabs.map(TabState.init), tabs: space.tabs.map(TabState.init),
                  selectedTabID: space.selectedTabID)
    }
}

extension SessionSnapshot {
    init(_ store: BrowserStore) {
        self.init(spaces: store.spaces.map(SpaceState.init), activeSpaceID: store.activeSpaceID,
                  sidebarVisible: store.isSidebarVisible)
    }
}

extension BrowserTab {
    convenience init(state: TabState) { self.init(id: state.id, url: state.url, title: state.title) }
}

extension Space {
    convenience init(state: SpaceState) {
        self.init(id: state.id, name: state.name, hue: state.hue,
                  pinnedTabs: state.pinned.map(BrowserTab.init(state:)),
                  tabs: state.tabs.map(BrowserTab.init(state:)), selectedTabID: state.selectedTabID)
    }
}

nonisolated enum SessionFile {
    static var url: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Browser", directoryHint: .isDirectory)
        return folder.appending(path: "session.json")
    }

    static func load(from url: URL = url) -> SessionSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let session = try? JSONDecoder().decode(SessionSnapshot.self, from: data),
              !session.spaces.isEmpty else { return nil }
        return session
    }

    static func write(_ session: SessionSnapshot, to url: URL = url) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            // Atomic write: a crash mid-save never leaves a truncated session behind.
            try encoder.encode(session).write(to: url, options: .atomic)
        } catch {
            NSLog("Session save failed: \(error)")
        }
    }
}
