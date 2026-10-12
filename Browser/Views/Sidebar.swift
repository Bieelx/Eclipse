import SwiftUI

struct Sidebar: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationButtons()
                .frame(height: 28)
                .padding(.leading, 72) // room for the traffic lights
            CommandField(floating: false)
            SpaceTabs(space: store.activeSpace)
                .id(store.activeSpaceID)
                .transition(reduceMotion ? AnyTransition.opacity : .push(from: store.spaceSwitchEdge))
            SpaceBar()
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .clipped()
        .background(SpaceSwipe { store.switchSpace(by: $0) })
    }
}

/// Two-finger horizontal trackpad swipe over the sidebar switches Space. SwiftUI on macOS has no swipe
/// gesture, so this watches scroll events without consuming them: the tab list still scrolls, and the
/// web view's own back/forward swipe is untouched because only events over the sidebar count.
struct SpaceSwipe: NSViewRepresentable {
    let onSwipe: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { context.coordinator.onSwipe = onSwipe }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.stop() }

    func makeCoordinator() -> Coordinator { Coordinator(onSwipe: onSwipe) }

    final class Coordinator {
        weak var view: NSView?
        var onSwipe: (Int) -> Void
        private var monitor: Any?
        private var delta = CGSize.zero
        private var armed = false

        init(onSwipe: @escaping (Int) -> Void) {
            self.onSwipe = onSwipe
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) {
            // Trackpad gestures only; mouse wheels have no precise deltas or phases.
            guard event.hasPreciseScrollingDeltas, let view, event.window === view.window,
                  view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return }
            switch event.phase {
            case .began:
                delta = .zero
                armed = true
            case .changed where armed:
                delta.width += event.scrollingDeltaX
                delta.height += event.scrollingDeltaY
                guard abs(delta.width) > 60, abs(delta.width) > 2 * abs(delta.height) else { return }
                armed = false // at most one switch per gesture
                // Deltas already follow the system scroll direction: with natural scrolling,
                // fingers moving left give negative X, which goes to the next Space, like Arc.
                onSwipe(delta.width < 0 ? 1 : -1)
            default:
                break // momentum, end, cancel
            }
        }
    }
}

struct NavigationButtons: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        let tab = store.selectedTab
        HStack(spacing: 2) {
            Spacer()
            iconButton("chevron.left", "Back") { tab?.webView?.goBack() }
                .disabled(tab?.canGoBack != true)
            iconButton("chevron.right", "Forward") { tab?.webView?.goForward() }
                .disabled(tab?.canGoForward != true)
            if tab?.isLoading == true {
                iconButton("xmark", "Stop") { tab?.webView?.stopLoading() }
            } else {
                iconButton("arrow.clockwise", "Reload") { tab?.webView?.reload() }
                    .disabled(tab == nil)
            }
        }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Essential tiles, then one scrolling list: pinned rows, a divider, New Tab and the regular tabs.
struct SpaceTabs: View {
    @Environment(BrowserStore.self) private var store
    let space: Space
    @State private var draggingTab = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !space.essentials.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], spacing: 6) {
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
                    ForEach(space.pinnedTabs) { tab in row(tab) }
                        .onMove { store.moveTabs(in: .pinned, from: $0, to: $1) }
                        .dropDestination(for: String.self) { drop($0, in: .pinned, at: $1) }
                    if space.pinnedTabs.isEmpty && draggingTab {
                        DropZone(title: "Drop to Pin", systemImage: "pin") { store.place($0, in: .pinned, at: 0) }
                            .sidebarRow()
                    }
                }
                Section {
                    if !space.pinnedTabs.isEmpty {
                        Divider().padding(.horizontal, 6).padding(.vertical, 3).sidebarRow()
                    }
                    Button { store.commandMode = .newTab } label: {
                        Label("New Tab", systemImage: "plus")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .sidebarRow()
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
    }

    private func row(_ tab: BrowserTab) -> some View {
        TabRow(tab: tab, space: space)
            .sidebarRow()
            .itemProvider {
                trackDrag()
                return NSItemProvider(object: tab.id.uuidString as NSString)
            }
    }

    /// Tabs dropped in from another section move here; reordering within a section stays with onMove.
    private func drop(_ ids: [String], in section: TabSection, at index: Int) {
        guard let tab = ids.first.flatMap(store.tab(id:)), space.section(of: tab) != section else { return }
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
    func sidebarRow() -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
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
        HStack(spacing: 8) {
            TabIcon(tab: tab, hue: space.hue, size: 16)
                .opacity(pinned && !tab.isLoaded && !selected ? 0.6 : 1)
            Text(tab.displayTitle)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if hovering || selected {
                Button { store.close(tab) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help(pinned ? "Unload Tab" : "Close Tab")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 9).fill(.background.opacity(0.55))
                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
            } else if hovering {
                RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.06))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { store.select(tab) }
        .onHover { hovering = $0 }
        .contextMenu { TabMenu(tab: tab) }
    }
}

struct EssentialTile: View {
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab
    let space: Space
    @State private var targeted = false

    var body: some View {
        let selected = space.selectedTabID == tab.id
        TabIcon(tab: tab, hue: space.hue, size: 20)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .opacity(!tab.isLoaded && !selected ? 0.6 : 1)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(selected ? AnyShapeStyle(.background.opacity(0.6)) : AnyShapeStyle(.primary.opacity(0.06)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .opacity(targeted ? 1 : 0)
            }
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
    let hue: Double
    let size: CGFloat

    var body: some View {
        Group {
            if let favicon = tab.favicon {
                Image(nsImage: favicon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            } else {
                let letter = (tab.url?.host()?.replacing(/^www\./, with: "") ?? tab.displayTitle).prefix(1).uppercased()
                Text(letter.isEmpty ? "•" : letter)
                    .font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Color(hue: hue, saturation: 0.55, brightness: 0.8), in: .rect(cornerRadius: size * 0.28))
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
        let section = store.space(of: tab)?.section(of: tab)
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
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string)
        }
        .disabled(tab.url == nil)
        Divider()
        Button(section == .tabs ? "Close Tab" : "Unload") { store.close(tab) }
    }
}

struct SpaceBar: View {
    @Environment(BrowserStore.self) private var store
    @State private var renaming: Space?
    @State private var newName = ""

    var body: some View {
        HStack(spacing: 6) {
            Text(store.activeSpace.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            ForEach(store.spaces) { space in
                let active = space.id == store.activeSpaceID
                Circle()
                    .fill(Color(hue: space.hue, saturation: 0.6, brightness: 0.85))
                    .frame(width: active ? 9 : 7, height: active ? 9 : 7)
                    .opacity(active ? 1 : 0.5)
                    .frame(width: 16, height: 20)
                    .contentShape(Rectangle())
                    .onTapGesture { store.switchSpace(to: space) }
                    .help(space.name)
                    .contextMenu {
                        Button("Rename…") { newName = space.name; renaming = space }
                        Button("Delete Space", role: .destructive) { store.delete(space) }
                            .disabled(store.spaces.count == 1)
                    }
            }
            Button { store.addSpace() } label: {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .help("New Space")
        }
        .padding(.horizontal, 6)
        .alert("Rename Space", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if !newName.isEmpty { renaming?.name = newName } }
            Button("Cancel", role: .cancel) {}
        }
    }
}
