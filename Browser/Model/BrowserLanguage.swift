import Foundation

/// App-specific language override. Foundation and AppKit read AppleLanguages at launch.
nonisolated enum BrowserLanguage {
    static let key = "settings.language"

    static func apply(_ language: String, defaults: UserDefaults = .standard) {
        switch language {
        case "pt-BR", "en": defaults.set([language], forKey: "AppleLanguages")
        default: defaults.removeObject(forKey: "AppleLanguages")
        }
    }
}
