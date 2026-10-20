import SwiftUI

struct Sidebar: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True when shown over the page in focus mode, inside its own rounded panel.
    var floating = false

    var body: some View {
        let margin = floating ? Theme.floatingMargin : Theme.windowInset
        VStack(alignment: .leading, spacing: 8) {
            TopBar(floating: floating, margin: margin)
            if let section = store.library {
                LibrarySidebar(section: section)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    CommandField(floating: false)
                    SpacePager()
                    MiniPlayer()
                }
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
            BottomBar()
        }
        .animation(reduceMotion ? Theme.fade : Theme.motion, value: store.library == nil)
        .padding(.leading, margin)
        .padding(.trailing, floating ? margin : 2)
        .padding(.top, floating ? Theme.floatingMargin : 0)
        .padding(.bottom, margin + 2)
        .clipped()
        // Any empty part of the sidebar moves the window, like a title bar: SwiftUI gaps via the
        // drag gesture, the tab list's blank space via WindowDragMonitor.
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { point in
                    // Title row behaves like a title bar; elsewhere a double-click makes a folder.
                    point.y < max(Theme.controlSize, store.windowControls.midY * 2) ? SidebarActions.titleBarDoubleClick()
                        : store.newFolder()
                }
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
                .contextMenu { SidebarMenu() }
        }
        .background(WindowDragMonitor(store: store))
    }
}

/// Actions offered when right-clicking empty sidebar space.
struct SidebarMenu: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        Button("New Tab") { store.newTab() }
        Button("New Folder") { store.newFolder() }
        Button("New Space") { store.addSpace() }
        Divider()
        Button("Import from Zen…") { store.importFromZen() }
        Button("Settings…") { store.library = .settings }
        Divider()
        Button("Hide Sidebar") { withAnimation(Theme.motion) { store.isSidebarVisible = false } }
    }
}

enum SidebarActions {
    /// Honors System Settings › Desktop & Dock › "Double-click a window's title bar to".
    static func titleBarDoubleClick() {
        guard let window = NSApp.keyWindow else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": window.miniaturize(nil)
        case "None": break
        default: window.zoom(nil)
        }
    }

    /// The same menu as SidebarMenu, for the AppKit tab list's blank area.
    static func menu(for store: BrowserStore) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ handler: @escaping () -> Void) {
            let action = MenuAction(handler)
            let item = NSMenuItem(title: NSLocalizedString(title, comment: "Sidebar menu"), action: #selector(MenuAction.run), keyEquivalent: "")
            item.target = action
            item.representedObject = action // NSMenuItem.target is weak
            menu.addItem(item)
        }
        add("New Tab") { store.newTab() }
        add("New Folder") { store.newFolder() }
        add("New Space") { store.addSpace() }
        menu.addItem(.separator())
        add("Import from Zen…") { store.importFromZen() }
        add("Settings…") { store.library = .settings }
        menu.addItem(.separator())
        add("Hide Sidebar") { withAnimation(Theme.motion) { store.isSidebarVisible = false } }
        return menu
    }
}

/// Target object for menu items built from closures; the item keeps it alive.
final class MenuAction: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}

/// The tab list is an AppKit table that swallows mouse-downs on its empty area. A press there (not on
/// a row) starts a native window drag instead, so the whole sidebar handles like a title bar.
struct WindowDragMonitor: NSViewRepresentable {
    let store: BrowserStore

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { context.coordinator.store = store }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.stop() }

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    final class Coordinator {
        weak var view: NSView?
        weak var store: BrowserStore?
        private var monitor: Any?

        init(store: BrowserStore) {
            self.store = store
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            // Middle-click on a tab closes it, like other browsers.
            if event.type == .otherMouseDown {
                guard event.buttonNumber == 2, let store, let tab = store.hoveredTab, let view,
                      event.window === view.window,
                      view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
                store.hoveredTab = nil // the row may vanish without an exit hover
                store.close(tab)
                return nil
            }
            guard let view, let window = view.window, event.window === window,
                  view.bounds.contains(view.convert(event.locationInWindow, from: nil)),
                  let hit = window.contentView?.superview?.hitTest(event.locationInWindow) else { return event }
            // Only blank table space: a row (or anything inside one) keeps its click and drag.
            guard let table = (hit as? NSTableView) ?? (hit as? NSClipView)?.documentView as? NSTableView
                    ?? (hit as? NSScrollView)?.documentView as? NSTableView else { return event }
            guard table.row(at: table.convert(event.locationInWindow, from: nil)) == -1 else { return event }
            if event.type == .rightMouseDown, let store {
                NSMenu.popUpContextMenu(SidebarActions.menu(for: store), with: event, for: table)
            } else if event.clickCount == 2 {
                store?.newTab() // blank space under the tabs: double-click opens a tab
            } else {
                window.performDrag(with: event)
            }
            return nil
        }
    }
}

/// The active Space's tabs. A two-finger horizontal swipe drags them with the fingers, with the
/// neighbouring Spaces sliding in alongside, and settles on release by distance and speed.
struct SpacePager: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Live finger travel while swiping; 0 at rest.
    @State private var drag: CGFloat = 0
    /// Only a live swipe blocks row clicks; settling never locks navigation.
    @State private var moving = false
    @State private var width: CGFloat = 260
    private let gap: CGFloat = 24

    // Every Space's tab list stays alive, laid out side by side by index. A swipe only changes an
    // offset, so nothing is built or torn down mid-gesture. Inactive pages stay outside the
    // clipped viewport and never receive clicks or accessibility focus.
    var body: some View {
        let active = activeIndex
        ZStack(alignment: .top) {
            ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, space in
                let isActive = index == active
                SpaceTabs(space: space)
                    .offset(x: reduceMotion ? 0 : CGFloat(index - active) * (width + gap) + drag)
                    .opacity(reduceMotion ? (isActive ? 1 : 0) : 1)
                    .accessibilityHidden(!isActive)
                    .allowsHitTesting(isActive && !moving)
                    .zIndex(isActive ? 1 : 0)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(SpaceSwipe(begin: begin, change: change, end: end))
    }

    private var activeIndex: Int { store.spaces.firstIndex { $0.id == store.activeSpaceID } ?? 0 }

    private func neighbor(_ step: Int) -> Space? {
        store.spaces.indices.contains(activeIndex + step) ? store.spaces[activeIndex + step] : nil
    }

    private func begin() -> Bool {
        guard store.spaces.count > 1 else { return false }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { moving = true }
        return true
    }

    /// `dx` is the total finger travel; past the first or last Space it rubber-bands.
    private func change(_ dx: CGFloat) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if neighbor(dx < 0 ? 1 : -1) != nil {
                drag = max(-width, min(width, dx))
            } else {
                drag = dx / (1 + abs(dx) / (width * 0.5)) * 0.4
            }
        }
    }

    private func end(_ velocity: CGFloat) {
        let step = drag < 0 ? 1 : -1 // fingers moved left: next Space
        let projected = drag + velocity * 0.15
        let target = abs(projected) > width * 0.3 && projected.sign == drag.sign ? neighbor(step) : nil
        withAnimation(Theme.motion) {
            moving = false
            drag = 0
            // Switching index and zeroing the drag together keeps every page's on-screen position
            // continuous, so the spring starts exactly where the fingers left off.
            if let target { store.activeSpaceID = target.id }
        }
    }
}

