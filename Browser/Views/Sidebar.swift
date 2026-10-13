import SwiftUI

struct Sidebar: View {
    @Environment(BrowserStore.self) private var store
    /// True when shown over the page in focus mode, inside its own rounded panel.
    var floating = false

    var body: some View {
        let margin = floating ? Theme.floatingMargin : Theme.windowInset
        VStack(alignment: .leading, spacing: 10) {
            TopBar(floating: floating, margin: margin)
            CommandField(floating: false)
            SpacePager()
            BottomBar()
        }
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
        Button("Settings…") { SidebarActions.openSettings() }
        Divider()
        Button("Hide Sidebar") { withAnimation(.snappy(duration: 0.3)) { store.isSidebarVisible = false } }
    }
}

enum SidebarActions {
    static func openSettings() {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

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
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
            item.target = action
            item.representedObject = action // NSMenuItem.target is weak
            menu.addItem(item)
        }
        add("New Tab") { store.newTab() }
        add("New Folder") { store.newFolder() }
        add("New Space") { store.addSpace() }
        menu.addItem(.separator())
        add("Import from Zen…") { store.importFromZen() }
        add("Settings…") { openSettings() }
        menu.addItem(.separator())
        add("Hide Sidebar") { withAnimation(.snappy(duration: 0.3)) { store.isSidebarVisible = false } }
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
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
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
    /// True from the first swipe event (or a programmatic switch) until the pages settle.
    @State private var moving = false
    @State private var width: CGFloat = 260
    private let gap: CGFloat = 24

