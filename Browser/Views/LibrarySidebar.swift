import QuickLookThumbnailing
import SwiftUI

/// The sidebar's library: a rail of sections slides in from the left and the section's content takes
/// the tab list's place, until the rail's exit button brings the tabs back.
enum LibrarySection: String, CaseIterable, Identifiable {
    case spaces, history, bookmarks, pages, downloads, protection, media, extensions, removed, settings

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .spaces: "Spaces"
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .pages: "Open Pages"
        case .protection: "Protection"
        case .downloads: "Downloads"
        case .media: "Media"
        case .extensions: "Extensions"
        case .removed: "Removed"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .spaces: "square.stack.3d.up"
        case .history: "clock"
        case .bookmarks: "bookmark"
        case .pages: "memorychip"
        case .protection: "shield.lefthalf.filled"
        case .downloads: "arrow.down.circle"
        case .media: "photo.on.rectangle"
        case .extensions: "puzzlepiece.extension"
        case .removed: "eye.slash"
        case .settings: "gearshape"
        }
    }

    static let railWidth: CGFloat = 68

    /// Sidebar width while this section is open: forms need more room than lists.
    func sidebarWidth(normal: CGFloat) -> CGFloat {
        Self.railWidth + (self == .settings || self == .protection ? max(normal, 420) : max(normal, 300))
    }
}

struct LibrarySidebar: View {
    let section: LibrarySection
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            LibraryRail(section: section)
            Group {
                switch section {
                case .spaces: SpacesPane()
                case .history: HistorySection()
                case .bookmarks: BookmarksPane()
                case .pages: OpenPagesPane()
                case .protection: ProtectionPane()
                case .downloads: DownloadsPopover(embedded: true).padding(-8)
                case .media: MediaPane()
                case .extensions: ExtensionsPane()
                case .removed: RemovedPane()
                case .settings: SettingsPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(section)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
        }
        .font(.system(size: 13))
        .animation(reduceMotion ? Theme.fade : Theme.motion, value: section)
    }
}

/// Section icons stay in place, with a persistent return control aligned to the pane header.
private struct LibraryRail: View {
    let section: LibrarySection
    @Environment(BrowserStore.self) private var store
    @Namespace private var plate

    var body: some View {
        VStack(spacing: 4) {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(LibrarySection.allCases) { item in
                        RailButton(title: item.title, symbol: item.symbol, selected: section == item, namespace: plate) {
                            store.library = item
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: LibrarySection.railWidth)
    }
}

/// Icon over a small label, on a lifted plate when selected.
private struct RailButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let selected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 17))
                    .symbolVariant(selected ? .fill : .none)
                    .frame(height: 22)
                Text(title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(selected ? .primary : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background {
                if selected {
                    RowPlate(selected: true, hovering: false).matchedGeometryEffect(id: "plate", in: namespace)
                } else {
                    RowPlate(selected: false, hovering: hovering)
                }
            }
            .contentShape(.rect(cornerRadius: Theme.rowRadius))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Pane title with an optional back button and trailing control, shared by every section.
struct PaneHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    var back: (() -> Void)? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            if let back {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Spacer()
            trailing.controlSize(.small)
        }
        .frame(height: 34)
        .padding(.horizontal, 8)
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: LocalizedStringKey, back: (() -> Void)? = nil) {
        self.init(title: title, back: back) { EmptyView() }
    }
}

private struct EmptyPane: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light))
            Text(text).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Plain row with a hover plate, the library's list item.
