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

/// A collapsible group of pinned tabs, optionally holding subfolders, with an optional SF Symbol badge.
@Observable
final class TabFolder: Identifiable {
    let id: UUID
    var name: String
    var isOpen: Bool
    /// SF Symbol drawn inside the folder glyph (Zen-style); nil = plain folder.
    var icon: String?
    var tabs: [BrowserTab]
    var folders: [TabFolder]

    init(id: UUID = UUID(), name: String, isOpen: Bool = true, icon: String? = nil,
         tabs: [BrowserTab] = [], folders: [TabFolder] = []) {
        self.id = id
        self.name = name
        self.isOpen = isOpen
        self.icon = icon
        self.tabs = tabs
        self.folders = folders
    }

    /// Subfolders first, then this folder's own tabs, all the way down.
    var allTabs: [BrowserTab] { folders.flatMap(\.allTabs) + tabs }
    /// This folder and every folder inside it.
    var allFolders: [TabFolder] { [self] + folders.flatMap(\.allFolders) }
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
    /// Lives in a private window: website data is thrown away with it. Set before `configuration` is used.
    @ObservationIgnored var isPrivate = false

    func setAvatar(from url: URL?) {
        if let url { avatar = SpaceAvatars.save(from: url, for: id) } else { SpaceAvatars.remove(id); avatar = nil }
    }

    var themeKey: String {
        "\(id.uuidString)-\(color ?? "")-\(hue)"
    }

    /// One persistent data store per Space keeps cookies and logins isolated between Spaces.
    @ObservationIgnored lazy var configuration: WKWebViewConfiguration = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : WKWebsiteDataStore(forIdentifier: id)
        configuration.preferences.isElementFullscreenEnabled = true
        // Private WebKit preference (user-approved exception, 2026-10-13): Safari's native picture in
        // picture. Guarded so a WebKit that drops it falls back to PopOutPlayer's panel, not a crash.
        if configuration.preferences.responds(to: NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")) {
            configuration.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        // Pop-up blocking (on by default: like Safari, popups need a user click), autoplay, font size.
        BrowserSettings.configure(configuration)
        configuration.upgradeKnownHostsToHTTPS = true
        // Popups inherit this: WebKit hands createWebViewWith a copy of the opener's configuration.
        configuration.applicationNameForUserAgent = Self.safariUserAgentSuffix
        TrackerBlocker.shared.install(on: configuration.userContentController)
        // Extensions stay out of private windows, like Safari's default.
        if !isPrivate { configuration.webExtensionController = ExtensionManager.shared.controller }
        WebNotifications.shared.install(on: configuration.userContentController)
        Passwords.shared.install(on: configuration.userContentController)
        Passkeys.shared.install(on: configuration.userContentController)
        ElementZapper.shared.install(on: configuration.userContentController)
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
    var allTabs: [BrowserTab] { essentials + folders.flatMap(\.allTabs) + pinnedTabs + tabs }

    /// Every folder at any depth.
    var allFolders: [TabFolder] { folders.flatMap(\.allFolders) }

    /// The folder holding `folder`, or nil when it sits at the top of the pinned section.
    func parent(of folder: TabFolder) -> TabFolder? {
        allFolders.first { $0.folders.contains { $0.id == folder.id } }
    }

    /// Tabs inside a folder report `.pinned`.
    func section(of tab: BrowserTab) -> TabSection? {
        if folder(of: tab) != nil { return .pinned }
        return TabSection.allCases.first { self[keyPath: $0.list].contains { $0.id == tab.id } }
    }

    func folder(of tab: BrowserTab) -> TabFolder? {
        allFolders.first { $0.tabs.contains { $0.id == tab.id } }
    }

    var selectedTab: BrowserTab? {
        allTabs.first { $0.id == selectedTabID }
    }
}
