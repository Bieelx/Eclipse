import SwiftUI

struct Sidebar: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationButtons()
                .frame(height: 28)
                .padding(.leading, 72) // room for the traffic lights
            CommandField(floating: false)
            SpaceTabs(space: store.activeSpace)
                .id(store.activeSpaceID)
                .transition(.push(from: store.spaceSwitchEdge))
            SpaceBar()
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .clipped()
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

/// Pinned tiles, then the regular tab list, for one Space.
struct SpaceTabs: View {
    @Environment(BrowserStore.self) private var store
    let space: Space

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !space.pinnedTabs.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], spacing: 6) {
                    ForEach(space.pinnedTabs) { tab in PinnedTile(tab: tab, space: space) }
                }
                Divider().padding(.horizontal, 6)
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

            List {
                ForEach(space.tabs) { tab in
                    TabRow(tab: tab, space: space)
                        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .onMove { store.moveTabs(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .animation(.snappy(duration: 0.25), value: space.tabs.map(\.id))
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct TabRow: View {
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab
    let space: Space
    @State private var hovering = false

    var body: some View {
        let selected = space.selectedTabID == tab.id
        HStack(spacing: 8) {
            TabIcon(tab: tab, hue: space.hue, size: 16)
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
                .help("Close Tab")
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

struct PinnedTile: View {
    @Environment(BrowserStore.self) private var store
    let tab: BrowserTab
    let space: Space

    var body: some View {
        let selected = space.selectedTabID == tab.id
        TabIcon(tab: tab, hue: space.hue, size: 20)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .opacity(tab.webView == nil && !selected ? 0.6 : 1)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(selected ? AnyShapeStyle(.background.opacity(0.6)) : AnyShapeStyle(.primary.opacity(0.06)))
            }
            .contentShape(Rectangle())
            .onTapGesture { store.select(tab) }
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
        let pinned = store.space(of: tab)?.pinnedTabs.contains { $0.id == tab.id } == true
        Button(pinned ? "Unpin" : "Pin") { store.togglePin(tab) }
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.url?.absoluteString ?? "", forType: .string)
        }
        .disabled(tab.url == nil)
        Divider()
        Button(pinned ? "Unload" : "Close Tab") { store.close(tab) }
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
