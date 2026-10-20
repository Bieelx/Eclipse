import Compression
import Foundation

/// Reads Zen's own session store (zen-sessions.jsonlz4) into new Spaces. See docs/zen-migration.md.
/// Pure: no AppKit and no live model, so scripts/check-zen.sh can compile it alone.
/// Reads only Space layout, URLs and titles; never cookies, passwords, history or form data.
nonisolated enum ZenImport {
    nonisolated struct Summary: Equatable, Sendable {
        var spaces = 0, essentials = 0, pinned = 0, tabs = 0, skipped = 0, folders = 0
    }

    nonisolated struct Result: Sendable {
        var spaces: [SpaceState]
        var summary: Summary
    }

    nonisolated enum Failure: Error { case noSession, notMozLz4, corrupt }

    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/zen", directoryHint: .isDirectory)
    }

    /// Newest first: Zen's live store, its clean-shutdown backup, then Firefox's session (nests Zen data per window).
    static let sessionFiles = ["zen-sessions.jsonlz4", "zen-sessions-backup/clean.jsonlz4",
                               "sessionstore-backups/recovery.jsonlz4"]

    static func sessionFile(in profile: URL) -> URL? {
        sessionFiles.map { profile.appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The profile named by installs.ini `Default=`. profiles.ini's default is not the profile in use.
    static func activeProfile(root: URL = root) -> URL? {
        guard let ini = try? String(contentsOf: root.appending(path: "installs.ini"), encoding: .utf8) else { return nil }
        return ini.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("Default=") }
            .map { line -> URL in
                let path = line.dropFirst("Default=".count).trimmingCharacters(in: .whitespaces)
                return path.hasPrefix("/") ? URL(filePath: path, directoryHint: .isDirectory)
                    : root.appending(path: path, directoryHint: .isDirectory)
            }
            .first { sessionFile(in: $0) != nil }
    }

    /// Copies the store first: Zen rewrites it every few seconds while running. The original is only read.
    static func load(profile: URL) throws -> Result {
        guard let source = sessionFile(in: profile) else { throw Failure.noSession }
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appending(path: "zen-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let copy = temp.appending(path: "session.jsonlz4")
        try fm.copyItem(at: source, to: copy)
        return try spaces(fromJSON: decodeMozLz4(Data(contentsOf: copy)))
    }

    // MARK: mozLz4

    /// "mozLz40\0", uint32 LE decompressed size, then one raw LZ4 block (not an LZ4 frame).
    static func decodeMozLz4(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 12, bytes.prefix(8).elementsEqual("mozLz40\0".utf8) else { throw Failure.notMozLz4 }
        let size = bytes[8..<12].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size < 1 << 30 else { throw Failure.corrupt }
        var out = [UInt8](repeating: 0, count: size)
        let written = bytes.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, size, src.baseAddress! + 12, src.count - 12,
                                          nil, COMPRESSION_LZ4_RAW)
            }
        }
        guard written == size else { throw Failure.corrupt }
        return Data(out)
    }

    // MARK: Mapping

    private typealias Object = [String: Any]

    /// Zen spaces -> fresh SpaceStates (new UUIDs: Space.id keys its WKWebsiteDataStore).
    /// Per Space, in tabs[] order: Essentials (global ones copied into every Space), pins and regular tabs.
    /// Pins with a folder `groupId` go into that folder; nested folders merge into their top-level one.
    static func spaces(fromJSON json: Data) throws -> Result {
        guard var root = try JSONSerialization.jsonObject(with: json) as? Object else { throw Failure.corrupt }
        if root["tabs"] == nil, let window = (root["windows"] as? [Object])?.first { root = window }
        let tabs = root["tabs"] as? [Object] ?? []
        var zenSpaces = root["spaces"] as? [Object] ?? []
        if zenSpaces.isEmpty, !tabs.isEmpty { zenSpaces = [["name": "Zen"]] }

        let uuids = zenSpaces.map { $0["uuid"] as? String }
        var states = zenSpaces.enumerated().map { i, space in
            let name = (space["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Zen \(i + 1)"
            // Golden-ratio steps, as in BrowserStore.addSpace, when Zen has no usable colour.
            let hue = hue(of: space) ?? (0.6 + 0.618 * Double(i)).truncatingRemainder(dividingBy: 1)
            return SpaceState(id: UUID(), name: name, hue: hue, pinned: [], tabs: [], selectedTabID: nil)
        }
        var summary = Summary(spaces: states.count)

        // Folders keep Zen's nesting: id -> parentId, built per Space as a small reference tree.
        let zenFolders = root["folders"] as? [Object] ?? []
        var parents: [String: String?] = [:]
        for f in zenFolders { if let id = f["id"] as? String { parents[id] = f["parentId"] as? String } }
        let zenByID = Dictionary(zenFolders.compactMap { f in (f["id"] as? String).map { ($0, f) } }) { a, _ in a }
        final class Node {
            var state: FolderState
            var children: [Node] = []
            init(_ state: FolderState) { self.state = state }
            var resolved: FolderState { var s = state; s.folders = children.map(\.resolved); return s }
        }
        var nodes: [String: Node] = [:] // "<space index> <zen folder id>"
        var roots = Array(repeating: [Node](), count: states.count)
        // A folder whose parent is missing (or loops) sits at the top level of its Space.
        func node(_ id: String, in i: Int, visiting: Set<String> = []) -> Node {
            let key = "\(i) \(id)"
            if let existing = nodes[key] { return existing }
            let folder = zenByID[id]
            let name = (folder?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Folder"
            let created = Node(FolderState(id: UUID(), name: name, isOpen: !flag(folder?["collapsed"]), tabs: []))
            nodes[key] = created
            summary.folders += 1
            if let parent = parents[id] ?? nil, parents[parent] != nil, !visiting.contains(parent) {
                node(parent, in: i, visiting: visiting.union([id])).children.append(created)
            } else {
                roots[i].append(created)
            }
            return created
        }
        for f in zenFolders {
            guard let id = f["id"] as? String, !states.isEmpty else { continue }
            _ = node(id, in: uuids.firstIndex { $0 != nil && $0 == f["workspaceId"] as? String } ?? 0)
        }

        for tab in tabs {
            let pinned = flag(tab["pinned"]), essential = flag(tab["zenEssential"])
            guard !flag(tab["zenIsEmpty"]), !flag(tab["zenIsGlance"]),
                  let state = tabState(tab, pinned: pinned) else {
                summary.skipped += 1
                continue
            }
            let workspace = tab["zenWorkspace"] as? String
            if essential, workspace == nil {
                // Global Essential: one copy per Space, each with its own id.
                for i in states.indices { states[i].essentials.append(TabState(id: UUID(), url: state.url, title: state.title)) }
                summary.essentials += 1
                continue
            }
            // Unknown or missing workspace falls back to the first Space.
            let i = uuids.firstIndex { $0 != nil && $0 == workspace } ?? 0
            guard states.indices.contains(i) else { summary.skipped += 1; continue }
            if essential {
                states[i].essentials.append(state); summary.essentials += 1
            } else if pinned, let group = tab["groupId"] as? String, parents[group] != nil {
                // A pin whose folder lives in another Space gets a same-named folder in its own.
                node(group, in: i).state.tabs.append(state); summary.pinned += 1
            } else if pinned {
                states[i].pinned.append(state); summary.pinned += 1
            } else {
                states[i].tabs.append(state); summary.tabs += 1
            }
            if flag(tab["_zenIsActiveTab"]), states[i].selectedTabID == nil { states[i].selectedTabID = state.id }
        }
        for i in states.indices { states[i].folders = roots[i].map(\.resolved) }
        return Result(spaces: states, summary: summary)
    }

    /// Pins use their home URL (`_zenPinnedInitialState`), which may differ from where they drifted to.
    private static func tabState(_ tab: Object, pinned: Bool) -> TabState? {
        let entries = tab["entries"] as? [Object] ?? []
        let index = tab["index"] as? Int ?? entries.count
        let current = entries.indices.contains(index - 1) ? entries[index - 1] : entries.last
        let home = (tab["_zenPinnedInitialState"] as? Object)?["entry"] as? Object
        let candidates = pinned ? [home, current] : [current]
        guard let entry = candidates.compactMap({ $0 }).first(where: { webURL($0["url"]) != nil }),
              let url = webURL(entry["url"]) else { return nil }
        let label = (tab["zenStaticLabel"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return TabState(id: UUID(), url: url, title: label ?? entry["title"] as? String ?? "")
    }

    /// Drops about:, chrome:, moz-extension:, view-source: and anything else WebKit should not reopen.
    private static func webURL(_ value: Any?) -> URL? {
        guard let string = value as? String, let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private static func flag(_ value: Any?) -> Bool { value as? Bool ?? false }

    /// First gradient colour -> hue. Current Zen stores {c: [r, g, b]}; older builds a "#rrggbb" string.
    static func hue(of space: [String: Any]) -> Double? {
        guard let first = ((space["theme"] as? Object)?["gradientColors"] as? [Any])?.first else { return nil }
        let value = (first as? Object)?["c"] ?? first
        var rgb: [Double]
        if let c = value as? [Double], c.count >= 3 {
            rgb = Array(c.prefix(3))
        } else if let hex = value as? String, hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) {
            rgb = [Double(v >> 16 & 0xFF), Double(v >> 8 & 0xFF), Double(v & 0xFF)]
        } else {
            return nil
        }
        rgb = rgb.map { $0 / 255 }
        let (r, g, b) = (rgb[0], rgb[1], rgb[2])
        let hi = max(r, g, b), d = hi - min(r, g, b)
        guard d > 0.0001 else { return nil } // grey has no hue
        let h: Double = hi == r ? (g - b) / d : hi == g ? (b - r) / d + 2 : (r - g) / d + 4
        return (h / 6 + 1).truncatingRemainder(dividingBy: 1)
    }
}