/// Watches trackpad scroll events that start over the pager. Once a gesture proves horizontal its
/// movement events are withheld from the tab list and reported as finger travel; vertical gestures
/// pass through untouched, and the trailing momentum of a swipe is swallowed.
struct SpaceSwipe: NSViewRepresentable {
    let begin: () -> Bool
    let change: (CGFloat) -> Void
    let end: (CGFloat) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.callbacks = (begin, change, end)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.stop() }

    func makeCoordinator() -> Coordinator { Coordinator(callbacks: (begin, change, end)) }

    final class Coordinator {
        enum Axis { case idle, undecided, horizontal, vertical }

        weak var view: NSView?
        var callbacks: (begin: () -> Bool, change: (CGFloat) -> Void, end: (CGFloat) -> Void)
        private var monitor: Any?
        private var axis = Axis.idle
        private var travel = CGSize.zero
        private var velocity: CGFloat = 0
        private var lastTimestamp: TimeInterval = 0
        private var swallowMomentum = false

        init(callbacks: (begin: () -> Bool, change: (CGFloat) -> Void, end: (CGFloat) -> Void)) {
            self.callbacks = callbacks
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            // Trackpads only: mouse wheels have no precise deltas or gesture phases.
            guard event.hasPreciseScrollingDeltas else { return event }
            if !event.momentumPhase.isEmpty { return swallowMomentum ? nil : event }

            // Finger direction regardless of the user's natural-scrolling setting.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let dx = event.scrollingDeltaX * sign, dy = event.scrollingDeltaY * sign

            switch event.phase {
            case .mayBegin:
                swallowMomentum = false
                return event
            case .began:
                swallowMomentum = false
                guard let view, event.window == nil || event.window === view.window,
                      view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else {
                    axis = .idle
                    return event
                }
                axis = .undecided
                travel = CGSize(width: dx, height: dy)
                velocity = 0
                lastTimestamp = event.timestamp
                return event
            case .changed:
                switch axis {
                case .idle, .vertical:
                    return event
                case .undecided:
                    travel.width += dx
                    travel.height += dy
                    guard hypot(travel.width, travel.height) >= 8 else { return event }
                    // Decide once: clearly sideways becomes a Space swipe, anything else stays a scroll.
                    if abs(travel.width) > abs(travel.height) * 1.5, callbacks.begin() {
                        axis = .horizontal
                        callbacks.change(travel.width)
                        return nil
                    }
                    axis = .vertical
                    return event
                case .horizontal:
                    travel.width += dx
                    let dt = max(event.timestamp - lastTimestamp, 1.0 / 240)
                    lastTimestamp = event.timestamp
                    velocity = velocity * 0.6 + (dx / dt) * 0.4
                    callbacks.change(travel.width)
                    return nil
                }
            case .ended, .cancelled:
                defer { axis = .idle }
                guard axis == .horizontal else { return event }
                swallowMomentum = true
                // A pause before lifting the fingers means "no fling".
                let stale = event.timestamp - lastTimestamp > 0.08
                callbacks.end(event.phase == .cancelled || stale ? 0 : velocity)
                // Let the tab list see the end of the gesture it saw begin, so it never stays
                // stuck mid-scroll; only the sideways .changed events were withheld from it.
                return event
            default:
                return event
            }
        }
    }
}

/// Stable navigation geometry: history shares one glass capsule; reload remains independent.
struct TopBar: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    @State private var width: CGFloat = 0
    let floating: Bool
    let margin: CGFloat

    var body: some View {
        let lights = store.windowControls
        // Docked, the row shares the title area with the traffic lights and starts after them.
        let leading = floating || lights == .zero ? 0 : max(0, lights.maxX + 12 - margin)
        // Both history buttons always occupy the same slot, including when disabled.
        let layout = [(Theme.controlSize, true), (Theme.controlSize, false), (28, false)].first { size, toggle in
            let count = CGFloat((toggle ? 1 : 0) + 3)
            return width == 0 || leading + count * size + (count - 1) * 6 <= width
        } ?? (28, false)
        // Stable glass identities preserve the control surfaces when the sidebar resizes.
        GlassEffectContainer(spacing: 6) {
            row(size: layout.0, toggle: layout.1, leading: leading)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .frame(height: Theme.controlSize)
        // Centred on the traffic lights without extra space below, so the address pill sits close.
        .padding(.top, floating ? 0 : lights == .zero ? Theme.windowInset : max(0, lights.midY - Theme.controlSize / 2))
        // Width changes (resizing, the library opening) reach `layout` outside any transaction, so
        // the layout itself is animated too: buttons step aside or resize instead of snapping.
        .animation(reduceMotion ? nil : Theme.motion,
                   value: [leading, layout.0, layout.1 ? 1 : 0,
                           store.selectedTab?.canGoBack == true ? 1 : 0, store.selectedTab?.canGoForward == true ? 1 : 0])
    }

    private func row(size: CGFloat, toggle: Bool, leading: CGFloat) -> some View {
        let tab = store.selectedTab
        let loading = tab?.isLoading == true
        return HStack(spacing: 0) {
            if toggle {
                GlassCircleButton(symbol: "sidebar.left", label: store.isSidebarVisible ? "Hide Sidebar" : "Keep Sidebar Open",
                                  size: size) {
                    withAnimation(Theme.motion) { store.isSidebarVisible.toggle() }
                }
                .glassEffectID("sidebar", in: glass)
                .transition(.opacity)
            }
            Spacer(minLength: toggle ? 6 : 0)
            HStack(spacing: 6) {
                let back = tab?.canGoBack == true
                let forward = tab?.canGoForward == true
                // History appears only when there is somewhere to go; each arrow joins the capsule
                // as its direction becomes available.
                if back || forward {
                    HStack(spacing: 0) {
                        if back {
                            Button { tab?.webView?.goBack() } label: {
                                HoverSymbol(symbol: "chevron.left", size: size)
                            }
                            .help("Back")
                            .accessibilityLabel("Back")
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                        }
                        if forward {
                            Button { tab?.webView?.goForward() } label: {
                                HoverSymbol(symbol: "chevron.right", size: size)
                            }
                            .help("Forward")
                            .accessibilityLabel("Forward")
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                        }
                    }
                    .font(.system(size: size * 0.39, weight: .medium))
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .glassEffectID("history", in: glass)
                    .glassEffectTransition(reduceMotion ? .identity : .materialize)
                }
                // One button whose symbol changes, so loading never swaps views under the glass.
                GlassCircleButton(symbol: loading ? "xmark" : "arrow.clockwise", label: loading ? "Stop" : "Reload", size: size) {
                    if loading { tab?.webView?.stopLoading() } else { tab?.webView?.reload() }
                }
                .disabled(!loading && tab?.isLoaded != true)
                .glassEffectID("reload", in: glass)
            }
        }
        .padding(.leading, leading)
    }
}

