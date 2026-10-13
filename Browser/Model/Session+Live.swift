// Bridges the pure session structs to the live, observable model.

extension TabState {
    init(_ tab: BrowserTab) { self.init(id: tab.id, url: tab.url, title: tab.title) }
}

extension FolderState {
    init(_ folder: TabFolder) {
        self.init(id: folder.id, name: folder.name, isOpen: folder.isOpen, tabs: folder.tabs.map(TabState.init))
    }
}

extension SpaceState {
    init(_ space: Space) {
        self.init(id: space.id, name: space.name, hue: space.hue, color: space.color,
                  essentials: space.essentials.map(TabState.init), folders: space.folders.map(FolderState.init),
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

extension TabFolder {
    convenience init(state: FolderState) {
        self.init(id: state.id, name: state.name, isOpen: state.isOpen, tabs: state.tabs.map(BrowserTab.init(state:)))
    }
}

extension Space {
    convenience init(state: SpaceState) {
        self.init(id: state.id, name: state.name, hue: state.hue, color: state.color,
                  essentials: state.essentials.map(BrowserTab.init(state:)),
                  folders: state.folders.map(TabFolder.init(state:)),
                  pinnedTabs: state.pinned.map(BrowserTab.init(state:)),
                  tabs: state.tabs.map(BrowserTab.init(state:)), selectedTabID: state.selectedTabID)
    }
}
