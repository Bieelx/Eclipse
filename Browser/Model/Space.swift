import AppKit
import Foundation
import Observation
import WebKit

/// Where a tab lives in its Space's sidebar: icon tiles, pinned rows or the regular list.
enum TabSection: CaseIterable {
    case essentials, pinned, tabs

    var list: ReferenceWritableKeyPath<Space, [BrowserTab]> {
        switch self {
        case .essentials: \.essentials
        case .pinned: \.pinnedTabs
        case .tabs: \.tabs
        }
    }
}

/// A collapsible group of pinned tabs. Flat: nested Zen folders merge into their top-level one.
@Observable
final class TabFolder: Identifiable {
    let id: UUID
    var name: String
    var isOpen: Bool
    var tabs: [BrowserTab]

    init(id: UUID = UUID(), name: String, isOpen: Bool = true, tabs: [BrowserTab] = []) {
        self.id = id
        self.name = name
        self.isOpen = isOpen
        self.tabs = tabs
    }
}

/// A Space is a separate profile: its own tabs, pins, accent and website data store.
@Observable
final class Space: Identifiable {
    let id: UUID
    var name: String
    var hue: Double
    var color: String?
    var essentials: [BrowserTab]
    /// Shown above the loose pinned rows; their tabs count as pinned.
    var folders: [TabFolder]
    var pinnedTabs: [BrowserTab]
    var tabs: [BrowserTab]
    var selectedTabID: UUID?

    init(id: UUID = UUID(), name: String, hue: Double, color: String? = nil,
         essentials: [BrowserTab] = [], folders: [TabFolder] = [], pinnedTabs: [BrowserTab] = [], tabs: [BrowserTab] = [], selectedTabID: UUID? = nil) {
        self.id = id
        self.name = name
        self.hue = hue
        self.color = color
        self.essentials = essentials
        self.folders = folders
        self.pinnedTabs = pinnedTabs
        self.tabs = tabs
        self.selectedTabID = selectedTabID
        self.avatar = SpaceAvatars.load(id)
    }

    /// Optional photo shown in the Space badge; stored by SpaceAvatars, not in the session.
    var avatar: NSImage?

    func setAvatar(from url: URL?) {
        if let url { avatar = SpaceAvatars.save(from: url, for: id) } else { SpaceAvatars.remove(id); avatar = nil }
    }

    var themeKey: String {
        "\(id.uuidString)-\(color ?? "")-\(hue)"
    }

    /// One persistent data store per Space keeps cookies and logins isolated between Spaces.
    @ObservationIgnored lazy var configuration: WKWebViewConfiguration = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        // macOS defaults to true: any script could open tabs. Like Safari, popups now need a user click.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.upgradeKnownHostsToHTTPS = true
        // Popups inherit this: WebKit hands createWebViewWith a copy of the opener's configuration.
        configuration.applicationNameForUserAgent = Self.safariUserAgentSuffix
        if let ruleList = TrackerBlocker.shared.ruleList, TrackerBlocker.isEnabled {
            configuration.userContentController.add(ruleList)
        }
        configuration.webExtensionController = ExtensionManager.shared.controller
        return configuration
    }()

    /// Without Safari's suffix, Google and Microsoft sign-in treat the page as an embedded web view
    /// and refuse it. Tracks the installed Safari so the full user agent matches it exactly.
    static let safariUserAgentSuffix: String = {
        let info = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")
        let parts = ((info?["CFBundleShortVersionString"] as? String) ?? "").split(separator: ".").map(String.init)
        // Safari reports major.minor ("27.0.1" -> "27.0").
        let version = parts.first.flatMap(Int.init) == nil ? "26.0" : "\(parts[0]).\(parts.count > 1 ? parts[1] : "0")"
        return "Version/\(version) Safari/605.1.15"
    }()

    /// Sidebar order: Essentials, folder contents, loose pins, regular tabs.
    var allTabs: [BrowserTab] { essentials + folders.flatMap(\.tabs) + pinnedTabs + tabs }

    /// Tabs inside a folder report `.pinned`.
    func section(of tab: BrowserTab) -> TabSection? {
        if folder(of: tab) != nil { return .pinned }
        return TabSection.allCases.first { self[keyPath: $0.list].contains { $0.id == tab.id } }
    }

    func folder(of tab: BrowserTab) -> TabFolder? {
        folders.first { $0.tabs.contains { $0.id == tab.id } }
    }

    var selectedTab: BrowserTab? {
        allTabs.first { $0.id == selectedTabID }
    }
}
