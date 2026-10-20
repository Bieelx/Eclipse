import AppKit
import SQLite3

/// Bookmarks and history from Zen/Firefox, Chromium browsers (Chrome, Arc, Brave, Edge, Vivaldi),
/// Safari, or any browser's exported bookmarks HTML. Databases are copied first, so a browser
/// that is still open never locks them.
nonisolated enum Importers {
    struct Result: Sendable {
        var bookmarks: [Bookmark] = []
        var history: [HistoryEntry] = []
    }

    enum Source: String, CaseIterable, Identifiable, Sendable {
        case zen, firefox, chrome, arc, brave, edge, vivaldi, safari, html
        var id: String { rawValue }

        var title: String {
            switch self {
            case .zen: "Zen"
            case .firefox: "Firefox"
            case .chrome: "Google Chrome"
            case .arc: "Arc"
            case .brave: "Brave"
            case .edge: "Microsoft Edge"
            case .vivaldi: "Vivaldi"
            case .safari: "Safari"
            case .html: String(localized: "Bookmarks File (HTML)…")
            }
        }

        /// Chromium-family profile folder.
        var chromiumProfile: URL? {
            let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
            let path: String? = switch self {
            case .chrome: "Google/Chrome/Default"
            case .arc: "Arc/User Data/Default"
            case .brave: "BraveSoftware/Brave-Browser/Default"
            case .edge: "Microsoft Edge/Default"
            case .vivaldi: "Vivaldi/Default"
            default: nil
            }
            return path.map { base.appending(path: $0, directoryHint: .isDirectory) }
        }

        var isInstalled: Bool {
            switch self {
            case .zen: ZenImport.activeProfile() != nil
            case .firefox: Importers.firefoxProfile() != nil
            case .safari, .html: true
            default: chromiumProfile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            }
        }
    }

    enum Failure: Error { case notFound, needsFullDiskAccess }

    static func load(_ source: Source, file: URL? = nil) throws -> Result {
        switch source {
        case .zen:
            guard let profile = ZenImport.activeProfile() else { throw Failure.notFound }
            return try firefox(profile: profile)
        case .firefox:
            guard let profile = firefoxProfile() else { throw Failure.notFound }
            return try firefox(profile: profile)
        case .safari:
            return try safari()
        case .html:
            guard let file, let html = try? String(contentsOf: file, encoding: .utf8) else { throw Failure.notFound }
            return Result(bookmarks: bookmarksHTML(html))
        default:
            guard let profile = source.chromiumProfile else { throw Failure.notFound }
            return try chromium(profile: profile)
        }
    }

    // MARK: Firefox / Zen

    static func firefoxProfile() -> URL? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Firefox")
        return ZenImport.activeProfile(root: root)
    }

    static func firefox(profile: URL) throws -> Result {
        let rows = try query(profile.appending(path: "places.sqlite"), """
            SELECT b.id, b.type, b.parent, COALESCE(b.title, ''), COALESCE(p.url, ''), COALESCE(p.title, '')
            FROM moz_bookmarks b LEFT JOIN moz_places p ON p.id = b.fk
            """)
        var folders: [Int: (name: String, parent: Int)] = [:]
        for row in rows where row[1] == "2" { folders[Int(row[0]) ?? 0] = (row[3], Int(row[2]) ?? 0) }
        func path(_ id: Int) -> String {
            var names: [String] = [], current = id, depth = 0
            while let folder = folders[current], folder.parent != 0, depth < 20 {
                if !folder.name.isEmpty { names.insert(folder.name, at: 0) }
                current = folder.parent
                depth += 1
            }
            return names.joined(separator: "/")
        }
        let bookmarks = rows.compactMap { row -> Bookmark? in
            guard row[1] == "1", let url = webURL(row[4]) else { return nil }
            return Bookmark(url: url, title: row[3].isEmpty ? row[5] : row[3], folder: path(Int(row[2]) ?? 0))
        }
        let visits = try query(profile.appending(path: "places.sqlite"), """
            SELECT url, COALESCE(title, ''), visit_count, last_visit_date FROM moz_places
            WHERE last_visit_date IS NOT NULL AND hidden = 0 ORDER BY last_visit_date DESC LIMIT 20000
            """)
        let history = visits.compactMap { row -> HistoryEntry? in
            guard let url = webURL(row[0]), let micro = Double(row[3]) else { return nil }
            return HistoryEntry(url: url, title: row[1], date: Date(timeIntervalSince1970: micro / 1_000_000), visits: max(1, Int(row[2]) ?? 1))
        }
        return Result(bookmarks: bookmarks, history: history)
    }

    // MARK: Chromium

    static func chromium(profile: URL) throws -> Result {
        var result = Result()
        if let data = try? Data(contentsOf: profile.appending(path: "Bookmarks")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let roots = json["roots"] as? [String: Any] {
            func walk(_ node: [String: Any], folder: String) {
                if node["type"] as? String == "url", let url = webURL(node["url"] as? String ?? "") {
                    result.bookmarks.append(Bookmark(url: url, title: node["name"] as? String ?? "", folder: folder))
                }
                let name = node["name"] as? String ?? ""
                for child in node["children"] as? [[String: Any]] ?? [] {
                    walk(child, folder: node["type"] as? String == "folder" ? [folder, name].filter { !$0.isEmpty }.joined(separator: "/") : folder)
                }
            }
            for key in ["bookmark_bar", "other", "synced"] {
                if let root = roots[key] as? [String: Any] { walk(root, folder: root["name"] as? String ?? "") }
            }
        }
        if let rows = try? query(profile.appending(path: "History"), """
            SELECT url, COALESCE(title, ''), visit_count, last_visit_time FROM urls
            WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT 20000
            """) {
            // Chromium counts microseconds since 1601-01-01.
            result.history = rows.compactMap { row in
                guard let url = webURL(row[0]), let micro = Double(row[3]), micro > 0 else { return nil }
                return HistoryEntry(url: url, title: row[1], date: Date(timeIntervalSince1970: micro / 1_000_000 - 11_644_473_600),
                                    visits: max(1, Int(row[2]) ?? 1))
            }
        }
        if result.bookmarks.isEmpty && result.history.isEmpty { throw Failure.notFound }
        return result
    }

    // MARK: Safari

    static func safari() throws -> Result {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Safari")
        var result = Result()
        guard let data = try? Data(contentsOf: folder.appending(path: "Bookmarks.plist")) else { throw Failure.needsFullDiskAccess }
        if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            func walk(_ node: [String: Any], folder: String) {
                if node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf", let url = webURL(node["URLString"] as? String ?? "") {
                    let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? ""
                    result.bookmarks.append(Bookmark(url: url, title: title, folder: folder))
                }
                let title = node["Title"] as? String ?? ""
                // Reading List is a separate idea; the top-level containers' names aren't useful folders.
                guard title != "com.apple.ReadingList" else { return }
                let path = ["", "BookmarksBar", "BookmarksMenu"].contains(title) ? folder
                    : [folder, title].filter { !$0.isEmpty }.joined(separator: "/")
                for child in node["Children"] as? [[String: Any]] ?? [] { walk(child, folder: path) }
            }
            walk(plist, folder: "")
        }
        if let rows = try? query(folder.appending(path: "History.db"), """
            SELECT i.url, COALESCE(v.title, ''), i.visit_count, MAX(v.visit_time) FROM history_items i
            JOIN history_visits v ON v.history_item = i.id GROUP BY i.id ORDER BY 4 DESC LIMIT 20000
            """) {
            result.history = rows.compactMap { row in
                guard let url = webURL(row[0]), let seconds = Double(row[3]) else { return nil }
                return HistoryEntry(url: url, title: row[1], date: Date(timeIntervalSinceReferenceDate: seconds), visits: max(1, Int(row[2]) ?? 1))
            }
        }
        return result
    }

    // MARK: Bookmarks HTML (Netscape format, exported by every browser)

    static func bookmarksHTML(_ html: String) -> [Bookmark] {
        var stack: [String] = [], pendingFolder: String?
        var list: [Bookmark] = []
        let tokens = html.matches(of: /<(\/?)(dl|h3|a)\b([^>]*)>([^<]*)/.ignoresCase())
        for token in tokens {
            let closing = !token.output.1.isEmpty
            switch token.output.2.lowercased() {
            case "h3" where !closing: pendingFolder = decode(String(token.output.4))
            case "dl" where !closing: stack.append(pendingFolder ?? ""); pendingFolder = nil
            case "dl" where closing: _ = stack.popLast()
            case "a" where !closing:
                guard let href = String(token.output.3).firstMatch(of: /href\s*=\s*"([^"]*)"/.ignoresCase()),
                      let url = webURL(decode(String(href.output.1))) else { continue }
                let folder = stack.dropFirst().filter { !$0.isEmpty }.joined(separator: "/")
                list.append(Bookmark(url: url, title: decode(String(token.output.4)), folder: folder))
            default: break
            }
        }
        return list
    }

    private static func decode(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Helpers

    private static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }

    /// Copies the database (and its write-ahead log) aside and reads every row as strings.
    static func query(_ database: URL, _ sql: String) throws -> [[String]] {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: database.path) else {
            throw fm.fileExists(atPath: database.path) ? Failure.needsFullDiskAccess : Failure.notFound
        }
        let dir = fm.temporaryDirectory.appending(path: "eclipse-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appending(path: "db.sqlite")
        try fm.copyItem(at: database, to: copy)
        for suffix in ["-wal", "-shm"] {
            try? fm.copyItem(at: URL(filePath: database.path + suffix), to: URL(filePath: copy.path + suffix))
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw Failure.notFound
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.notFound }
        defer { sqlite3_finalize(statement) }
        var rows: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { i in
                sqlite3_column_text(statement, i).map { String(cString: $0) } ?? ""
            })
        }
        return rows
    }
}