/// Essential tiles, then one scrolling list: pinned rows, a divider, New Tab and the regular tabs.
struct SpaceTabs: View {
    @Environment(BrowserStore.self) private var store
    let space: Space
    @State private var draggingTab = false
    @State private var folderName = ""
    @State private var dividerHovered = false
    @State private var clearAnimations = 0
    /// Tabs being swept, with their position, so they leave top to bottom.
    @State private var sweepOrder: [UUID: Int] = [:]
    @FocusState private var clearFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !space.essentials.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: essentialColumns),
                          spacing: 6) {
                    ForEach(space.essentials) { tab in EssentialTile(tab: tab, space: space) }
                }
                .tabDrop(store) { store.place($0, in: .essentials, at: .max) } // gaps between tiles append
            } else if draggingTab {
                DropZone(title: "Drop to Add to Essentials", systemImage: "star") {
                    store.place($0, in: .essentials, at: 0)
                }
            }

            List {
                Section {
                    // One row type for folders and tabs at every depth, indented by nesting.
                    let items = pinnedItems(space.folders, depth: 0)
                    let edges = FolderGroupEdge.edges(of: items)
                    ForEach(items) { item in
                        Group {
                            switch item {
                            case .folder(let folder, _): FolderRow(folder: folder, space: space)
                            case .tab(let tab, _): draggableRow(tab)
                            }
                        }
                        .sidebarRow(indent: Self.indent * CGFloat(item.depth), group: edges[item.id])
                    }
                    ForEach(space.pinnedTabs) { tab in row(tab) }
                        .onMove { store.moveTabs(in: .pinned, from: $0, to: $1) }
                        .dropDestination(for: String.self) { drop($0, in: .pinned, at: $1) }
                    if space.pinnedTabs.isEmpty && draggingTab {
                        DropZone(title: "Drop to Pin", systemImage: "pin") { store.place($0, in: .pinned, at: 0) }
                            .sidebarRow()
                    }
                }
                Section {
                    if !space.pinnedTabs.isEmpty || !space.folders.isEmpty || !space.tabs.isEmpty {
                        tabDivider.sidebarRow()
                    }
                    NewTabRow().sidebarRow()
                    ForEach(space.tabs) { tab in
                        let order = sweepOrder[tab.id]
                        row(tab)
                            .offset(x: !reduceMotion && order != nil ? 56 : 0)
                            .opacity(order != nil ? 0 : 1)
                            .blur(radius: !reduceMotion && order != nil ? 1.5 : 0)
                            .animation(order.map { reduceMotion ? .easeOut(duration: Self.sweepDuration)
                                : .easeInOut(duration: Self.sweepDuration).delay(Self.sweepDelay($0)) }, value: order != nil)
                    }
                        .onMove { store.moveTabs(in: .tabs, from: $0, to: $1) }
                        .dropDestination(for: String.self) { drop($0, in: .tabs, at: $1) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // The table's own side insets would push rows in from the tiles' edge; rows supply theirs.
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .padding(.horizontal, -Theme.listInsetCompensation)
            .animation(Theme.motion, value: space.allTabs.map(\.id))
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .alert("Rename Folder", isPresented: Binding(get: { store.folderToRename != nil },
                                                     set: { if !$0 { store.folderToRename = nil } })) {
            TextField("Name", text: $folderName)
            Button("Rename") { if !folderName.isEmpty { store.folderToRename?.name = folderName } }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: store.folderToRename?.id) { folderName = store.folderToRename?.name ?? "" }
    }

    /// One wide tile alone, two side by side, then three or four per row as the set grows.
    private var essentialColumns: Int {
        switch space.essentials.count {
        case ...2: max(1, space.essentials.count)
        case 3, 5, 6, 9: 3
        default: 4
        }
    }

    private var tabDivider: some View {
        let revealed = dividerHovered || clearFocused || voiceOver
        return ZStack {
            // Crossfade the full divider into the shorter line without changing the hit area.
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
                .opacity(revealed ? 0 : 1)
            HStack(spacing: 8) {
                Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
                if !space.tabs.isEmpty {
                    Button(action: sweepTabs) {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 16, height: 16)
                                .rotationEffect(.degrees(reduceMotion || revealed ? 0 : -12))
                                .symbolEffect(.bounce, value: clearAnimations)
                                .accessibilityHidden(true)
                            Text("Clear All")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .focused($clearFocused)
                    .help("Close all unpinned tabs in this Space")
                    .accessibilityLabel("Clear All")
                    .disabled(!sweepOrder.isEmpty)
                    .allowsHitTesting(revealed)
                    .offset(x: reduceMotion || revealed ? 0 : 8)
                    .scaleEffect(reduceMotion || revealed ? 1 : 0.94, anchor: .trailing)
                }
            }
            .opacity(revealed ? 1 : 0)
        }
        .frame(height: 28)
        .padding(.horizontal, 4)
        .contentShape(.rect)
        .onHover { dividerHovered = $0 }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.32), value: revealed)
        .animation(Theme.fade, value: space.tabs.isEmpty)
    }

    private static let sweepDuration = 0.32
    /// Top to bottom, capped so clearing a long list stays responsive.
    private static func sweepDelay(_ index: Int) -> Double { Double(min(index, 8)) * 0.035 }

    private func sweepTabs() {
        guard sweepOrder.isEmpty, !space.tabs.isEmpty else { return }
        sweepOrder = Dictionary(uniqueKeysWithValues: space.tabs.enumerated().map { ($1.id, $0) })
        let ids = Set(sweepOrder.keys)
        if !reduceMotion { clearAnimations += 1 }
        let total = Self.sweepDuration + (reduceMotion ? 0 : Self.sweepDelay(ids.count - 1))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(total + 0.02))
            store.closeUnpinnedTabs(in: space, matching: ids)
            sweepOrder = [:]
        }
    }

    private func draggableRow(_ tab: BrowserTab) -> some View {
        TabRow(tab: tab, space: space)
            .itemProvider {
                trackDrag()
                return NSItemProvider(object: tab.id.uuidString as NSString)
            }
    }

    private func row(_ tab: BrowserTab, indent: CGFloat = 0) -> some View {
        TabRow(tab: tab, space: space)
            .sidebarRow(indent: indent)
            .itemProvider {
                trackDrag()
                return NSItemProvider(object: tab.id.uuidString as NSString)
            }
    }

    /// Tabs dropped in from another section move here; reordering within a section stays with onMove.
    static let indent: CGFloat = 14

    /// Folders flattened into rows with their depth. Closed folders still show their selected tab, like Arc.
    private func pinnedItems(_ folders: [TabFolder], depth: Int) -> [PinnedItem] {
        folders.flatMap { folder -> [PinnedItem] in
            let inside: [PinnedItem] = folder.isOpen
                ? pinnedItems(folder.folders, depth: depth + 1) + folder.tabs.map { .tab($0, depth + 1) }
                : folder.allTabs.filter { $0.id == space.selectedTabID }.map { .tab($0, depth + 1) }
            return [.folder(folder, depth)] + inside
        }
    }

    private func drop(_ ids: [String], in section: TabSection, at index: Int) {
        // A folder dropped among the pinned rows leaves its parent for the top level.
        if section == .pinned, let folder = ids.first.flatMap(store.folder(id:)) {
            store.move(folder, into: nil)
            return
        }
        guard let tab = ids.first.flatMap(store.tab(id:)),
              space.section(of: tab) != section || space.folder(of: tab) != nil else { return }
        store.place(tab, in: section, at: index)
    }

    /// SwiftUI reports no drag end, but a drag lasts exactly as long as the mouse button is held.
    private func trackDrag() {
        withAnimation(Theme.motion) { draggingTab = true }
        Task {
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            withAnimation(Theme.motion) { draggingTab = false }
        }
    }
}

