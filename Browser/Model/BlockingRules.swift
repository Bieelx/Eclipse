import CryptoKit
import Foundation

nonisolated enum BlockingFilter: String, CaseIterable, Identifiable, Sendable {
    case ads = "easylist", trackers = "easyprivacy", ublock = "ublock"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ads: "EasyList"
        case .trackers: "EasyPrivacy"
        case .ublock: "uBlock Origin"
        }
    }
    /// Release files combined, in order, into this list. uBlock's lists are small, so one list holds them all.
    var parts: [String] {
        self == .ublock ? ["peter-lowe", "ublock-badware", "ublock-filters", "ublock-privacy", "ublock-quick-fixes", "ublock-unbreak"]
            : [rawValue]
    }
}

nonisolated struct BlockingSnapshot: Codable, Sendable {
    var lists: [String: Data]
    var version: String
    var updatedAt: Date?
}

/// Pure preparation of declarative WebKit rules. No downloaded JavaScript is executed.
nonisolated enum BlockingRules {
    static let maxBytes = 32 * 1024 * 1024
    static let maxSites = 500
    static let bundledVersion = "2026.10.16"
    static let releaseRoot = "https://github.com/bnema/ublock-webkit-filters/releases/"

    struct Prepared: Sendable {
        let json: String
        let fingerprint: String
        let count: Int
    }

    enum Failure: LocalizedError {
        case invalidList, invalidSite, tooManySites, download, checksum
        var errorDescription: String? {
            switch self {
            case .invalidList: String(localized: "The filter list is invalid or exceeds the supported size. Previous protection was kept.")
            case .invalidSite: String(localized: "Enter a valid website domain, such as example.com.")
            case .tooManySites: String(localized: "Use at most 500 domains.")
            case .download: String(localized: "Could not download the filter lists. Previous protection was kept.")
            case .checksum: String(localized: "The downloaded lists failed verification. Previous protection was kept.")
            }
        }
    }

    static func host(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains("@"), !text.contains("*"), !text.contains(where: \.isWhitespace),
              let url = URL(string: text.contains("://") ? text : "https://" + text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let raw = url.host()?.lowercased() else { return nil }
        let host = raw.hasSuffix(".") ? String(raw.dropLast()) : raw
        guard !host.isEmpty, host.utf8.count <= 253 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.unicodeScalars.allSatisfy(allowed.contains)
        }) else { return nil }
        return host
    }

    // ponytail: custom editing accepts domains only (500 max); add a tested ABP converter if full syntax is needed.
    static func domains(_ input: String) throws -> [String] {
        let lines = input.split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count <= maxSites else { throw Failure.tooManySites }
        let hosts = try lines.map { line in
            guard let host = host(line) else { throw Failure.invalidSite }
            return host
        }
        return Array(Set(hosts)).sorted()
    }

    static func matches(_ host: String, domains: [String]) -> Bool {
        domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func pattern(_ host: String) -> String {
        "^https?://([a-z0-9-]+\\.)*" + host.replacingOccurrences(of: ".", with: "\\.") + "[:/]"
    }

    /// Requests the bundled lists miss on sites people use daily. Page-level fixes live in blocking-scriptlets.js.
    static var builtin: [[String: Any]] { [
        // Outlook.com: the inbox ad row and the right-rail ad are fetched from these endpoints.
        ["trigger": ["url-filter": "^https?://outlook\\.live\\.com/ows/.*/OutlookOptions/AdsAggregate"], "action": ["type": "block"]],
        ["trigger": ["url-filter": "/owa\\.MailBoot~MessageAdList\\.json", "if-domain": ["*outlook.live.com"]], "action": ["type": "block"]],
        ["trigger": ["url-filter": "^https?://([a-z0-9-]+\\.)*outlookads\\.live\\.com[:/]"], "action": ["type": "block"]],
        ["trigger": ["url-filter": "^https?://([a-z0-9-]+\\.)*doubleclick\\.net[:/]", "if-domain": ["*youtube.com"]], "action": ["type": "block"]],
    // YouTube ad pings and the ad-break request; the player's own JSON is handled by the scriptlet.
    // WebKit's url-filter has no alternation, so one rule per path.
    ] + ["pagead/", "api/stats/ads", "ptracking", "youtubei/v1/player/ad_break"].map {
        ["trigger": ["url-filter": "^https?://([a-z0-9-]+\\.)*youtube\\.com/" + $0], "action": ["type": "block"]]
    } }

    /// Concatenates release parts into one rule array (uBlock's lists ship as several small files).
    static func combine(_ parts: [Data]) throws -> Data {
        if parts.count == 1 { return parts[0] }
        var rules: [Any] = []
        for part in parts {
            guard let array = try JSONSerialization.jsonObject(with: part) as? [Any] else { throw Failure.invalidList }
            rules += array
        }
        return try JSONSerialization.data(withJSONObject: rules)
    }

    static func prepare(_ data: Data, disabledSites: [String], hideCosmetic: Bool, extra: [[String: Any]] = []) throws -> Prepared {
        guard data.count <= maxBytes,
              var rules = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !rules.isEmpty, rules.count < 149_000 else { throw Failure.invalidList }
        rules += extra
        let actions: Set<String> = ["block", "block-cookies", "css-display-none", "ignore-previous-rules", "make-https"]
        for rule in rules {
            guard let trigger = rule["trigger"] as? [String: Any],
                  let filter = trigger["url-filter"] as? String, !filter.isEmpty, filter.utf8.count <= 8192,
                  let action = rule["action"] as? [String: Any], let type = action["type"] as? String,
                  actions.contains(type) else { throw Failure.invalidList }
            if type == "css-display-none" {
                guard let selector = action["selector"] as? String, !selector.isEmpty,
                      selector.utf8.count <= 64 * 1024 else { throw Failure.invalidList }
            }
        }
        if !hideCosmetic { rules.removeAll { ($0["action"] as? [String: Any])?["type"] as? String == "css-display-none" } }
        return try finish(rules, disabledSites: disabledSites)
    }

    static func custom(domains: [String], disabledSites: [String]) throws -> Prepared {
        guard domains.count <= maxSites, domains.allSatisfy({ host($0) == $0 }) else { throw Failure.invalidSite }
        let rules: [[String: Any]] = domains.map {
            ["trigger": ["url-filter": pattern($0)], "action": ["type": "block"]]
        }
        return try finish(rules, disabledSites: disabledSites)
    }

    private static func finish(_ input: [[String: Any]], disabledSites: [String]) throws -> Prepared {
        guard disabledSites.count <= maxSites, disabledSites.allSatisfy({ host($0) == $0 }) else { throw Failure.invalidSite }
        var rules = input
        // Exceptions belong in EVERY list: ignore-previous-rules cannot override another list.
        if !disabledSites.isEmpty {
            rules.append(["trigger": ["url-filter": ".*", "if-top-url": disabledSites.map(pattern)],
                          "action": ["type": "ignore-previous-rules"]])
        }
        // WebKit rejects an empty rule list. This no-op also permits clearing custom rules.
        if rules.isEmpty { rules = [["trigger": ["url-filter": ".*"], "action": ["type": "ignore-previous-rules"]]] }
        let data = try JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])
        return Prepared(json: String(decoding: data, as: UTF8.self), fingerprint: digest(data), count: input.count)
    }

    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
