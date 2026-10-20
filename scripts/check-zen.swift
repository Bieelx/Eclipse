// Runnable check for ZenImport against a synthetic fixture. Run: ./scripts/check-zen.sh
// With a path (./scripts/check-zen.sh <file.jsonlz4>) it decodes that file and prints counts only.
import Compression
import Foundation

/// mozLz4 with a literal-only LZ4 block: one sequence, no match. Independent of Apple's encoder.
func literalMozLz4(_ payload: Data) -> Data {
    var out = Data("mozLz40\0".utf8)
    withUnsafeBytes(of: UInt32(payload.count).littleEndian) { out.append(contentsOf: $0) }
    var n = payload.count
    out.append(UInt8(min(n, 15) << 4))
    if n >= 15 {
        n -= 15
        while n >= 255 { out.append(255); n -= 255 }
        out.append(UInt8(n))
    }
    return out + payload
}

/// mozLz4 using Apple's LZ4 raw encoder, which emits real back-references.
func appleMozLz4(_ payload: Data) -> Data {
    let src = [UInt8](payload)
    var dst = [UInt8](repeating: 0, count: src.count + src.count / 200 + 64)
    let n = compression_encode_buffer(&dst, dst.count, src, src.count, nil, COMPRESSION_LZ4_RAW)
    precondition(n > 0, "encode failed")
    var out = Data("mozLz40\0".utf8)
    withUnsafeBytes(of: UInt32(src.count).littleEndian) { out.append(contentsOf: $0) }
    return out + dst.prefix(n)
}

func expect<T: Equatable>(_ got: T, _ want: T, _ what: String) {
    precondition(got == want, "\(what): expected \(want), got \(got)")
}

func urls(_ tabs: [TabState]) -> [String] { tabs.map { $0.url?.absoluteString ?? "nil" } }

@main struct Check {
    static func main() throws {
        let args = CommandLine.arguments
        if args.count > 1 {
            let r = try ZenImport.spaces(fromJSON: ZenImport.decodeMozLz4(Data(contentsOf: URL(filePath: args[1]))))
            print(r.summary)
            for (i, s) in r.spaces.enumerated() {
                print("space \(i + 1): essentials \(s.essentials.count), pinned \(s.pinned.count), tabs \(s.tabs.count), "
                      + "folders \(s.folders.map(\.tabs.count)), selected \(s.selectedTabID != nil)")
            }
            return
        }

        let fixture = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "fixtures/zen-sessions.json")
        let json = try Data(contentsOf: fixture)

        // Decoding: both encoders, plus bad input.
        expect(try ZenImport.decodeMozLz4(literalMozLz4(json)), json, "literal-only block")
        let repetitive = Data(String(repeating: "{\"url\":\"https://a.example/\"},", count: 500).utf8)
        expect(try ZenImport.decodeMozLz4(appleMozLz4(repetitive)), repetitive, "block with matches")
        precondition((try? ZenImport.decodeMozLz4(Data("notmozlz4data".utf8))) == nil, "bad magic accepted")
        var wrongSize = literalMozLz4(json)
        wrongSize[8] &+= 1
        precondition((try? ZenImport.decodeMozLz4(wrongSize)) == nil, "size mismatch accepted")