/// Target for an empty section, shown only while a tab row is being dragged.
struct DropZone: View {
    @Environment(BrowserStore.self) private var store
    let title: String
    let systemImage: String
    let action: (BrowserTab) -> Void
    @State private var targeted = false

    var body: some View {
        Label(LocalizedStringKey(title), systemImage: systemImage)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(targeted ? Color.accentColor : .secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.accentColor.opacity(targeted ? 0.1 : 0))
                    .strokeBorder(targeted ? Color.accentColor : .secondary.opacity(0.4),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .animation(Theme.motion, value: targeted)
            .tabDrop(store, isTargeted: { targeted = $0 }, action: action)
            .transition(.opacity)
    }
}

/// Where a row sits in an open top-level folder's card: the folder row is its top, its last row the bottom.
enum FolderGroupEdge {
    case top, middle, bottom, single

    static func edges(of items: [PinnedItem]) -> [UUID: FolderGroupEdge] {
        var edges: [UUID: FolderGroupEdge] = [:]
        var index = 0
        while index < items.count {
            guard case .folder(let folder, 0) = items[index], folder.isOpen else { index += 1; continue }
            var end = index
            while end + 1 < items.count, items[end + 1].depth > 0 { end += 1 }
            for row in index...end {
                edges[items[row].id] = index == end ? .single : row == index ? .top : row == end ? .bottom : .middle
            }
            index = end + 1
        }
        return edges
    }
}

struct FolderGroupBackground: View {
    let edge: FolderGroupEdge?
    @Environment(\.colorScheme) private var scheme
    // Row backgrounds live outside the sidebar's environment, so read the setting directly.
    @AppStorage(AppearanceKey.roundness) private var roundness = 1.0

    var body: some View {
        if let edge {
            let radius = Theme.rowRadius * roundness
            let top = edge == .top || edge == .single ? radius : 0
            let bottom = edge == .bottom || edge == .single ? radius : 0
            UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom,
                                   topTrailingRadius: top, style: .continuous)
                .fill(.white.opacity(scheme == .dark ? 0.045 : 0.2))
        } else {
            Color.clear
        }
    }
}

enum PinnedItem: Identifiable {
    case folder(TabFolder, Int)
    case tab(BrowserTab, Int)

    var id: UUID {
        switch self {
        case .folder(let folder, _): folder.id
        case .tab(let tab, _): tab.id
        }
    }

    var depth: Int {
        switch self {
        case .folder(_, let depth), .tab(_, let depth): depth
        }
    }
}

extension View {
    /// Accepts a tab dragged within the sidebar; the payload is the tab's UUID string.
    func tabDrop(_ store: BrowserStore, isTargeted: @escaping (Bool) -> Void = { _ in },
                 action: @escaping (BrowserTab) -> Void) -> some View {
        dropDestination(for: String.self) { ids, _ in
            guard let tab = ids.first.flatMap(store.tab(id:)) else { return false }
            action(tab)
            return true
        } isTargeted: { isTargeted($0) }
    }

