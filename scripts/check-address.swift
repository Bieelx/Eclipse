// Runnable check for AddressInput. Run: ./scripts/check-address.sh
func expect(_ input: String, _ expected: String, engine: SearchEngine? = nil) {
    let got = AddressInput.url(for: input, engine: engine)?.absoluteString ?? "nil"
    precondition(got == expected, "\(input): expected \(expected), got \(got)")
}

@main struct Check {
    static func main() {
        expect("apple.com", "https://apple.com")
        expect("  apple.com/mac?x=1 ", "https://apple.com/mac?x=1")
        expect("https://example.org/a", "https://example.org/a")
        expect("localhost:3000", "http://localhost:3000")
        expect("192.168.0.1/admin", "http://192.168.0.1/admin")
        expect("about:blank", "about:blank")
        expect("swift concurrency", "https://www.google.com/search?q=swift%20concurrency")
        expect("hello", "https://www.google.com/search?q=hello")
        expect("1.5", "https://www.google.com/search?q=1.5")
        expect("file.txt", "https://file.txt") // ponytail: accepted ambiguity, any 2+ letter TLD counts
        // Typed script URLs must never run: they become searches.
        expect("javascript:alert(1)", "https://www.google.com/search?q=javascript:alert(1)")
        expect("JavaScript:alert(document.cookie)//x.com", "https://www.google.com/search?q=JavaScript:alert(document.cookie)//x.com")
        expect("javascript:void(0)", "https://www.google.com/search?q=javascript:void(0)")
        // Checks for alternative search engines
        expect("swift concurrency", "https://duckduckgo.com/?q=swift%20concurrency", engine: .duckDuckGo)
        expect("swift concurrency", "https://www.bing.com/search?q=swift%20concurrency", engine: .bing)
        expect("swift concurrency", "https://www.ecosia.org/search?q=swift%20concurrency", engine: .ecosia)
        expect("swift concurrency", "https://kagi.com/search?q=swift%20concurrency", engine: .kagi)
        precondition(AddressInput.url(for: "   ") == nil)
        print("address checks passed")
    }
}