    // Every Space's tab list stays alive, laid out side by side by index. A swipe only changes an
    // offset, so nothing is built or torn down mid-gesture; at rest the inactive pages are hidden
    // and ignore clicks.
    var body: some View {
        let active = activeIndex
        ZStack(alignment: .top) {
            ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, space in
                let isActive = index == active
                SpaceTabs(space: space)
                    .offset(x: CGFloat(index - active) * (width + gap) + drag)
                    .opacity(isActive || moving ? 1 : 0)
                    .allowsHitTesting(isActive && !moving)
                    .zIndex(isActive ? 1 : 0)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(SpaceSwipe(begin: begin, change: change, end: end))
        .onChange(of: store.activeSpaceID) {
            // Keyboard, dots or menu: let the pages slide with the store's animation, then rest.
            guard !moving else { return }
            moving = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if drag == 0 { moving = false } }
        }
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
        let settle: Animation = reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.34, bounce: 0.08)
        withAnimation(settle) {
            drag = 0
            // Switching index and zeroing the drag together keeps every page's on-screen position
            // continuous, so the spring starts exactly where the fingers left off.
            if let target { store.activeSpaceID = target.id }
        } completion: {
            if drag == 0 { moving = false }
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

/// Traffic-light row: sidebar toggle on the left, navigation on the right, all round glass.
struct TopBar: View {
    @Environment(BrowserStore.self) private var store
    let floating: Bool
    let margin: CGFloat

    var body: some View {
        let tab = store.selectedTab
        let docked = store.isSidebarVisible
        let lights = store.windowControls
        HStack(spacing: 8) {
            // Docked, the row shares the title area with the traffic lights and centres on them.
            if !floating { Color.clear.frame(width: max(0, lights.maxX + 12 - margin)) }
            GlassCircleButton(symbol: "sidebar.left", label: docked ? "Hide Sidebar" : "Keep Sidebar Open") {
                withAnimation(.snappy(duration: 0.3)) { store.isSidebarVisible.toggle() }
            }
            Spacer(minLength: 0)
            GlassCircleButton(symbol: "chevron.left", label: "Back") { tab?.webView?.goBack() }
                .disabled(tab?.canGoBack != true)
            if tab?.canGoForward == true {
                GlassCircleButton(symbol: "chevron.right", label: "Forward") { tab?.webView?.goForward() }
                    .transition(.scale.combined(with: .opacity))
            }
            if tab?.isLoading == true {
                GlassCircleButton(symbol: "xmark", label: "Stop") { tab?.webView?.stopLoading() }
            } else {
                GlassCircleButton(symbol: "arrow.clockwise", label: "Reload") { tab?.webView?.reload() }
                    .disabled(tab?.isLoaded != true)
            }
        }
        .frame(height: floating ? Theme.controlSize : max(Theme.controlSize, lights.midY * 2))
        .animation(.snappy(duration: 0.2), value: tab?.canGoForward)
    }
}

/// Essential tiles, then one scrolling list: pinned rows, a divider, New Tab and the regular tabs.
struct SpaceTabs: View {
    @Environment(BrowserStore.self) private var store
    let space: Space
    @State private var draggingTab = false
    @State private var folderName = ""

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
                    ForEach(space.folders) { folder in
                        FolderRow(folder: folder, space: space).sidebarRow()
                        // A collapsed folder still shows its selected tab, like Arc.
                        ForEach(folder.isOpen ? folder.tabs : folder.tabs.filter { $0.id == space.selectedTabID }) { tab in
                            row(tab, indent: 14)
                        }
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
                    if !space.pinnedTabs.isEmpty || !space.folders.isEmpty {
                        Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
                            .padding(.horizontal, 4).padding(.vertical, 6).sidebarRow()
                    }
                    NewTabRow().sidebarRow()
                    ForEach(space.tabs) { tab in row(tab) }
                        .onMove { store.moveTabs(in: .tabs, from: $0, to: $1) }
                        .dropDestination(for: String.self) { drop($0, in: .tabs, at: $1) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .animation(.snappy(duration: 0.25), value: space.allTabs.map(\.id))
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

    private func row(_ tab: BrowserTab, indent: CGFloat = 0) -> some View {
        TabRow(tab: tab, space: space)
            .sidebarRow(indent: indent)
            .itemProvider {
                trackDrag()
                return NSItemProvider(object: tab.id.uuidString as NSString)
            }
    }

    /// Tabs dropped in from another section move here; reordering within a section stays with onMove.
    private func drop(_ ids: [String], in section: TabSection, at index: Int) {
        guard let tab = ids.first.flatMap(store.tab(id:)),
              space.section(of: tab) != section || space.folder(of: tab) != nil else { return }
        store.place(tab, in: section, at: index)
    }

    /// SwiftUI reports no drag end, but a drag lasts exactly as long as the mouse button is held.
    private func trackDrag() {
        withAnimation(.snappy) { draggingTab = true }
        Task {
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            withAnimation(.snappy) { draggingTab = false }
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
        Label(title, systemImage: systemImage)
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
            .animation(.snappy(duration: 0.2), value: targeted)
            .tabDrop(store, isTargeted: { targeted = $0 }, action: action)
            .transition(.opacity)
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
    func sidebarRow(indent: CGFloat = 0) -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: indent, bottom: 1, trailing: 0))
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
            if hovering || selected {
                Button { store.close(tab) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(pinned ? "Unload Tab" : "Close Tab")
                .transition(.opacity)
            }
        }
        .font(.system(size: 13, weight: selected ? .medium : .regular))
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: Theme.rowHeight)
        .background { RowPlate(selected: selected, hovering: hovering) }
        .contentShape(Rectangle())
        .onTapGesture { store.select(tab) }
        .onHover { hovering = $0 }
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

/// Collapsible folder of pinned tabs. Click toggles; a tab row dropped on it moves inside.
struct FolderRow: View {
    @Environment(\.roundness) private var roundness
    @Environment(BrowserStore.self) private var store
    let folder: TabFolder
    let space: Space
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(.system(size: 13))
                .foregroundStyle(Theme.accent(for: space))
                .frame(width: 16)
            Text(folder.name)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(folder.isOpen ? 90 : 0))
            Spacer(minLength: 0)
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
        .animation(.snappy(duration: 0.2), value: targeted)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { folder.isOpen.toggle() } }
        .onHover { hovering = $0 }
        .tabDrop(store, isTargeted: { targeted = $0 }) { store.place($0, in: folder) }
        .contextMenu {
            Button("Rename…") { store.folderToRename = folder }
            Button("New Folder") { store.newFolder() }
            Divider()
            Button("Delete Folder") { store.delete(folder) }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(folder.isOpen ? "Expanded" : "Collapsed")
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
        TabIcon(tab: tab, space: space, size: 18)
            .opacity(!tab.isLoaded && !selected ? 0.7 : 1)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.tileHeight)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.tileRadius * roundness, style: .continuous).fill(.white.opacity(0.07))
                    RowPlate(selected: selected, hovering: hovering, radius: Theme.tileRadius * roundness)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.tileRadius * roundness, style: .continuous)
                    .strokeBorder(Theme.accent(for: space), lineWidth: 1.5)
                    .opacity(targeted ? 1 : 0)
            }
            .onHover { hovering = $0 }
            .animation(.snappy(duration: 0.2), value: targeted)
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
            // Restored and unloaded tabs read the cache; they never create a web view for an icon.
            guard tab.favicon == nil, let image = await Favicons.cached(for: tab.url),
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
        if let folders = space?.folders.filter({ $0.id != folder?.id }), !folders.isEmpty {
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
        Button(tab.isPoppedOut ? "Exit Picture in Picture" : "Picture in Picture") { PopOutPlayer.shared.toggle(tab) }
            .disabled(!tab.isLoaded)
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string)
        }
        .disabled(tab.url == nil)
        Divider()
        Button(section == .tabs ? "Close Tab" : "Unload") { store.close(tab) }
    }
}