    /// Plain list row: no insets, separator or background, so rows look like the rest of the sidebar.
    /// Rows of an open folder share one soft rounded card (`group`), like a grouped list section.
    func sidebarRow(indent: CGFloat = 0, group: FolderGroupEdge? = nil) -> some View {
        // Drawn behind the row content, reaching back over the indent and the 1 pt insets so the
        // segments join (listRowBackground ignores the shape's corners on macOS).
        background { FolderGroupBackground(edge: group).padding(.leading, -indent).padding(.vertical, -1) }
            .listRowInsets(EdgeInsets(top: 1, leading: indent, bottom: 1, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

struct TabRow: View {
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab
    let space: Space
    @State private var hovering = false

    var body: some View {
        let selected = space.selectedTabID == tab.id
        let pinned = space.section(of: tab) != .tabs
        HStack(spacing: 10) {
            TabIcon(tab: tab, space: space, size: 16)
                .opacity(pinned && !tab.isLoaded && !selected ? 0.55 : 1)
            Text(tab.displayTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(selected ? .primary : .secondary)
            Spacer(minLength: 0)
            if tab.isAudible || tab.isMuted {
                // Speaker badge: click mutes or unmutes this tab.
                Button { store.toggleMute(tab) } label: {
                    Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(LocalizedStringKey(tab.isMuted ? "Unmute Tab" : "Mute Tab"))
            }
            if hovering, pinned, tab.hasLeftPinnedPage {
                Button { store.resetToPinned(tab) } label: {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Back to Pinned Page")
                .transition(.opacity)
            }
            Button { store.close(tab) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(LocalizedStringKey(pinned ? "Unload Tab" : "Close Tab"))
                .accessibilityLabel(LocalizedStringKey(pinned ? "Unload Tab" : "Close Tab"))
                .opacity(hovering || selected ? 1 : 0)
                .allowsHitTesting(hovering || selected)
                .accessibilityHidden(!hovering && !selected)
        }
        .font(.system(size: 13, weight: selected ? .medium : .regular))
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: Theme.rowHeight)
        .background { RowPlate(selected: selected, hovering: hovering) }
        .contentShape(Rectangle())
        .onTapGesture { store.select(tab) }
        .onHover { hovering = $0; store.trackHover(tab, $0) }
        .contextMenu { TabMenu(tab: tab) }
    }
}

/// "New Tab" styled as a row, so it lines up with the tabs below it.
struct NewTabRow: View {
    @Environment(BrowserStore.self) private var store
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 13, weight: .medium)).frame(width: 16)
            Text("New Tab")
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: Theme.rowHeight)
        .background { RowPlate(selected: false, hovering: hovering) }
        .contentShape(Rectangle())
        .onTapGesture { store.newTab() }
        .onHover { hovering = $0 }
    }
}

/// Collapsible folder of pinned tabs (and subfolders). Click toggles; clicking the icon picks a symbol
/// for it, Zen-style. Tabs or folders dropped on it move inside.
struct FolderRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.roundness) private var roundness
    @Environment(BrowserStore.self) private var store
    let folder: TabFolder
    let space: Space
    @State private var hovering = false
    @State private var targeted = false
    @State private var pickingIcon = false

    var body: some View {
        HStack(spacing: 10) {
            FolderGlyph(folder: folder, tint: Theme.accent(for: space))
                .padding(4)
                .contentShape(Rectangle())
                .padding(-4)
                .onTapGesture { pickingIcon = true }
                .help("Change Icon")
                .popover(isPresented: $pickingIcon, arrowEdge: .bottom) { FolderIconPicker(folder: folder) }
            Text(folder.name)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(folder.isOpen ? 90 : 0))
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 10)
        .frame(height: Theme.rowHeight)
        .background { RowPlate(selected: false, hovering: hovering || targeted) }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.rowRadius * roundness, style: .continuous)
                .strokeBorder(Theme.accent(for: space), lineWidth: 1.5)
                .opacity(targeted ? 1 : 0)
        }
        .animation(Theme.motion, value: targeted)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { folder.isOpen.toggle() } }
        .onHover { hovering = $0 }
        .draggable("folder:" + folder.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            if let dropped = store.folder(id: id) {
                store.move(dropped, into: folder)
            } else if let tab = store.tab(id: id) {
                store.place(tab, in: folder)
            } else {
                return false
            }
            return true
        } isTargeted: { targeted = $0 }
        .contextMenu {
            Button("Rename…") { store.folderToRename = folder }
            Button("Change Icon…") { pickingIcon = true }
            Divider()
            Button("New Subfolder") { store.newFolder(in: folder) }
            Button("New Folder") { store.newFolder() }
            let targets = space.allFolders.filter { t in !folder.allFolders.contains { $0.id == t.id } && t.id != space.parent(of: folder)?.id }
            if !targets.isEmpty {
                Menu("Move to Folder") {
                    ForEach(targets) { t in Button(t.name) { store.move(folder, into: t) } }
                }
            }
            if space.parent(of: folder) != nil {
                Button("Move Out of Folder") { store.move(folder, into: nil) }
            }
            Divider()
            Button("Delete Folder") { store.delete(folder) }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(folder.isOpen ? "Expanded" : "Collapsed")
    }
}

/// Favicon-sized symbol in the Space's colour, so folder names line up with tab titles. The plain
/// folder is an outline: filled, it read as a solid block on pale Space colours.
/// Imported symbols unavailable on this OS fall back to the folder.
struct FolderGlyph: View {
    let folder: TabFolder
    let tint: Color

    var body: some View {
        let symbol = folder.icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 } ?? "folder"
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .frame(width: 16, height: 16)
    }
}

/// Symbols for a folder, grouped by theme and searchable by symbol or group name; the trash clears
/// it back to a plain folder.
struct FolderIconPicker: View {
    let folder: TabFolder
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    struct Category: Identifiable {
        let title: LocalizedStringResource
        let symbols: [String]
        var id: String { symbols[0] }
    }

