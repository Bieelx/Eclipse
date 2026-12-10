import Foundation

public nonisolated enum SearchEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case google = "Google"
    case duckDuckGo = "DuckDuckGo"
    case bing = "Bing"
    case ecosia = "Ecosia"
    case kagi = "Kagi"

    public var id: String { rawValue }

    public var searchURLString: String {
        switch self {
        case .google: return "https://www.google.com/search"
        case .duckDuckGo: return "https://duckduckgo.com/"
        case .bing: return "https://www.bing.com/search"
        case .ecosia: return "https://www.ecosia.org/search"
        case .kagi: return "https://kagi.com/search"
        }
    }
}

/// Turns whatever the user typed into the command field into a URL to load.
nonisolated enum AddressInput {
    static let searchEngineKey = "settings.searchEngine"

    static var defaultEngine: SearchEngine {
        if let raw = UserDefaults.standard.string(forKey: searchEngineKey),
           let engine = SearchEngine(rawValue: raw) {
            return engine
        }
        return .google
    }

    static func url(for raw: String, engine: SearchEngine? = nil) -> URL? {
        let activeEngine = engine ?? defaultEngine
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains(where: \.isWhitespace) {
            if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
               ["http", "https", "file", "about", "data"].contains(scheme) {
                return url
            }
            if let host = hostPart(of: text), looksLikeHost(host) {
                let scheme = isLocal(host) ? "http" : "https"
                return URL(string: "\(scheme)://\(text)")
            }
        }
        if let url = keywordSearch(text) { return url }
        var components = URLComponents(string: activeEngine.searchURLString)!
        components.queryItems = [URLQueryItem(name: "q", value: text)]
        return components.url
    }

    /// Teams persists its unsupported-browser screen in history. Re-enter the web client once
    /// instead of restoring that dead end; never rewrite meetings, login URLs, or lookalike hosts.
    static func teamsRecoveryURL(for url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https",
              ["teams.microsoft.com", "teams.cloud.microsoft"].contains(url.host()?.lowercased() ?? ""),
              url.path().lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "v2/unsupported-browser"
        else { return nil }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.path = "/v2/"
        parts?.query = nil
        parts?.fragment = nil
        return parts?.url
    }

    /// "yt cats" searches YouTube directly, and so on; the first word picks the site.
    static let keywords: [(keyword: String, name: String, url: String)] = [
        ("yt", "YouTube", "https://www.youtube.com/results?search_query="),
        ("g", "Google", "https://www.google.com/search?q="),
        ("ddg", "DuckDuckGo", "https://duckduckgo.com/?q="),
        ("w", "Wikipedia", "https://pt.wikipedia.org/w/index.php?search="),
        ("we", "Wikipedia (English)", "https://en.wikipedia.org/w/index.php?search="),
        ("gh", "GitHub", "https://github.com/search?q="),
        ("m", "Google Maps", "https://www.google.com/maps/search/"),
        ("img", "Google Images", "https://www.google.com/search?tbm=isch&q="),
        ("tr", "Google Translate", "https://translate.google.com/?sl=auto&tl=pt&text="),
        ("ml", "Mercado Livre", "https://lista.mercadolivre.com.br/"),
        ("amz", "Amazon", "https://www.amazon.com.br/s?k="),
        ("r", "Reddit", "https://www.reddit.com/search/?q="),
        ("so", "Stack Overflow", "https://stackoverflow.com/search?q="),
        ("x", "X", "https://x.com/search?q="),
        ("ig", "Instagram", "https://www.instagram.com/explore/search/keyword/?q="),
        ("sp", "Spotify", "https://open.spotify.com/search/"),
        ("nf", "Netflix", "https://www.netflix.com/search?q="),
        ("ai", "Perplexity", "https://www.perplexity.ai/search?q="),
    ]

    static func keywordSearch(_ text: String) -> URL? {
        let parts = text.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let entry = keywords.first(where: { $0.keyword == parts[0].lowercased() }) else { return nil }
        let query = String(parts[1]).addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? String(parts[1])
        return URL(string: entry.url + query)
    }

    // MARK: Clean links

    /// Ad and analytics tags that only follow you around; links work the same without them.
    static let trackingParameters: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id",
        "igshid", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "oly_anon_id", "oly_enc_id", "vero_id", "rb_clickid",
        "s_cid", "ef_id", "_openstat", "srsltid",
    ]

    /// The URL without tracking parameters (utm_* included), or nil when there was nothing to strip.
    static func cleaned(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems, !items.isEmpty else { return nil }
        let kept = items.filter { !$0.name.lowercased().hasPrefix("utm_") && !trackingParameters.contains($0.name.lowercased()) }
        guard kept.count != items.count else { return nil }
        components.queryItems = kept.isEmpty ? nil : kept
        return components.url
    }

    /// "example.com:8080/path" -> "example.com"
    private static func hostPart(of text: String) -> String? {
        let authority = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        let host = authority.split(separator: ":").first.map(String.init)
        return host?.isEmpty == false ? host : nil
    }

    private static func isLocal(_ host: String) -> Bool {
        host == "localhost" || host.hasSuffix(".local") || isIPv4(host)
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    private static func looksLikeHost(_ host: String) -> Bool {
        if isLocal(host) { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2,
              tld.allSatisfy(\.isLetter) else { return false }
        return labels.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
    }
}

nonisolated extension CharacterSet {
    static let urlQueryValueAllowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))
}