private struct LibraryRow<Content: View>: View {
    var selected = false
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { content }
                .padding(.horizontal, 8)
                .frame(minHeight: Theme.rowHeight + 6)
                .background { RowPlate(selected: selected, hovering: hovering) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Spaces

private struct SpacesPane: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing: Space?
    @State private var deleting: Space?

    var body: some View {
        if let editing {
            VStack(spacing: 4) {
                PaneHeader(title: LocalizedStringKey(editing.name)) { withAnimation(Theme.motion) { self.editing = nil } }
                SpaceDetailForm(space: editing).scrollContentBackground(.hidden)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                PaneHeader(title: "Spaces")
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(store.spaces) { space in
                            let active = space.id == store.activeSpaceID
                            LibraryRow(selected: active, action: { store.switchSpace(to: space) }) {
                                SpaceBadge(space: space, size: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(space.name).lineLimit(1)
                                    Text("\(space.allTabs.count) tabs").font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Button { withAnimation(Theme.motion) { editing = space } } label: {
                                    Image(systemName: "slider.horizontal.3").frame(width: 24, height: 24).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("Edit Space")
                                .accessibilityLabel("Edit Space")
                            }
                            .contextMenu {
                                Button("Edit Space") { withAnimation(Theme.motion) { editing = space } }
                                Button("Delete Space…", role: .destructive) { deleting = space }
                                    .disabled(store.spaces.count < 2)
                            }
                        }
                        LibraryRow(action: { store.addSpace() }) {
                            Image(systemName: "plus").frame(width: 26)
                            Text("New Space")
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete Space", role: .destructive) { if let deleting { store.delete(deleting) } }
            } message: {
                Text("Its tabs, pins and website data (cookies, logins) are removed. This can't be undone.")
            }
        }
    }
}

// MARK: Extensions

/// The sidebar's narrow take on the Extensions window: one row per extension with its switch,
/// details (permissions, WebKit's issues, remove) one level in, like Spaces.
private struct ExtensionsPane: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var openID: String?
    @State private var removing: InstalledExtension?

    var body: some View {
        let manager = ExtensionManager.shared
        if let item = manager.extensions.first(where: { $0.id == openID }) {
            VStack(alignment: .leading, spacing: 4) {
                PaneHeader(title: LocalizedStringKey(item.name)) { withAnimation(Theme.motion) { openID = nil } }
                Form {
                    Section {
                        Toggle("Enabled", isOn: enabled(item))
                        if item.context?.optionsPageURL != nil {
                            Button("Options…") { manager.openOptions(item) }
                        }
                    } footer: {
                        Text(subtitle(item))
                    }
                    if let context = item.context {
                        Section("Permissions") {
                            let permissions = context.currentPermissions.map(\.rawValue).sorted()
                            let sites = context.currentPermissionMatchPatterns.map(\.string).sorted()
                            Text(permissions.isEmpty ? String(localized: "No API permissions") : permissions.joined(separator: ", "))
                            Text(sites.isEmpty ? String(localized: "No site access") : String(localized: "Sites: ") + sites.joined(separator: ", "))
                        }
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if ExtensionManager.needsBlockingWebRequest(item.webExtension?.manifest ?? [:]) || !item.errors.isEmpty {
                        Section("Issues reported by WebKit: \(item.errors.count)") {
                            if ExtensionManager.needsBlockingWebRequest(item.webExtension?.manifest ?? [:]) {
                                Text("Needs blocking webRequest, which WebKit doesn’t support: it can’t block content here.")
                            }
                            ForEach(item.errors, id: \.self) { Text($0).lineLimit(4) }
                        }
                        .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                    }
                    Section {
                        Button("Remove", role: .destructive) { removing = item }
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            .confirmationDialog("Remove “\(removing?.name ?? "")”?",
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let removing { Task { await manager.remove(removing) } }
                    withAnimation(Theme.motion) { openID = nil }
                }
            } message: {
                Text("Its files and stored data are deleted.")
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                PaneHeader(title: "Extensions") {
                    if manager.busy != nil { ProgressView().controlSize(.small) }
                }
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(manager.extensions) { item in
                            LibraryRow(action: { withAnimation(Theme.motion) { openID = item.id } }) {
                                Image(nsImage: item.webExtension?.icon(for: CGSize(width: 26, height: 26))
                                      ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)!)
                                    .resizable().scaledToFit().frame(width: 26, height: 26)
                                    .opacity(item.record.enabled ? 1 : 0.45)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name).lineLimit(1)
                                    Text(item.webExtension?.displayVersion ?? item.record.source.label)
                                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if !item.errors.isEmpty {
                                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                                        .foregroundStyle(.orange)
                                        .help("Issues reported by WebKit: \(item.errors.count)")
                                }
                                Toggle("Enabled", isOn: enabled(item)).toggleStyle(.switch).labelsHidden().controlSize(.mini)
                            }
                            .contextMenu {
                                if item.context?.optionsPageURL != nil { Button("Options…") { manager.openOptions(item) } }
                                Button("Remove…", role: .destructive) { removing = item }
                            }
                        }
                        LibraryRow(action: { manager.askForStoreLink() }) {
                            Image(systemName: "plus").frame(width: 26)
                            Text("Install from Store…")
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.secondary)
                        LibraryRow(action: { manager.chooseFileToInstall() }) {
                            Image(systemName: "folder").frame(width: 26)
                            Text("Install from File…")
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.secondary)
                    }
                    .disabled(manager.busy != nil)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            .confirmationDialog("Remove “\(removing?.name ?? "")”?",
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button("Remove", role: .destructive) { if let removing { Task { await manager.remove(removing) } } }
            } message: {
                Text("Its files and stored data are deleted.")
            }
        }
    }

    private func enabled(_ item: InstalledExtension) -> Binding<Bool> {
        Binding(get: { item.record.enabled }, set: { on in Task { await ExtensionManager.shared.setEnabled(item, on) } })
    }

    private func subtitle(_ item: InstalledExtension) -> String {
        [item.webExtension?.displayVersion ?? item.webExtension?.version, item.record.source.label,
         item.webExtension.map { "Manifest v\(Int($0.manifestVersion))" }].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: Media

/// Screenshots and screen recordings macOS saved, newest first, read from wherever
/// Screenshot.app is set to save them. Drag one onto a page to upload it.
enum Screenshots {
    nonisolated static var folder: URL {
        let saved = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
        return saved.map { URL(filePath: ($0 as NSString).expandingTildeInPath) } ?? .desktopDirectory
    }

    // ponytail: scans one folder; a Spotlight query (kMDItemIsScreenCapture) if users move shots around.
    nonisolated static func recent(limit: Int = 40) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                  options: .skipsHiddenFiles)) ?? []
        let date = { (url: URL) in (try? url.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast }
        return Array(files.filter(isScreenCapture).sorted { date($0) > date($1) }.prefix(limit))
    }

    /// macOS tags its captures with this attribute in every language, unlike their file names.
    nonisolated static func isScreenCapture(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }
}

private struct MediaPane: View {
    @State private var files: [URL]?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PaneHeader(title: "Screenshots") {
                Button("Show in Finder") { NSWorkspace.shared.open(Screenshots.folder) }
            }
            if let files, files.isEmpty {
                EmptyPane(symbol: "camera.viewfinder", text: "Screenshots you take with ⇧⌘4 show up here")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(files ?? [], id: \.self) { MediaTile(url: $0) { reload() } }
                    }
                    .padding(4)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .task { reload() }
    }

    private func reload() {
        Task { files = await Task.detached { Screenshots.recent() }.value }
    }
}

private struct MediaTile: View {
    let url: URL
    let onTrash: () -> Void
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            ZStack {
                Rectangle().fill(.primary.opacity(0.06))
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFill().transition(.opacity)
                }
            }
            .frame(height: 76)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.primary.opacity(hovering ? 0.35 : 0.08), lineWidth: hovering ? 1.5 : 0.75)
            }
            .scaleEffect(hovering ? 1.03 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help(url.lastPathComponent)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
            Divider()
            Button("Move to Trash") {
                try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
                onTrash()
            }
        }
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 220, height: 152),
                                                       scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                       representationTypes: .thumbnail)
            let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            withAnimation(Theme.fade) { thumbnail = image }
        }
    }
}