    static let categories: [Category] = [
        Category(title: "Work", symbols: [
            "briefcase.fill", "building.2.fill", "building.columns.fill", "chart.bar.fill", "chart.pie.fill",
            "chart.line.uptrend.xyaxis", "doc.fill", "doc.text.fill", "calendar", "clock.fill", "alarm.fill", "hourglass",
            "paperclip", "printer.fill", "tray.fill", "archivebox.fill", "envelope.fill", "phone.fill", "megaphone.fill",
            "checkmark.square.fill", "flag.fill", "pin.fill", "tag.fill", "bookmark.fill", "bell.fill", "key.fill",
            "lock.fill", "shield.fill",
        ]),
        Category(title: "Money & Shopping", symbols: [
            "creditcard.fill", "banknote.fill", "dollarsign", "cart.fill", "bag.fill", "basket.fill", "storefront.fill",
            "gift.fill", "shippingbox.fill",
        ]),
        Category(title: "Technology", symbols: [
            "chevron.left.forwardslash.chevron.right", "curlybraces", "terminal.fill", "cpu.fill", "server.rack",
            "cylinder.split.1x2.fill", "desktopcomputer", "laptopcomputer", "iphone", "keyboard.fill", "ladybug.fill",
            "wifi", "antenna.radiowaves.left.and.right", "icloud.fill", "link", "globe", "hammer.fill", "wrench.fill",
            "puzzlepiece.fill", "square.stack.3d.up.fill", "square.grid.2x2.fill", "circle.grid.3x3.fill",
        ]),
        Category(title: "Learning", symbols: [
            "book.fill", "books.vertical.fill", "magazine.fill", "newspaper.fill", "graduationcap.fill", "lightbulb.fill",
            "pencil", "atom", "flask.fill", "testtube.2", "brain.head.profile",
        ]),
        Category(title: "Media & Art", symbols: [
            "film.fill", "tv.fill", "play.rectangle.fill", "video.fill", "camera.fill", "photo.fill", "music.note",
            "music.mic", "headphones", "guitars.fill", "pianokeys", "paintbrush.fill", "paintpalette.fill", "scissors",
            "theatermasks.fill", "ticket.fill", "gamecontroller.fill", "dice.fill", "sparkles", "wand.and.stars",
        ]),
        Category(title: "People", symbols: [
            "person.fill", "person.2.fill", "person.3.fill", "face.smiling.fill", "bubble.left.fill", "heart.fill",
            "paperplane.fill", "eye.fill", "crown.fill",
        ]),
        Category(title: "Travel & Places", symbols: [
            "airplane", "car.fill", "bicycle", "tram.fill", "sailboat.fill", "map.fill", "mappin", "location.fill",
            "globe.americas.fill", "house.fill", "bed.double.fill", "umbrella.fill",
        ]),
        Category(title: "Nature", symbols: [
            "leaf.fill", "tree.fill", "mountain.2.fill", "sun.max.fill", "moon.fill", "cloud.fill", "snowflake",
            "drop.fill", "flame.fill", "bolt.fill", "pawprint.fill", "dog.fill", "cat.fill", "bird.fill", "fish.fill",
        ]),
        Category(title: "Food, Health & Sport", symbols: [
            "fork.knife", "cup.and.saucer.fill", "wineglass.fill", "birthday.cake.fill", "carrot.fill", "dumbbell.fill",
            "figure.run", "soccerball", "football.fill", "basketball.fill", "trophy.fill", "medal.fill", "stethoscope",
            "cross.case.fill", "pills.fill",
        ]),
        Category(title: "Symbols", symbols: [
            "star.fill", "circle.fill", "exclamationmark.triangle.fill", "infinity", "number", "folder.fill",
        ]),
    ]

    /// A group matches by its (localized) name, otherwise its symbols match by their SF Symbol name.
    // ponytail: symbol names are English; add per-symbol keywords if searching in Portuguese falls short.
    private var shown: [Category] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return Self.categories }
        return Self.categories.compactMap { category in
            if String(localized: category.title).localizedStandardContains(text) { return category }
            let symbols = category.symbols.filter { $0.replacing(".", with: " ").localizedStandardContains(text) }
            return symbols.isEmpty ? nil : Category(title: category.title, symbols: symbols)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Spacer()
                Text("Icons").font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            .overlay(alignment: .trailing) {
                Button { folder.icon = nil; dismiss() } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Remove Icon")
                    .disabled(folder.icon == nil)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Icons", text: $query)
                    .textFieldStyle(.plain)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 7))
            ScrollView {
                let categories = shown
                if categories.isEmpty {
                    Text("No Icons")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(categories) { category in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(category.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 7), spacing: 6) {
                                ForEach(category.symbols, id: \.self) { symbol in
                                    Button {
                                        folder.icon = symbol
                                        dismiss()
                                    } label: {
                                        Image(systemName: symbol)
                                            .font(.system(size: 14))
                                            .frame(width: 28, height: 28)
                                            .background(folder.icon == symbol ? AnyShapeStyle(.tint.opacity(0.3)) : AnyShapeStyle(.clear),
                                                        in: .rect(cornerRadius: 7))
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(symbol)
                                }
                            }
                        }
                    }
                }
            }
            .frame(height: 280)
        }
        .padding(12)
        .frame(width: 250)
    }
}

struct EssentialTile: View {
    @Environment(\.roundness) private var roundness
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab
    let space: Space
    @State private var targeted = false
    @State private var hovering = false