/// Search suggestions from the engine as you type. Google gets Google's, including the site it
/// would send you to; everything else asks DuckDuckGo, which keeps no logs. Off in Settings › General.
nonisolated enum SearchSuggestions {
    static let key = "settings.searchSuggestions"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    struct Suggestion: Hashable, Sendable {
        let text: String
        /// Set for a site suggestion ("youtu" → youtube.com): opens directly instead of searching.
        var url: URL?
        var title: String?
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        return URLSession(configuration: configuration)
    }()

    @concurrent static func fetch(_ query: String) async -> [Suggestion] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard isEnabled, !text.isEmpty, text.count < 120, !text.contains("://") else { return [] }
        let google = AddressInput.defaultEngine == .google
        var components = URLComponents(string: google
            ? "https://suggestqueries.google.com/complete/search?client=chrome&ie=utf-8&oe=utf-8"
            : "https://duckduckgo.com/ac/?type=list")!
        let language = Locale.preferredLanguages.first ?? "en"
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "q", value: text)]
            + (google ? [URLQueryItem(name: "hl", value: language)] : [])
        guard let url = components.url, let (data, _) = try? await session.data(from: url) else { return [] }
        return parse(data, query: text)
    }

    /// `[query, [texts], [titles], [], {"google:suggesttype": [...]}]`; DuckDuckGo sends only the first two.
    static func parse(_ data: Data, query: String) -> [Suggestion] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [Any], json.count > 1,
              let texts = json[1] as? [String] else { return [] }
        let titles = json.count > 2 ? json[2] as? [String] ?? [] : []
        let types = (json.count > 4 ? json[4] as? [String: Any] : nil)?["google:suggesttype"] as? [String] ?? []
        var sites = 0
        var result: [Suggestion] = []
        for (index, text) in texts.enumerated() where text.lowercased() != query.lowercased() {
            if index < types.count, types[index] == "NAVIGATION" {
                // At most one site, and only a web address.
                guard sites == 0, let url = URL(string: text), ["http", "https"].contains(url.scheme ?? "") else { continue }
                sites += 1
                let title = index < titles.count && !titles[index].isEmpty ? titles[index] : nil
                result.append(Suggestion(text: text, url: url, title: title))
            } else {
                result.append(Suggestion(text: text))
            }
            if result.count == 6 { break }
        }
        return result
    }
}

/// How well a page answers what was typed, for the command field. Every word has to start a word
/// of the title or a part of the host; matches buried in a URL's path or query don't count, since
/// those made every open tab show up for any letter. nil means "don't show".
nonisolated enum CommandRanking {
    static func words(_ query: String) -> [String] {
        normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Prepare once per page change, rather than parsing URLs and folding titles for each key.
    struct Page: Sendable {
        private let host: String
        private let labels: [Substring]
        private let title: String
        private let wordStarts: [String.Index]

        init(title: String, url: URL?) {
            let host = CommandRanking.normalized(url?.host() ?? "")
            self.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            labels = self.host.split(separator: ".")
            self.title = CommandRanking.normalized(title)
            var starts: [String.Index] = []
            var boundary = true
            for index in self.title.indices {
                let character = self.title[index]
                if boundary && (character.isLetter || character.isNumber) { starts.append(index) }
                boundary = !character.isLetter && !character.isNumber
            }
            wordStarts = starts
        }

        func score(_ words: [String]) -> Int? {
            guard !words.isEmpty else { return nil }
            var score = 0
            for word in words {
                if host.hasPrefix(word) { score += 100 }
                else if wordStarts.contains(where: { title[$0...].hasPrefix(word) }) { score += 50 }
                else if labels.contains(where: { $0.hasPrefix(word) }) { score += 40 }
                else { return nil }
            }
            return score / words.count
        }
    }

    static func score(_ query: String, title: String, url: URL?) -> Int? {
        Page(title: title, url: url).score(words(query))
    }
}