extension BrowserStore {
    /// File › Import Bookmarks and History: everything lands in the Library (nothing new in the sidebar).
    func importLibrary(from source: Importers.Source) {
        var file: URL?
        if source == .html {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.html]
            panel.message = String(localized: "Choose a bookmarks file exported from any browser")
            guard panel.runModal() == .OK else { return }
            file = panel.url
        }
        Task {
            let alert = NSAlert()
            do {
                let picked = file
                let result = try await Task.detached { try Importers.load(source, file: picked) }.value
                let added = Library.shared.importBookmarks(result.bookmarks)
                Library.shared.importHistory(result.history)
                alert.messageText = String(localized: "Imported from \(source.title)")
                alert.informativeText = String(localized: "\(added) bookmarks and \(result.history.count) history entries. Find them in the Library (⌘Y) and in the address field.")
            } catch Importers.Failure.needsFullDiskAccess {
                alert.messageText = String(localized: "macOS is protecting \(source.title)’s data")
                alert.informativeText = String(localized: "Give Eclipse Full Disk Access in System Settings › Privacy & Security, or export the bookmarks to an HTML file in \(source.title) and import that file.")
                alert.addButton(withTitle: String(localized: "Open System Settings"))
                alert.addButton(withTitle: String(localized: "OK"))
                if alert.runModal() == .alertFirstButtonReturn,
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
                return
            } catch {
                alert.messageText = String(localized: "Nothing found in \(source.title)")
            }
            alert.runModal()
        }
    }

    /// Imports a passwords CSV (Passwords app: File › Export Passwords; Chrome, Firefox and Safari too).
    func importPasswords() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.message = String(localized: "Choose a passwords CSV. Delete the file afterwards: it is not encrypted.")
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let added = Passwords.shared.importCSV(text)
        let alert = NSAlert()
        alert.messageText = String(localized: "\(added) passwords imported")
        alert.informativeText = String(localized: "They are now encrypted inside Eclipse. Move the CSV file to the Trash: anyone could read it.")
        alert.addButton(withTitle: String(localized: "Move CSV to Trash"))
        alert.addButton(withTitle: String(localized: "Keep File"))
        if alert.runModal() == .alertFirstButtonReturn { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }
}