        // Locating + loading through a fake Zen root.
        let root = FileManager.default.temporaryDirectory.appending(path: "check-zen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = root.appending(path: "Profiles/abc.Default (release)")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try literalMozLz4(json).write(to: profile.appending(path: "zen-sessions.jsonlz4"))
        try "[ABC]\nDefault=Profiles/missing\n\n[DEF]\nDefault=Profiles/abc.Default (release)\nLocked=1\n"
            .write(to: root.appending(path: "installs.ini"), atomically: true, encoding: .utf8)
        expect(ZenImport.activeProfile(root: root)?.standardizedFileURL.path, profile.standardizedFileURL.path, "profile")
        let r = try ZenImport.load(profile: profile)

        // Mapping.
        expect(r.summary, ZenImport.Summary(spaces: 3, essentials: 3, pinned: 4, tabs: 3, skipped: 4, folders: 4), "summary")
        let (work, unnamed, legacy) = (r.spaces[0], r.spaces[1], r.spaces[2])
        expect(r.spaces.map(\.name), ["Work", "Zen 2", "Legacy"], "names")
        expect(Set(r.spaces.map(\.id)).count, 3, "fresh ids")
        expect(work.hue, 0, "red hue")
        precondition(abs(unnamed.hue - 0.218) < 0.0001, "fallback hue \(unnamed.hue)")
        precondition(abs(legacy.hue - 1.0 / 3) < 0.0001, "hex hue \(legacy.hue)")
        expect(urls(work.essentials), ["https://global-one.example/", "https://work-essential.example/",
                                       "https://global-two.example/"], "work essentials")
        expect(work.essentials.map(\.title), ["Global One", "Work Essential", "Global Two"], "essential titles")
        expect(urls(work.pinned), ["https://grouped.example/", "http://renamed.example/"], "work pins")
        expect(work.pinned.map(\.title), ["Grouped", "Renamed"], "pin titles")
        // Nesting is kept (Folder > Nested > Deeper); a folder with a missing parent is top-level.
        expect(work.folders.map(\.name), ["Folder"], "work folders")
        expect(work.folders[0].isOpen, false, "collapsed folder")
        expect(urls(work.folders[0].tabs), ["https://pin-home.example/"], "folder tabs")
        expect(work.folders[0].folders.map(\.name), ["Nested"], "subfolder")
        expect(work.folders[0].folders[0].folders.map(\.name), ["Deeper"], "sub-subfolder")
        expect(urls(work.folders[0].folders[0].folders[0].tabs), ["https://deep.example/"], "deep tab")
        expect(unnamed.folders.map(\.name), ["Folder"], "unnamed folder")
        expect(unnamed.folders[0].isOpen, true, "open folder")
        expect(unnamed.folders[0].tabs.count, 0, "empty folder")
        expect(legacy.folders.count, 0, "legacy folders")
        expect(urls(work.tabs), ["https://current.example/", "https://orphan.example/"], "work tabs")
        expect(work.selectedTabID, work.tabs[0].id, "active tab")
        expect(urls(unnamed.essentials), ["https://global-one.example/", "https://global-two.example/"], "copied essentials")
        expect(unnamed.pinned.count, 0, "second space pins")
        expect(urls(unnamed.tabs), ["https://home-tab.example/"], "second space tabs")
        expect(urls(legacy.essentials), urls(unnamed.essentials), "copied essentials")
        expect(legacy.tabs.count, 0, "legacy tabs")
        func folderTabs(_ f: [FolderState]) -> [TabState] { f.flatMap { $0.tabs + folderTabs($0.folders) } }
        let ids = r.spaces.flatMap { $0.essentials + folderTabs($0.folders) + $0.pinned + $0.tabs }.map(\.id)
        expect(Set(ids).count, ids.count, "unique tab ids")

        // Sessionstore fallback shape: Zen data nested in windows[0].
        let wrapped = try JSONSerialization.data(withJSONObject: ["windows": [JSONSerialization.jsonObject(with: json)]])
        expect(try ZenImport.spaces(fromJSON: wrapped).summary, r.summary, "windows[0] fallback")

        // Sessions saved before Essentials or folders existed still decode, with none.
        let old = Data("""
            {"spaces": [{"id": "00000000-0000-0000-0000-000000000001", "name": "P", "hue": 0.6, "pinned": [], "tabs": []}],
             "activeSpaceID": "00000000-0000-0000-0000-000000000001", "sidebarVisible": true}
            """.utf8)
        let decoded = try JSONDecoder().decode(SessionSnapshot.self, from: old)
        expect(decoded.spaces[0].essentials.count, 0, "old session essentials")
        expect(decoded.spaces[0].folders.count, 0, "old session folders")
        let session = SessionSnapshot(spaces: r.spaces, activeSpaceID: work.id, sidebarVisible: true)
        expect(try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(session)), session, "round trip")
        print("zen import checks passed")
    }
}
