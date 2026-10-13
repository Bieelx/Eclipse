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
        var components = URLComponents(string: activeEngine.searchURLString)!
        components.queryItems = [URLQueryItem(name: "q", value: text)]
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
