import Observation
import WebKit

/// A Space is a separate profile: its own tabs, pins, accent and website data store.
@Observable
final class Space: Identifiable {
    let id: UUID
    var name: String
    var hue: Double
    var pinnedTabs: [BrowserTab]
    var tabs: [BrowserTab]
    var selectedTabID: UUID?

    init(id: UUID = UUID(), name: String, hue: Double,
         pinnedTabs: [BrowserTab] = [], tabs: [BrowserTab] = [], selectedTabID: UUID? = nil) {
        self.id = id
        self.name = name
        self.hue = hue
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

    var allTabs: [BrowserTab] { pinnedTabs + tabs }

    var selectedTab: BrowserTab? {
        allTabs.first { $0.id == selectedTabID }
    }
}
