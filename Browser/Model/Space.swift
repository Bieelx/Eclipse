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

/// A Space is a separate profile: its own tabs, pins, accent and website data store.
@Observable
final class Space: Identifiable {
    let id: UUID
    var name: String
    var hue: Double
    var essentials: [BrowserTab]
    var pinnedTabs: [BrowserTab]
    var tabs: [BrowserTab]
    var selectedTabID: UUID?

    init(id: UUID = UUID(), name: String, hue: Double,
         essentials: [BrowserTab] = [], pinnedTabs: [BrowserTab] = [], tabs: [BrowserTab] = [], selectedTabID: UUID? = nil) {
        self.id = id
        self.name = name
        self.hue = hue
        self.essentials = essentials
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

    var allTabs: [BrowserTab] { essentials + pinnedTabs + tabs }

    func section(of tab: BrowserTab) -> TabSection? {
        TabSection.allCases.first { self[keyPath: $0.list].contains { $0.id == tab.id } }
    }

    var selectedTab: BrowserTab? {
        allTabs.first { $0.id == selectedTabID }
    }
}