// MARK: - Sharing a Space

extension BrowserStore {
    /// Writes the active Space (pins, folders, Essentials, tabs; no logins or website data) to a file
    /// someone else can import into their Eclipse.
    func exportActiveSpace() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(Downloads.safeFilename(activeSpace.name)).eclipsespace"
        panel.message = String(localized: "Exports pins, folders and tabs. Logins and website data stay on this Mac.")
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? JSONEncoder().encode(SpaceState(activeSpace)) else { return }
        do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }

    /// Adds a shared Space as a new one, with fresh IDs so it gets its own website data.
    func importSpace() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .data]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
              var state = try? JSONDecoder().decode(SpaceState.self, from: data) else { return }
        func fresh(_ tabs: [TabState]) -> [TabState] { tabs.map { var t = $0; t.id = UUID(); return t } }
        func fresh(_ folder: FolderState) -> FolderState {
            var f = folder
            f.id = UUID(); f.tabs = fresh(f.tabs); f.folders = f.folders.map(fresh)
            return f
        }
        state.id = UUID()
        state.essentials = fresh(state.essentials)
        state.pinned = fresh(state.pinned)
        state.tabs = fresh(state.tabs)
        state.folders = state.folders.map(fresh)
        state.selectedTabID = nil
        let space = Space(state: state)
        space.isPrivate = isPrivate
        spaces.append(space)
        switchSpace(to: space)
    }
}
