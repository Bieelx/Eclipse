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
    var color: String? = nil
    var essentials: [TabState] = []
    var folders: [FolderState] = []
    var pinned: [TabState]
    var tabs: [TabState]
    var selectedTabID: UUID?
}

nonisolated extension SpaceState {
    /// Sessions saved before Essentials or folders existed lack those keys; they must still load.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        hue = try c.decode(Double.self, forKey: .hue)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        essentials = try c.decodeIfPresent([TabState].self, forKey: .essentials) ?? []
        folders = try c.decodeIfPresent([FolderState].self, forKey: .folders) ?? []
        pinned = try c.decode([TabState].self, forKey: .pinned)
        tabs = try c.decode([TabState].self, forKey: .tabs)
        selectedTabID = try c.decodeIfPresent(UUID.self, forKey: .selectedTabID)
    }
}

nonisolated struct FolderState: Codable, Equatable {
    var id: UUID
    var name: String
    var isOpen: Bool
    var tabs: [TabState]
}

nonisolated struct TabState: Codable, Equatable {
    var id: UUID
    var url: URL?
    var title: String
}

nonisolated enum SessionFile {
    static var url: URL {
        // Lets UI snapshots and smoke runs use a throwaway session instead of the real one.
        if let path = ProcessInfo.processInfo.environment["BROWSER_SESSION"] { return URL(filePath: path) }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Browser", directoryHint: .isDirectory)
        return folder.appending(path: "session.json")
    }

    static func load(from url: URL = url) -> SessionSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let session = try? JSONDecoder().decode(SessionSnapshot.self, from: data), !session.spaces.isEmpty else {
            // Never silently overwrite an unreadable session: set it aside for recovery.
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            NSLog("%@", "Session unreadable, moved to \(backup.path)")
            return nil
        }
        return session
    }

    static func write(_ session: SessionSnapshot, to url: URL = url) {
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            // Atomic write: a crash mid-save never leaves a truncated session behind.
            try encoder.encode(session).write(to: url, options: .atomic)
            // Owner-only: saved URLs can carry login tokens.
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("%@", "Session save failed: \(error)")
        }
    }
}
