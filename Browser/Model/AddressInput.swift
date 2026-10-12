import Foundation

/// Turns whatever the user typed into the command field into a URL to load.
nonisolated enum AddressInput {
    // ponytail: hardcoded engine, add a setting when a second engine is wanted.
    static let searchURL = "https://www.google.com/search"

    static func url(for raw: String) -> URL? {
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
        var components = URLComponents(string: searchURL)!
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
