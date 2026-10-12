// Bridges the pure session structs to the live, observable model.

extension TabState {
    init(_ tab: BrowserTab) { self.init(id: tab.id, url: tab.url, title: tab.title) }
}

extension SpaceState {
    init(_ space: Space) {
        self.init(id: space.id, name: space.name, hue: space.hue,
                  essentials: space.essentials.map(TabState.init),
                  pinned: space.pinnedTabs.map(TabState.init), tabs: space.tabs.map(TabState.init),
                  selectedTabID: space.selectedTabID)
    }
}

extension SessionSnapshot {
    init(_ store: BrowserStore) {
        self.init(spaces: store.spaces.map(SpaceState.init), activeSpaceID: store.activeSpaceID,
                  sidebarVisible: store.isSidebarVisible)
    }
}

extension BrowserTab {
    convenience init(state: TabState) { self.init(id: state.id, url: state.url, title: state.title) }
}

extension Space {
    convenience init(state: SpaceState) {
        self.init(id: state.id, name: state.name, hue: state.hue,
                  essentials: state.essentials.map(BrowserTab.init(state:)),
                  pinnedTabs: state.pinned.map(BrowserTab.init(state:)),
                  tabs: state.tabs.map(BrowserTab.init(state:)), selectedTabID: state.selectedTabID)
    }
}