// MARK: Removed elements

private struct RemovedPane: View {
    var body: some View {
        let hosts = ElementZapper.shared.rules.keys.sorted()
        VStack(alignment: .leading, spacing: 6) {
            PaneHeader(title: "Removed Elements")
            if hosts.isEmpty {
                EmptyPane(symbol: "eye.slash", text: "Hide parts of a page with Tab › Remove Elements (⌥⌘E)")
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(hosts, id: \.self) { RemovedRow(host: $0) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}

private struct RemovedRow: View {
    let host: String
    @Environment(BrowserStore.self) private var store
    @State private var icon: NSImage?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "globe").foregroundStyle(.secondary) }
            }
            .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(host).lineLimit(1).truncationMode(.middle)
                Text("\(ElementZapper.shared.count(for: host)) hidden").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Restore") { withAnimation(.snappy(duration: 0.2)) { ElementZapper.shared.restore(host: host, store: store) } }
                .controlSize(.small)
                .opacity(hovering ? 1 : 0.6)
                .help("Show everything removed on this site again")
        }
        .padding(.horizontal, 8)
        .frame(minHeight: Theme.rowHeight + 6)
        .background { RowPlate(selected: false, hovering: hovering) }
        .onHover { hovering = $0 }
        .task { icon = await Favicons.icon(for: URL(string: "https://\(host)")) }
    }
}

// MARK: Settings

/// Settings without a separate window: the sections as rows, each opening its form in place.
/// Spaces are edited in the library's own Spaces section.
private struct SettingsPane: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settings.sidebarTab") private var open = ""

    var body: some View {
        if let section = SettingsSection(rawValue: open) {
            VStack(spacing: 4) {
                PaneHeader(title: section.title) { withAnimation(Theme.motion) { open = "" } }
                section.content.scrollContentBackground(.hidden)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                PaneHeader(title: "Settings")
                ScrollView {
                    VStack(spacing: 2) {
                        // Spaces and Extensions have their own rail tabs.
                        ForEach(SettingsSection.groups.indices, id: \.self) { index in
                            Text(SettingsSection.groups[index][0].group)
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).padding(.top, index == 0 ? 8 : 20).padding(.bottom, 6)
                            ForEach(SettingsSection.groups[index].filter { $0 != .spaces && $0 != .extensions }) { section in
                                LibraryRow(action: { withAnimation(Theme.motion) { open = section.rawValue } }) {
                                    Image(systemName: section.symbol)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(section.color)
                                        .frame(width: 26, height: 26)
                                        .background(section.color.opacity(0.14), in: .rect(cornerRadius: 7))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(section.title)
                                        Text(section.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
        }
    }
}