    var body: some View {
        let selected = space.selectedTabID == tab.id
        // Like Zen: the selected Essential takes on its icon's own colour.
        let tint = selected ? tab.favicon.flatMap(Favicons.accent(of:)).map(Color.init(nsColor:)) : nil
        let shape = RoundedRectangle(cornerRadius: Theme.tileRadius * roundness, style: .continuous)
        TabIcon(tab: tab, space: space, size: 18)
            .opacity(!tab.isLoaded && !selected ? 0.7 : 1)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.tileHeight)
            .background {
                ZStack {
                    shape.fill(.white.opacity(0.07))
                    if let tint {
                        shape.fill(tint.opacity(0.38))
                        shape.strokeBorder(tint.opacity(0.65), lineWidth: 1)
                    } else {
                        RowPlate(selected: selected, hovering: hovering, radius: Theme.tileRadius * roundness)
                    }
                }
                .animation(Theme.motion, value: selected)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.tileRadius * roundness, style: .continuous)
                    .strokeBorder(Theme.accent(for: space), lineWidth: 1.5)
                    .opacity(targeted ? 1 : 0)
            }
            .overlay(alignment: .topTrailing) {
                // Which Essential is making sound; click to mute it without switching to it.
                if tab.isAudible || tab.isMuted {
                    Button { store.toggleMute(tab) } label: {
                        Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .symbolEffect(.variableColor.iterative, options: .repeat(.continuous),
                                          isActive: !tab.isMuted && tab.isAudible)
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(Theme.accent(for: space).opacity(0.9), in: .circle)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                    .help(LocalizedStringKey(tab.isMuted ? "Unmute Tab" : "Mute Tab"))
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(Theme.motion, value: tab.isAudible || tab.isMuted)
            .onHover { hovering = $0; store.trackHover(tab, $0) }
            .animation(Theme.motion, value: targeted)
            .contentShape(Rectangle())
            .onTapGesture { store.select(tab) }
            .draggable(tab.id.uuidString)
            // Dropping on a tile takes its slot: adds a dragged row, or reorders Essentials.
            .tabDrop(store, isTargeted: { targeted = $0 }) { dropped in
                store.place(dropped, in: .essentials, at: space.essentials.firstIndex { $0.id == tab.id } ?? .max)
            }
            .help(tab.displayTitle)
            .contextMenu { TabMenu(tab: tab) }
    }
}

/// The site's favicon, or its first letter on the Space's accent until one is known.
struct TabIcon: View {
    let tab: BrowserTab
    let space: Space
    let size: CGFloat

    var body: some View {
        Group {
            if let favicon = tab.favicon {
                Image(nsImage: favicon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            } else if tab.url == nil {
                Image(systemName: "sparkle")
                    .font(.system(size: size * 0.8, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
            } else {
                let letter = (tab.url?.host()?.replacing(/^www\./, with: "") ?? tab.displayTitle).prefix(1).uppercased()
                Text(letter.isEmpty ? "•" : letter)
                    .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Theme.iconBackground(for: space), in: .rect(cornerRadius: size * 0.28))
            }
        }
        .task(id: tab.url?.host()) {
            // Restored and unloaded tabs never create a web view for an icon.
            guard tab.favicon == nil, let image = await Favicons.icon(for: tab.url),
                  !Task.isCancelled, tab.favicon == nil else { return }
            tab.favicon = image
        }
    }
}

struct TabMenu: View {
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab

    var body: some View {
        let space = store.space(of: tab)
        let section = space?.section(of: tab)
        let folder = space?.folder(of: tab)
        if section == .essentials {
            Button("Remove from Essentials") { store.place(tab, in: .tabs, at: 0) }
        } else {
            Button("Add to Essentials") { store.place(tab, in: .essentials, at: .max) }
        }
        if section == .pinned {
            Button("Unpin") { store.place(tab, in: .tabs, at: 0) }
        } else {
            Button("Pin") { store.place(tab, in: .pinned, at: .max) }
        }
        if let folders = space?.allFolders.filter({ $0.id != folder?.id }), !folders.isEmpty {
            Menu("Move to Folder") {
                ForEach(folders) { f in Button(f.name) { store.place(tab, in: f) } }
            }
        }
        if folder != nil {
            Button("Remove from Folder") { store.place(tab, in: .pinned, at: 0) }
        }
        if section == .pinned {
            Button("New Folder") { store.newFolder() }
        }
        Button(LocalizedStringKey(tab.isPoppedOut ? "Exit Picture in Picture" : "Picture in Picture")) { PopOutPlayer.shared.toggle(tab) }
            .disabled(!tab.isLoaded)
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string)
        }
        .disabled(tab.url == nil)
        Button("Share…") { PageTools.share(tab) }.disabled(tab.url == nil)
        if tab.hasLeftPinnedPage {
            Button("Back to Pinned Page") { store.resetToPinned(tab) }
        }
        Button("Duplicate Tab") { store.duplicate(tab) }.disabled(tab.url == nil)
        Button(LocalizedStringKey(tab.isMuted ? "Unmute Tab" : "Mute Tab")) { store.toggleMute(tab) }.disabled(!tab.isLoaded)
        Button("Open in Split View") { store.openInSplit(tab) }
        let others = store.spaces.filter { $0.id != space?.id }
        if !others.isEmpty {
            Menu("Move to Space") {
                ForEach(others) { other in Button(other.name) { store.move(tab, to: other) } }
            }
        }
        Divider()
        Button(LocalizedStringKey(section == .tabs ? "Close Tab" : "Unload")) { store.close(tab) }
        if section == .tabs {
            Button("Close Other Tabs") { store.closeOthers(tab) }
            Button("Close Tabs Below") { store.closeBelow(tab) }
        }
    }
}

/// Toolbox on the left opens the library, Space dots sit centred, downloads on the right. While
/// the library is open only the toolbox stays, under the rail, as its close button.
struct BottomBar: View {
    @Environment(BrowserStore.self) private var store
    @State private var showingDownloads = false

    var body: some View {
        let space = store.activeSpace
        let library = store.library != nil
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 0) {
                ToolboxButton(open: library, tint: Theme.accent(for: space)) {
                    store.library = library ? nil : .spaces
                }
                .contextMenu { Button("New Space") { store.addSpace() } }
                // Centred under the library rail while it is open.
                .padding(.leading, library ? (LibrarySection.railWidth - Theme.controlSize) / 2 - 2 : 0)

                Spacer(minLength: 8)

                if !library {
                    DownloadsButton(accent: Theme.accent(for: space)) { showingDownloads.toggle() }
                        .popover(isPresented: $showingDownloads, arrowEdge: .top) { DownloadsPopover() }
                        .transition(.opacity)
                }
            }
            // Centred on the sidebar, not between the two side controls.
            .overlay {
                if !library { SpaceDots().transition(.opacity) }
            }
        }
        .padding(.horizontal, 2)
    }
}

/// The library's toolbox. Hovering lifts the lid a little and three tiny sparkles drift out; with
/// the library open it becomes the close button.
struct ToolboxButton: View {
    let open: Bool
    let tint: Color
    let action: () -> Void
    @State private var hovering = false
    @State private var burst = 0
    @State private var appeared = Date.distantFuture
    @State private var dwell: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                if open {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                } else {
                    BoxGlyph(lid: hovering && !reduceMotion ? 1 : 0)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .controlHover(hovering)
            .frame(width: Theme.controlSize, height: Theme.controlSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .overlay {
            if !reduceMotion && !open { Sparkles(trigger: burst, tint: tint).allowsHitTesting(false) }
        }
        .animation(.spring(duration: 0.35, bounce: 0.3), value: open)
        .onAppear { appeared = .now }
        .onHover { inside in
            withAnimation(.spring(duration: 0.6, bounce: 0.15)) { hovering = inside }
            dwell?.cancel()
            // Only a pointer that arrives and rests: not one the layout slid under the button
            // (sidebar appearing, library closing) and not one just passing over it.
            guard inside, !open, Date.now.timeIntervalSince(appeared) > 0.6 else { return }
            dwell = Task {
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled, hovering { burst += 1 }
            }
        }
        // Esc closes the library, as the rail's old Back button did.
        .keyboardShortcut(open ? KeyboardShortcut(.escape, modifiers: []) : nil)
        .help(open ? "Close Library" : "Library")
        .accessibilityLabel(open ? "Close Library" : "Library")
    }
}

/// A small box drawn in strokes so its lid can hinge open from the left corner.
private struct BoxGlyph: View {
    /// 0 closed, 1 lid lifted.
    var lid: CGFloat

