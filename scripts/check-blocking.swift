import Foundation

@main struct CheckBlockingRules {
    static func main() throws {
        assert(BlockingRules.host(" HTTPS://Example.COM/path ") == "example.com")
        assert(BlockingRules.host("example.com.") == "example.com")
        for invalid in ["", "https://user:password@example.com", "*.example.com", "a..com", "-bad.com", "file:///tmp/a", "x y.com", "evil.com|.*"] {
            assert(BlockingRules.host(invalid) == nil, invalid)
        }
        assert(BlockingRules.matches("sub.example.com", domains: ["example.com"]))
        assert(!BlockingRules.matches("notexample.com", domains: ["example.com"]))
        assert(!BlockingRules.matches("example.com.evil.org", domains: ["example.com"]))
        let domains = try BlockingRules.domains("Example.com\n\nhttps://example.com/a\nlocalhost")
        assert(domains == ["example.com", "localhost"])
        let json = Data(#"[{"trigger":{"url-filter":"ads"},"action":{"type":"block"}},{"trigger":{"url-filter":".*"},"action":{"type":"css-display-none","selector":".ad"}}]"#.utf8)
        let prepared = try BlockingRules.prepare(json, disabledSites: ["example.com"], hideCosmetic: false)
        let rules = try JSONSerialization.jsonObject(with: Data(prepared.json.utf8)) as! [[String: Any]]
        assert(rules.count == 2)
        assert((rules.last!["action"] as! [String: String])["type"] == "ignore-previous-rules")
        let pattern = ((rules.last!["trigger"] as! [String: Any])["if-top-url"] as! [String])[0]
        for url in ["https://example.com/", "http://a.b.example.com:8000/"] {
            assert(url.range(of: pattern, options: .regularExpression) != nil)
        }
        for url in ["https://example.com.evil.org/", "https://notexample.com/", "https://evil.org/example.com/"] {
            assert(url.range(of: pattern, options: .regularExpression) == nil)
        }
        let repeated = try BlockingRules.prepare(json, disabledSites: ["example.com"], hideCosmetic: false)
        assert(prepared.fingerprint == repeated.fingerprint)
        for invalid in ["[]", "{}", #"[{"trigger":{"url-filter":".*"},"action":{"type":"redirect","url":"https://evil.org"}}]"#] {
            do { _ = try BlockingRules.prepare(Data(invalid.utf8), disabledSites: [], hideCosmetic: true); assertionFailure("invalid rule accepted") }
            catch {}
        }
        do { _ = try BlockingRules.domains(Array(repeating: "example.com", count: 501).joined(separator: "\n")); assertionFailure("limit ignored") }
        catch {}
        print("PASS: domain validation, domain boundaries, exceptions, cosmetic filtering, deterministic hashes, invalid lists and limits")
    }
}
