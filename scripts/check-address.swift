// Runnable check for AddressInput. Run: ./scripts/check-address.sh
import Foundation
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
        // Keyword searches pick the site; an unknown first word is a normal search.
        expect("yt lo-fi beats", "https://www.youtube.com/results?search_query=lo-fi%20beats")
        expect("w Santos Dumont", "https://pt.wikipedia.org/w/index.php?search=Santos%20Dumont")
        expect("gh a&b", "https://github.com/search?q=a%26b")
        expect("zz top", "https://www.google.com/search?q=zz%20top")
        // Tracking parameters go, real ones stay.
        precondition(AddressInput.cleaned(URL(string: "https://a.com/p?id=7&utm_source=x&fbclid=1")!)?.absoluteString == "https://a.com/p?id=7")
        precondition(AddressInput.cleaned(URL(string: "https://a.com/p?utm_medium=y")!)?.absoluteString == "https://a.com/p")
        precondition(AddressInput.cleaned(URL(string: "https://a.com/p?q=1")!) == nil)
        precondition(AddressInput.url(for: "   ") == nil)
        precondition(AddressInput.teamsRecoveryURL(for: URL(string: "https://teams.microsoft.com/v2/unsupported-browser#isMac=true&env=work")!)?.absoluteString == "https://teams.microsoft.com/v2/")
        for raw in ["https://teams.microsoft.com/l/meetup-join/123?context=abc",
                    "https://teams.microsoft.com/v2/?meeting=123", "https://teams.microsoft.com.evil.test/v2/unsupported-browser",
                    "http://teams.microsoft.com/v2/unsupported-browser", "https://login.microsoftonline.com/v2/unsupported-browser"] {
            precondition(AddressInput.teamsRecoveryURL(for: URL(string: raw)!) == nil)
        }
        // Command field ranking: word starts only, host beats title, buried URL text doesn't count.
        let yt = URL(string: "https://www.youtube.com/watch?v=abc")!
        precondition(CommandRanking.score("you", title: "Lo-fi beats", url: yt) == 100)
        precondition(CommandRanking.score("lo-fi", title: "Lo-fi beats", url: yt) == 50)
        precondition(CommandRanking.score("eats", title: "Lo-fi beats", url: yt) == nil)
        precondition(CommandRanking.score("beats", title: "Lo-fi beats", url: yt) == 50)
        precondition(CommandRanking.score("watch", title: "Lo-fi beats", url: yt) == nil)
        precondition(CommandRanking.score("a", title: "Example Domain", url: URL(string: "https://example.com/a")) == nil)
        precondition(CommandRanking.score("docs", title: "Home", url: URL(string: "https://docs.google.com")) == 100)
        precondition(CommandRanking.score("google", title: "Home", url: URL(string: "https://docs.google.com")) == 40)
        precondition(CommandRanking.score("  ", title: "x", url: nil) == nil)
        precondition(CommandRanking.score("relatorio saude", title: "Relatório de Saúde", url: URL(string: "https://example.com")) == 50,
                     "command search must match accents independently")
        // Google's chrome-client format: one site suggestion, query echo removed.
        let google = Data(#"["youtu",["youtube","https://www.youtube.com/","https://m.youtube.com/","youtu"],["","YouTube","",""],[],{"google:suggesttype":["QUERY","NAVIGATION","NAVIGATION","QUERY"]}]"#.utf8)
        let parsed = SearchSuggestions.parse(google, query: "youtu")
        precondition(parsed == [.init(text: "youtube"), .init(text: "https://www.youtube.com/", url: URL(string: "https://www.youtube.com/"), title: "YouTube")])
        precondition(SearchSuggestions.parse(Data(#"["a",["ab","ac"]]"#.utf8), query: "a").map(\.text) == ["ab", "ac"])
        precondition(SearchSuggestions.parse(Data("junk".utf8), query: "a").isEmpty)
        print("address checks passed (including Teams recovery and untouched meeting/auth URLs)")
    }
}
