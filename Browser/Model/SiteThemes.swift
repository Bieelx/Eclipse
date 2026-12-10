import Foundation

/// Ready-made see-through themes for ~650 sites (YouTube, GitHub, Gemini…), from the Zen Internet
/// project (MIT, `Resources/site-themes-LICENSE.txt`). Each site has named features ("yt-Transparency",
/// "yt-no distractions $ No shorts…"); see-through ones are on by default, the rest are opt-in.
nonisolated enum SiteThemes {
    struct Feature: Identifiable, Hashable, Sendable {
        let id: String
        let css: String

        /// "yt-mini guide $ A minimal guide…" → title "mini guide", detail "A minimal guide…".
        var title: String {
            let name = id.components(separatedBy: " $ ")[0]
            let trimmed = name.replacing(/^[a-z0-9]+-/, with: "")
            return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
        }
        var detail: String? { id.components(separatedBy: " $ ").dropFirst().first }
        var isOnByDefault: Bool { id.lowercased().contains("transparen") || id.lowercased().contains("glass") }
    }

    private struct File: Decodable {
        let website: [String: [String: String]]
        let mapping: [String: [String]]?
    }

    private static let updated = SessionFile.url.deletingLastPathComponent().appending(path: "site-themes.json")

    /// Parsed once, on the first see-through page (the file is about 800 KB).
    private static let library: File? = {
        let bundled = Bundle.main.url(forResource: "site-themes", withExtension: "json")
        for url in [updated, bundled].compactMap(\.self) {
            if let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) { return file }
        }
        return nil
    }()

    /// "-ebay.com.css" → ("ebay", file).
    private static let anyTLD: [(String, String)] = (library?.website.keys ?? [:].keys).filter { $0.hasPrefix("-") }.map {
        (String($0.dropFirst().split(separator: ".")[0]), $0)
    }

    /// Theme file names that apply to `host`: exact, "+parent" (subdomains), "-name" (any TLD),
    /// plus the library's own aliases.
    static func files(for host: String) -> [String] {
        guard let library else { return [] }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        var names: [String] = []
        if library.website["\(bare).css"] != nil { names.append("\(bare).css") }
        let labels = bare.split(separator: ".")
        for i in labels.indices.dropLast() {
            let parent = labels[i...].joined(separator: ".")
            if library.website["+\(parent).css"] != nil { names.append("+\(parent).css") }
        }
        // "-google.com.css" also covers google.com.br, google.de…
        for (name, file) in anyTLD where bare.hasPrefix(name + ".") { names.append(file) }
        for (file, domains) in library.mapping ?? [:] where domains.contains(bare) && !domains.contains("-" + bare) {
            names.append(file.hasSuffix(".css") ? file : file + ".css")
        }
        return names
    }

    static func hasTheme(_ host: String) -> Bool { !files(for: host).isEmpty }

    static func features(for host: String) -> [Feature] {
        guard let library else { return [] }
        return files(for: host).flatMap { file in
            (library.website[file] ?? [:]).sorted { $0.key < $1.key }.map { Feature(id: $0.key, css: $0.value) }
        }
    }

    /// CSS for the features switched on for this host.
    static func css(for host: String, overrides: [String: Bool]) -> String {
        features(for: host).filter { overrides[$0.id] ?? $0.isOnByDefault }.map(\.css).joined(separator: "\n")
    }

    // MARK: Updates

    static let sourceURL = URL(string: "https://raw.githubusercontent.com/sameerasw/my-internet/main/styles.json")!

    /// Downloads the latest library. Features that load anything from the network (`url(http…)`,
    /// `@import`) are dropped: CSS can leak what a page shows to the server it loads from. Takes
    /// effect on the next launch. Returns the number of sites.
    @concurrent static func update() async throws -> Int {
        let (data, _) = try await URLSession(configuration: .ephemeral).data(from: sourceURL)
        guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let website = json["website"] as? [String: [String: String]] else { throw CocoaError(.fileReadCorruptFile) }
        let unsafe = /url\(\s*["']?\s*(https?:|\/\/)|@import/
        json["website"] = website.mapValues { $0.filter { $0.value.firstMatch(of: unsafe.ignoresCase()) == nil } }
        let cleaned = try JSONSerialization.data(withJSONObject: json)
        _ = try JSONDecoder().decode(File.self, from: cleaned)
        try cleaned.write(to: updated, options: .atomic)
        return website.count
    }
}
