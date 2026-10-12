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
    var essentials: [BrowserTab]
    /// Shown above the loose pinned rows; their tabs count as pinned.
    var folders: [TabFolder]
    var pinnedTabs: [BrowserTab]
    var tabs: [BrowserTab]
    var selectedTabID: UUID?

    init(id: UUID = UUID(), name: String, hue: Double,
         essentials: [BrowserTab] = [], folders: [TabFolder] = [], pinnedTabs: [BrowserTab] = [], tabs: [BrowserTab] = [], selectedTabID: UUID? = nil) {
        self.id = id
        self.name = name
        self.hue = hue
        self.essentials = essentials
        self.folders = folders
        self.pinnedTabs = pinnedTabs
        self.tabs = tabs
        self.selectedTabID = selectedTabID
    }

    /// One persistent data store per Space keeps cookies and logins isolated between Spaces.
    @ObservationIgnored lazy var configuration: WKWebViewConfiguration = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
        configuration.preferences.isElementFullscreenEnabled = true
        return configuration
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