    var body: some View {
        VStack(spacing: 1) {
            RoundedRectangle(cornerRadius: 1.5)
                .stroke(.foreground, lineWidth: 1.4)
                .frame(width: 12.5, height: 3.5)
                .rotationEffect(.degrees(-20 * lid), anchor: .bottomLeading)
                .offset(y: -1 * lid)
            ZStack {
                RoundedRectangle(cornerRadius: 2)
                    .stroke(.foreground, lineWidth: 1.4)
                Capsule()
                    .fill(.foreground)
                    .frame(width: 4, height: 1.4)
                    .offset(y: -1.2)
            }
            .frame(width: 11, height: 7.5)
        }
        .offset(y: 0.5)
    }
}

/// Three sparkles that rise from the box, turn a quarter and fade, slightly staggered.
private struct Sparkles: View {
    let trigger: Int
    let tint: Color
    // ponytail: fixed paths; randomise per burst if it ever feels repetitive.
    private let paths: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [(-11, -14, 6), (1, -19, 8), (12, -12, 5)]

    var body: some View {
        ZStack {
            ForEach(paths.indices, id: \.self) { i in
                let path = paths[i]
                Image(systemName: "sparkle")
                    .font(.system(size: path.size, weight: .bold))
                    .foregroundStyle(tint)
                    .keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { view, t in
                        view
                            .scaleEffect(0.3 + 0.7 * sin(CGFloat.pi * t))
                            .rotationEffect(.degrees(90 * t))
                            .offset(x: path.x * t, y: path.y * t)
                            .opacity(sin(CGFloat.pi * t))
                    } keyframes: { _ in
                        LinearKeyframe(0, duration: Double(i) * 0.07)
                        CubicKeyframe(1, duration: 0.75)
                    }
            }
        }
        .offset(y: -3)
    }
}

struct SpaceDots: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: UUID?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(store.spaces) { space in
                let active = space.id == store.activeSpaceID
                let lifted = hovered == space.id
                Circle()
                    .fill(active ? (scheme == .dark ? Color.white : Color.primary)
                                 : Color.primary.opacity(lifted ? 0.6 : 0.3))
                    // A faint glow marks the current Space in the dark.
                    .shadow(color: .white.opacity(active && scheme == .dark ? 0.5 : 0), radius: 3)
                    .frame(width: 6, height: 6)
                    .scaleEffect(active ? 1.2 : lifted ? 1.15 : 1)
                    .offset(y: lifted && !reduceMotion ? -3 : 0)
                    .frame(width: 14, height: 22)
                    .contentShape(Rectangle())
                    .overlay(alignment: .top) {
                        if lifted {
                            Text(space.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                // Material, not glass: glass here would melt into the dots capsule.
                                .background(.regularMaterial, in: .capsule)
                                .offset(y: -30)
                                .transition(.opacity.combined(with: .offset(y: 4)))
                                .allowsHitTesting(false)
                        }
                    }
                    .zIndex(lifted ? 1 : 0)
                    .onHover { inside in
                        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0.5)) {
                            if inside { hovered = space.id } else if hovered == space.id { hovered = nil }
                        }
                    }
                    .onTapGesture { store.switchSpace(to: space) }
                    .accessibilityLabel(space.name)
                    .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(Theme.motion, value: store.activeSpaceID)
        .contextMenu { Button("New Space") { store.addSpace() } }
    }
}

/// A portrait shares the Space's color without adding another glass surface inside a control.
struct SpaceBadge: View {
    let space: Space
    let size: CGFloat

    var body: some View {
        Group {
            if let avatar = space.avatar {
                Image(nsImage: avatar)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(space.name.prefix(1).uppercased())
                    .font(.system(size: size * 0.43, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.badgeForeground(for: space))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.accent(for: space).gradient)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.34))
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.34)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

private struct SpaceSwitcher: View {
    @Environment(BrowserStore.self) private var store
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Spaces")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.top, 4)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(store.spaces) { space in
                        SpaceSwitcherRow(space: space, selected: store.activeSpaceID == space.id) {
                            store.switchSpace(to: space)
                            isPresented = false
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(312, CGFloat(store.spaces.count) * 48 - 4))
            Divider().padding(.horizontal, 8)
            HStack {
                Button("New Space", systemImage: "plus") {
                    isPresented = false
                    store.addSpace()
                }
                Spacer()
                Button("Library", systemImage: "square.grid.2x2") {
                    isPresented = false
                    store.library = .spaces
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .padding(8)
        }
        .padding(8)
        .frame(width: 280)
    }
}

private struct SpaceSwitcherRow: View {
    let space: Space
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SpaceBadge(space: space, size: 28)
                Text(space.name)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background { RowPlate(selected: selected, hovering: hovering) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Downloads control: a thin progress ring traces the button while files arrive (spinning when the
/// size is unknown), and the arrow briefly turns into a checkmark when one finishes.
struct DownloadsButton: View {
    let accent: Color
    let action: () -> Void
    @State private var justFinished = false
    @State private var spin = false
    @State private var hovering = false
    @State private var dips = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let downloads = Downloads.shared
        let running = downloads.items.filter { $0.state == .running }
        let known = running.compactMap(\.fraction)
        // Overall progress across running files; nil while no size is known yet.
        let fraction: Double? = known.isEmpty ? nil : known.reduce(0, +) / Double(running.count)
        let finished = downloads.items.filter { $0.state == .finished }.count

        Button(action: action) {
            Image(systemName: justFinished ? "checkmark" : "tray.and.arrow.down")
                .font(.system(size: 13.5, weight: .medium))
                .controlHover(hovering || justFinished)
                .symbolEffect(.bounce.down.byLayer, options: .speed(0.8), value: dips)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                .symbolEffect(.bounce.down, options: .repeat(.periodic(delay: 1.2)),
                              isActive: !running.isEmpty && !reduceMotion)
                .frame(width: Theme.controlSize, height: Theme.controlSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .onHover { inside in
            hovering = inside
            if inside && !reduceMotion { dips += 1 }
        }
        .overlay {
            if !running.isEmpty {
                ZStack {
                    Circle().stroke(.primary.opacity(0.12), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: fraction.map { max(0.03, $0) } ?? 0.25)
                        .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90 + (fraction == nil && spin && !reduceMotion ? 360 : 0)))
                        .animation(.smooth(duration: 0.3), value: fraction)
                }
                .padding(-2.5)
                .allowsHitTesting(false)
                .transition(.opacity)
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spin = true }
                }
                .onDisappear { spin = false }
            }
        }
        .animation(.easeOut(duration: 0.25), value: running.isEmpty)
        .onChange(of: finished) { old, new in
            guard new > old else { return }
            withAnimation(Theme.motion) { justFinished = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation(Theme.motion) { justFinished = false } }
        }
        .help(running.isEmpty ? "Downloads" : "Downloading \(running.count) file\(running.count == 1 ? "" : "s")")
        .accessibilityLabel("Downloads")
    }
}
