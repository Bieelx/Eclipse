import Foundation

@main
struct LanguageCheck {
    static func main() {
        let suite = "browser.language-check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        BrowserLanguage.apply("pt-BR", defaults: defaults)
        assert(defaults.stringArray(forKey: "AppleLanguages") == ["pt-BR"])
        assert(UserDefaults(suiteName: suite)!.stringArray(forKey: "AppleLanguages") == ["pt-BR"])
        BrowserLanguage.apply("en", defaults: defaults)
        assert(defaults.stringArray(forKey: "AppleLanguages") == ["en"])
        BrowserLanguage.apply("system", defaults: defaults)
        assert(defaults.persistentDomain(forName: suite)?["AppleLanguages"] == nil)
        BrowserLanguage.apply("invalid", defaults: defaults)
        assert(defaults.persistentDomain(forName: suite)?["AppleLanguages"] == nil)

        let resources = "build/DerivedData/Build/Products/Debug/Eclipse.app/Contents/Resources"
        let english = Bundle(path: resources + "/en.lproj")!
        assert(english.localizedString(forKey: "Extensions", value: nil, table: nil) == "Extensions")
        let portuguese = Bundle(path: resources + "/pt-BR.lproj")!
        assert(portuguese.localizedString(forKey: "Extensions", value: nil, table: nil) == "Extensões")
        assert(portuguese.localizedString(forKey: "New Tab", value: nil, table: nil) == "Nova aba")
        let format = portuguese.localizedString(forKey: "Remove “%@”?", value: nil, table: nil)
        assert(String(format: format, "Example") == "Remover “Example”?")
        let catalog = try! Data(contentsOf: URL(filePath: "Browser/Localizable.xcstrings"))
        let json = try! JSONSerialization.jsonObject(with: catalog) as! [String: Any]
        let strings = json["strings"] as! [String: [String: Any]]
        let placeholders = try! NSRegularExpression(pattern: "%(@|lld|ld|d|f)")
        func tokens(_ text: String) -> [String] {
            placeholders.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .map { String(text[Range($0.range, in: text)!]) }.sorted()
        }
        for (key, entry) in strings {
            if entry["shouldTranslate"] as? Bool == false { continue }
            let localizations = entry["localizations"] as! [String: [String: Any]]
            let unit = localizations["pt-BR"]!["stringUnit"] as! [String: String]
            let translated = unit["value"]!
            assert(!translated.isEmpty, "Empty translation: \(key)")
            assert(tokens(key) == tokens(translated), "Broken placeholders: \(key)")
            assert(portuguese.localizedString(forKey: key, value: nil, table: nil) == translated,
                   "Missing bundled translation: \(key)")
        }
        print("Language checks passed: overrides, system fallback, bundled translations, interpolation.")
    }
}
