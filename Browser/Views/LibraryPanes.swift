import SwiftUI

/// History (⌘Y), bookmarks, archived tabs and open pages for the Library.
/// History and archived tabs share one Library section.
struct HistorySection: View {
    @State private var archive = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $archive) {
                Text("History").tag(false)
                Text("Archived").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding([.horizontal, .top], 14)
            if archive { ArchivePane() } else { HistoryPane() }
        }
    }
}

struct HistoryPane: View {
    @Environment(BrowserStore.self) private var store
    @State private var query = ""
    private var library: Library { .shared }

    var body: some View {
        let entries = filtered
        VStack(alignment: .leading, spacing: 8) {
            LibraryHeader(title: "History") {
                Menu("Clear") {
                    Button("Last Hour") { library.clearHistory(since: Date().addingTimeInterval(-3600)) }
                    Button("Today") { library.clearHistory(since: Calendar.current.startOfDay(for: Date())) }
                    Button("All History", role: .destructive) { library.clearHistory() }
                }
                .menuStyle(.button)
                .fixedSize()
                .disabled(library.history.isEmpty)
            }
            LibrarySearch(text: $query)
            if entries.isEmpty {
                LibraryEmpty(symbol: "clock", text: query.isEmpty ? "Pages you visit show up here" : "No matches")
            } else {
                List {
                    ForEach(groups(entries), id: \.day) { group in
                        Section(group.day.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                            ForEach(group.entries) { entry in
                                LinkRow(url: entry.url, title: entry.title,
                                        detail: entry.date.formatted(date: .omitted, time: .shortened)) {
                                    store.open(entry.url)
                                } menu: {
                                    Button("Open in New Tab") { store.open(entry.url) }
                                    Button("Copy Link") { copy(entry.url) }
                                    Button(library.isBookmarked(entry.url) ? "Remove Bookmark" : "Add Bookmark") {
                                        library.toggleBookmark(url: entry.url, title: entry.title)
                                    }
                                    Divider()
                                    Button("Remove from History", role: .destructive) { library.remove(entry) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(14)
    }

    private var filtered: [HistoryEntry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let list = words.isEmpty ? library.history : library.history.filter { entry in
            let text = (entry.title + " " + entry.url.absoluteString).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        // ponytail: first 1500 rows; search reaches the rest.
        return Array(list.prefix(1500))
    }

    private func groups(_ entries: [HistoryEntry]) -> [(day: Date, entries: [HistoryEntry])] {
        let calendar = Calendar.current
        var result: [(day: Date, entries: [HistoryEntry])] = []
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            if result.last?.day == day { result[result.count - 1].entries.append(entry) } else { result.append((day, [entry])) }
        }
        return result
    }
}

struct BookmarksPane: View {
    @Environment(BrowserStore.self) private var store
    @State private var query = ""
    private var library: Library { .shared }

    var body: some View {
        let list = filtered
        let folders = Dictionary(grouping: list, by: \.folder).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        VStack(alignment: .leading, spacing: 8) {
            LibraryHeader(title: "Bookmarks") {
                Menu("Import") { ImportMenu() }.menuStyle(.button).fixedSize()
            }
            LibrarySearch(text: $query)
            if list.isEmpty {
                LibraryEmpty(symbol: "bookmark", text: query.isEmpty ? "Bookmark a page with ⇧⌘D, or import from another browser" : "No matches")
            } else {
                List {
                    ForEach(folders, id: \.key) { folder, items in
                        Section(folder.isEmpty ? String(localized: "Bookmarks") : folder) {
                            ForEach(items) { bookmark in
                                LinkRow(url: bookmark.url, title: bookmark.title, detail: nil) {
                                    store.open(bookmark.url)
                                } menu: {
                                    Button("Open in New Tab") { store.open(bookmark.url) }
                                    Button("Pin in Sidebar") {
                                        let tab = BrowserTab(url: bookmark.url, title: bookmark.title)
                                        store.activeSpace.pinnedTabs.append(tab)
                                        tab.pinnedURL = bookmark.url
                                    }
                                    Button("Copy Link") { copy(bookmark.url) }
                                    Divider()
                                    Button("Delete Bookmark", role: .destructive) { library.remove(bookmark) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(14)
    }

    private var filtered: [Bookmark] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return library.bookmarks }
        return library.bookmarks.filter { b in
            let text = (b.title + " " + b.url.absoluteString + " " + b.folder).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}

/// Tabs closed automatically after sitting unused (Settings › General › Archive tabs).
struct ArchivePane: View {
    @Environment(BrowserStore.self) private var store
    private var library: Library { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LibraryHeader(title: "Archived Tabs") {
                Button("Clear") { library.clearArchive() }.disabled(library.archived.isEmpty)
            }
            if library.archived.isEmpty {
                LibraryEmpty(symbol: "archivebox",
                             text: ArchiveAfter.current == .never ? "Turn on tab archiving in Settings › General to keep the sidebar tidy"
                                                                  : "Tabs you leave unused are archived here")
            } else {
                List(library.archived) { item in
                    LinkRow(url: item.url, title: item.title,
                            detail: "\(item.space) · \(item.date.formatted(.relative(presentation: .named)))") {
                        store.open(item.url)
                        library.remove(item)
                    } menu: {
                        Button("Restore Tab") { store.open(item.url); library.remove(item) }
                        Button("Copy Link") { copy(item.url) }
                        Divider()
                        Button("Remove", role: .destructive) { library.remove(item) }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(14)
    }
}

/// Which tabs hold a live page (and memory), with a way to let them go.
struct OpenPagesPane: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 3)) { _ in pages }
    }

    @ViewBuilder private var pages: some View {
        let memory = memorySamples()
        let loaded = store.spaces.flatMap { space in space.allTabs.filter(\.isLoaded).map { (space, $0) } }
        VStack(alignment: .leading, spacing: 8) {
            LibraryHeader(title: "Open Pages") {
                Button("Unload Background", systemImage: "moon.zzz") {
                    for (_, tab) in loaded where canUnload(tab) { tab.unload() }
                }
                .labelStyle(.iconOnly)
                .help("Unload Background")
                .disabled(!loaded.contains { canUnload($0.1) })
            }
            Text("RAM shows resident memory of the page process, which may be shared. GPU and network memory are not included.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            List(loaded, id: \.1.id) { space, tab in
                HStack(spacing: 8) {
                    TabIcon(tab: tab, space: space, size: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.displayTitle).lineLimit(1)
                        Text(status(tab, space)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        Text("RAM: " + (memory[tab.id] ?? "—"))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .help("Resident RAM of the WebKit process")
                    }
                    Spacer(minLength: 4)
                    Button("Unload") { tab.unload() }
                        .controlSize(.small)
                        .disabled(!canUnload(tab))
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .padding(14)
    }

    private func canUnload(_ tab: BrowserTab) -> Bool {
        tab.id != store.selectedTab?.id && tab.id != store.splitTab(in: store.activeSpace)?.id
            && !tab.keepsAlive && !tab.isPoppedOut
    }

    private func memorySamples() -> [UUID: String] {
        let tabs = store.spaces.flatMap(\.allTabs).filter(\.isLoaded)
        let processes = tabs.compactMap { tab in tab.contentProcessID.map { (tab.id, $0) } }
        let counts = Dictionary(grouping: processes, by: \.1)
        var samples: [Int32: UInt64] = [:]
        for pid in counts.keys { samples[pid] = BrowserTab.residentBytes(processID: pid) }
        return Dictionary(uniqueKeysWithValues: processes.map { id, pid in
            let value = samples[pid].map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .memory) } ?? "—"
            return (id, value + ((counts[pid]?.count ?? 0) > 1 ? " · " + String(localized: "Shared") : ""))
        })
    }

    private func status(_ tab: BrowserTab, _ space: Space) -> String {
        var parts = [space.name]
        if tab.id == store.selectedTab?.id { parts.append(String(localized: "On screen")) }
        if tab.isCapturing { parts.append(String(localized: "In a call")) }
        if tab.isPlayingMedia { parts.append(String(localized: "Playing")) }
        if tab.isMuted { parts.append(String(localized: "Muted")) }
        parts.append(String(localized: "Used \(tab.lastActive.formatted(.relative(presentation: .named)))"))
        return parts.joined(separator: " · ")
    }
}

/// File › Import submenu, shared with the Bookmarks pane.
struct ImportMenu: View {
    @Environment(BrowserStore.self) private var store: BrowserStore?
    var target: BrowserStore? = nil

    var body: some View {
        if let store = target ?? store {
            ForEach(Importers.Source.allCases.filter(\.isInstalled)) { source in
                Button(source.title) { store.importLibrary(from: source) }
            }
            Divider()
            Button("Passwords (CSV)…") { store.importPasswords() }
            Button("Zen Spaces and Tabs…") { store.importFromZen() }
        }
    }
}

// MARK: Pieces

private func copy(_ url: URL) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(url.absoluteString, forType: .string)
}

private struct LibraryHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.system(size: 14, weight: .semibold))
            Spacer()
            trailing.controlSize(.small)
        }
        .frame(height: 22)
    }
}

private struct LibrarySearch: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 8))
    }
}

private struct LibraryEmpty: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light))
            Text(text).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Favicon, title and host (or a detail line); click opens, right-click for more.
private struct LinkRow<Menu: View>: View {
    let url: URL
    let title: String
    let detail: String?
    let open: () -> Void
    @ViewBuilder let menu: Menu
    @State private var icon: NSImage?

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Group {
                    if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "globe").foregroundStyle(.secondary) }
                }
                .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.isEmpty ? url.host() ?? url.absoluteString : title).lineLimit(1)
                    Text(detail.map { "\(url.host() ?? "") · \($0)" } ?? url.host() ?? url.absoluteString)
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { menu }
        .help(url.absoluteString)
        .task(id: url.host()) { icon = await Favicons.icon(for: url, fetch: false) }
    }
}