/// Space menu on the left, Space dots in a glass capsule, downloads on the right.
struct BottomBar: View {
    @Environment(BrowserStore.self) private var store
    @State private var renaming: Space?
    @State private var newName = ""
    @State private var showDownloads = false
    @State private var showCustomColor = false
    @State private var customColor: Color = .blue

    var body: some View {
        let space = store.activeSpace
        HStack(spacing: 0) {
            Menu {
                Text(space.name)
                Button("Rename Space…") { newName = space.name; renaming = space }
                Menu("Color") {
                    ForEach(SpaceColorPreset.allCases) { preset in
                        Button {
                            space.color = preset.hex
                        } label: {
                            Label {
                                Text(preset.rawValue)
                            } icon: {
                                Image(nsImage: Theme.swatchImage(color: preset.nsColor))
                            }
                        }
                    }
                    Divider()
                    Button("Custom…") {
                        customColor = space.color.map(Color.init(hex:)) ?? Color(hue: space.hue, saturation: 0.7, brightness: 0.8)
                        showCustomColor = true
                    }
                }
                Button("New Space") { store.addSpace() }
                Button("New Folder") { store.newFolder() }
                Divider()
                Button("Import from Zen…") { store.importFromZen() }
                Divider()
                Button("Delete Space", role: .destructive) { store.delete(space) }
                    .disabled(store.spaces.count == 1)
            } label: {
                Text(space.name.prefix(1).uppercased())
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.badgeForeground(for: space))
                    .frame(width: Theme.controlSize - 6, height: Theme.controlSize - 6)
                    .background(Theme.accent(for: space).gradient, in: .circle)
                    .frame(width: Theme.controlSize, height: Theme.controlSize)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .glassEffect(.regular.interactive(), in: .circle)
            .help(space.name)
            .popover(isPresented: $showCustomColor, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Space Color").font(.system(size: 13, weight: .semibold))
                    ColorPicker("Custom Color", selection: $customColor, supportsOpacity: false)
                        .labelsHidden()
                        .onChange(of: customColor) { _, newColor in
                            space.color = newColor.toHex()
                        }
                }
                .padding(14)
                .frame(width: 180)
            }

            Spacer(minLength: 8)
            SpaceDots()
            Spacer(minLength: 8)

            GlassCircleButton(symbol: Downloads.shared.hasActive ? "arrow.down.circle.dotted" : "arrow.down",
                              label: "Downloads", tint: Downloads.shared.hasActive ? Theme.accent(for: space) : nil) {
                showDownloads.toggle()
            }
            .popover(isPresented: $showDownloads, arrowEdge: .top) { DownloadsPopover() }
        }
        .padding(.horizontal, 2)
        .alert("Rename Space", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if !newName.isEmpty { renaming?.name = newName } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct SpaceDots: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        HStack(spacing: 2) {
            ForEach(store.spaces) { space in
                let active = space.id == store.activeSpaceID
                Circle()
                    .fill(.primary.opacity(active ? 0.95 : 0.35))
                    .frame(width: 6, height: 6)
                    .scaleEffect(active ? 1.15 : 1)
                    .frame(width: 14, height: 22)
                    .contentShape(Rectangle())
                    .onTapGesture { store.switchSpace(to: space) }
                    .help(space.name)
            }
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(.snappy(duration: 0.25), value: store.activeSpaceID)
        .contextMenu { Button("New Space") { store.addSpace() } }
    }
}
