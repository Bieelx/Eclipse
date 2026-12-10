import SwiftUI
import WebKit

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, tabs, search, spaces, websites, privacy, passwords, passkeys, extensions, transfer
    var id: String { rawValue }
    var group: LocalizedStringKey {
        switch self {
        case .general, .appearance, .tabs, .search, .spaces: "Browser"
        case .websites, .privacy, .passwords, .passkeys, .extensions: "Web Browsing"
        case .transfer: "Your Data"
        }
    }
    static let groups: [[SettingsSection]] = [
        [.general, .appearance, .tabs, .search, .spaces],
        [.websites, .privacy, .passwords, .passkeys, .extensions],
        [.transfer]
    ]
    var title: LocalizedStringKey {
        switch self {
        case .transfer: "Transfer between Macs"
        case .tabs: "Tabs"
        case .search: "Search"
        case .general: "General"
        case .extensions: "Extensions"
        case .spaces: "Spaces"
        case .appearance: "Appearance"
        case .websites: "Websites"
        case .passwords: "Passwords"
        case .passkeys: "Passkeys"
        case .privacy: "Privacy & Security"
        }
    }
    var subtitle: LocalizedStringKey {
        switch self {
        case .transfer: "Your spaces and passwords, ready for another Mac."
        case .tabs: "Startup, memory and archived tabs."
        case .search: "Your search engine, suggestions and shortcuts."
        case .general: "Make Eclipse feel like home."
        case .extensions: "Your favorite tools, one click away."
        case .spaces: "A place for every part of your day."
        case .appearance: "A little more you, in every window."
        case .websites: "How pages behave, site by site."
        case .passwords: "Your logins, encrypted on this Mac."
        case .passkeys: "Sign in with Touch ID, no password needed."
        case .privacy: "Browse with more control and peace of mind."
        }
    }
    var symbol: String {
        switch self {
        case .transfer: "arrow.left.arrow.right"
        case .tabs: "square.on.square"
        case .search: "magnifyingglass"
        case .general: "gearshape"
        case .extensions: "puzzlepiece.extension"
        case .spaces: "square.stack.3d.up"
        case .appearance: "paintpalette"
        case .websites: "globe"
        case .passwords: "key"
        case .passkeys: "person.badge.key"
        case .privacy: "lock.shield"
        }
    }
    var color: Color {
        switch self {
        case .transfer: .mint
        case .tabs: .indigo
        case .search: .pink
        case .general: .blue
        case .extensions: .orange
        case .spaces: .indigo
        case .appearance: .pink
        case .websites: .teal
        case .passwords: .gray
        case .passkeys: .cyan
        case .privacy: .green
        }
    }
}

extension SettingsSection {
    /// The section's form, shared by the Settings window and the sidebar library.
    @ViewBuilder var content: some View {
        switch self {
        case .transfer: TransferSettingsView()
        case .tabs: TabSettingsView()
        case .search: SearchSettingsView()
        case .general: GeneralSettingsView()
        case .extensions: ExtensionsView()
        case .spaces: SpacesSettingsView()
        case .appearance: AppearanceSettingsView()
        case .websites: WebsitesSettingsView()
        case .passwords: PasswordsSettingsView()
        case .passkeys: PasskeysSettingsView()
        case .privacy: PrivacySettingsView()
        }
    }
}

struct SettingsView: View {
    @AppStorage("settings.tab") private var tab = "general"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var selected: SettingsSection { SettingsSection(rawValue: tab) ?? .general }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Eclipse").font(.title2.bold())
                    Text("Settings").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(SettingsSection.groups.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(SettingsSection.groups[index][0].group)
                                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 8).padding(.bottom, 4)
                                ForEach(SettingsSection.groups[index]) { section in
                                    Button { tab = section.rawValue } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: section.symbol)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(.white)
                                                .frame(width: 24, height: 24)
                                                .background(section.color.gradient, in: .rect(cornerRadius: 6))
                                            Text(section.title).fontWeight(selected == section ? .semibold : .regular)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(8)
                                        .contentShape(.rect(cornerRadius: 10))
                                        .background(selected == section ? Color.primary.opacity(0.08) : .clear,
                                                    in: .rect(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(selected == section ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                Spacer()
                Text("Eclipse").font(.caption).foregroundStyle(.tertiary).padding(.horizontal, 8)
            }
            .padding(16)
            .frame(width: 216)
            .background(.bar)
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Image(systemName: selected.symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(selected.color)
                        .frame(width: 36, height: 36)
                        .background(selected.color.opacity(0.12), in: .rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(selected.title).font(.title2.weight(.semibold))
                        Text(selected.subtitle).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider()
                selected.content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(selected)
            }
            .background(.background)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selected)
        .frame(minWidth: 860, idealWidth: 920, minHeight: 600, idealHeight: 660)
    }
}

// MARK: - Search and tabs

struct SearchSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @AppStorage(AddressInput.searchEngineKey) private var searchEngine = SearchEngine.google.rawValue
    @AppStorage(SearchSuggestions.key) private var searchSuggestions = true

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        Text("Search or type a URL").foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text("⌘T").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(16)
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    Text("Search, open a website or switch to a tab from one field.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 20).padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .background(Theme.windowGradient(for: store.activeSpace, dark: false).opacity(0.16),
                            in: .rect(cornerRadius: 12))
            }
            Section("Search") {
                Picker("Default search engine", selection: $searchEngine) {
                    ForEach(SearchEngine.allCases) { engine in
                        Text(engine.rawValue).tag(engine.rawValue)
                    }
                }
                Toggle("Show search suggestions", isOn: $searchSuggestions)
                Text("As you type, your text goes to Google (if it is your engine) or DuckDuckGo for suggestions. Never in private windows.")
                    .font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("Search shortcuts") {
                    ForEach(AddressInput.keywords, id: \.keyword) { entry in
                        LabeledContent(entry.name) { Text(verbatim: "\(entry.keyword) …").monospaced().foregroundStyle(.secondary) }
                    }
                }
                Text("Type a shortcut, a space and your search: “yt lo-fi” searches YouTube.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

        }
        .formStyle(.grouped)
    }
}

struct TabSettingsView: View {
    @AppStorage(BrowserStore.idleTimeoutKey) private var idleTimeout = 30
    @AppStorage(PopOutPlayer.autoKey) private var autoPictureInPicture = true
    @AppStorage(BrowserSettings.restoreTabsKey) private var restoreTabs = true
    @AppStorage(BrowserSettings.confirmQuitKey) private var confirmQuit = false
    @AppStorage(ArchiveAfter.key) private var archiveAfter = ArchiveAfter.never.rawValue

    var body: some View {
        Form {
            Section("Startup") {
                Picker("When Eclipse opens", selection: $restoreTabs) {
                    Text("Open tabs from last time").tag(true)
                    Text("Start with a new tab").tag(false)
                }
                Text("Spaces, Essentials, folders and pinned tabs are always kept.")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Ask before quitting with ⌘Q", isOn: $confirmQuit)
            }
            Section("Performance") {
                Picker("Idle tab unload timeout", selection: $idleTimeout) {
                    ForEach(IdleUnloadTimeout.allCases) { timeout in
                        Text(LocalizedStringKey(timeout.title)).tag(timeout.rawValue)
                    }
                }
                Text("Inactive tabs are automatically unloaded to save system memory. Audio, video, and active calls stay loaded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Archive") {
                Picker("Archive unused tabs", selection: $archiveAfter) {
                    ForEach(ArchiveAfter.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Text("Regular tabs you haven't opened for this long are closed and kept in Library › History › Archived. Pinned tabs and Essentials stay.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Picture in Picture") {
                Toggle("Pop out playing videos when switching tabs", isOn: $autoPictureInPicture)
            }

        }
        .formStyle(.grouped)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @AppStorage(BrowserLanguage.key) private var language = "system"
    @AppStorage(Downloads.askWhereToSaveKey) private var askWhereToSave = false
    @AppStorage(BrowserSettings.downloadFolderKey) private var downloadFolderPath = ""
    @AppStorage(BrowserSettings.webInspectorKey) private var webInspector = BrowserSettings.webInspector
    @State private var isDefaultBrowser = BrowserSettings.isDefaultBrowser
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            UpdateSettingsSection()
            Section("Default Browser") {
                LabeledContent {
                    if isDefaultBrowser {
                        Label("Eclipse is your default browser", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Make Default…") {
                            Task {
                                try? await BrowserSettings.makeDefaultBrowser()
                                isDefaultBrowser = BrowserSettings.isDefaultBrowser
                            }
                        }
                    }
                } label: {
                    Text("Open links from other apps in Eclipse")
                }
            }

            Section("Downloads") {
                LabeledContent("Save files to") {
                    HStack {
                        Label(BrowserSettings.downloadFolder.lastPathComponent, systemImage: "folder")
                            .help(BrowserSettings.downloadFolder.path)
                        Button("Change…") { chooseDownloadFolder() }
                    }
                }
                .disabled(askWhereToSave)
                .id(downloadFolderPath) // re-reads the folder after a change
                Toggle("Ask where to save each download", isOn: $askWhereToSave)
            }

            Section("Language") {
                Picker("Browser language", selection: Binding(
                    get: { language },
                    set: { language = $0; BrowserLanguage.apply($0) }
                )) {
                    Text("System Default").tag("system")
                    Text(verbatim: "Português (Brasil)").tag("pt-BR")
                    Text(verbatim: "English").tag("en")
                }
                Text("Quit and reopen Eclipse to apply the language to all windows and menus.")
                    .font(.footnote).foregroundStyle(.secondary)
            }


            Section("Import") {
                LabeledContent("Zen Browser") {
                    Button("Import Spaces and Tabs…") { store.importFromZen() }
                }
                LabeledContent("Bookmarks and history") {
                    Menu("Import From…") { ImportMenu(target: store) }.fixedSize()
                }
                Text("Adds Zen's Spaces, Essentials, folders, pinned and open tabs as new Spaces. Passwords, cookies, history and extensions are not imported.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Developer") {
                Toggle("Allow Web Inspector", isOn: $webInspector)
                Text("Press F12 or ⌥⌘I to open developer tools for the current page. This switch also allows inspection from Safari’s Develop menu.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: webInspector) { store.applyWebSettings() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { isDefaultBrowser = BrowserSettings.isDefaultBrowser }
        }
    }

    private func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = BrowserSettings.downloadFolder
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK, let url = panel.url { downloadFolderPath = url.path }
    }
}

// MARK: - Websites

struct WebsitesSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @AppStorage(SitePermissions.defaultKey(.camera)) private var camera = SiteDecision.ask.rawValue
    @AppStorage(SitePermissions.defaultKey(.microphone)) private var microphone = SiteDecision.ask.rawValue
    @AppStorage(BrowserSettings.javaScriptKey) private var javaScript = true
    @AppStorage(BrowserSettings.blockPopupsKey) private var blockPopups = true
    @AppStorage(BrowserSettings.autoplayKey) private var autoplay = Autoplay.allow.rawValue
    @AppStorage(BrowserSettings.defaultZoomKey) private var defaultZoom = 1.0
    @AppStorage(BrowserSettings.minimumFontSizeKey) private var minimumFontSize = 0.0

    private static let fontSizes: [Double] = [0, 9, 10, 11, 12, 14, 16, 18, 20, 24]

    var body: some View {
        Form {
            Section("Permissions") {
                decisionPicker("Camera", selection: $camera)
                decisionPicker("Microphone", selection: $microphone)
                Text("What sites get unless you choose otherwise from the lock icon next to the address. Location and notifications aren't supported yet.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Content") {
                Toggle("Allow JavaScript", isOn: $javaScript)
                Text("Many sites stop working without JavaScript. Turn it on or off for one site from the lock icon.")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Block pop-up windows", isOn: $blockPopups)
                Text("Pages can still open windows when you click a link or button.")
                    .font(.footnote).foregroundStyle(.secondary)
                Picker("Autoplay", selection: $autoplay) {
                    ForEach(Autoplay.allCases) { Text(LocalizedStringKey($0.title)).tag($0.rawValue) }
                }
                Text("Applies to tabs opened after the change.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Page Display") {
                Picker("Default zoom", selection: $defaultZoom) {
                    ForEach(SitePermissions.zoomSteps, id: \.self) { zoom in
                        Text(zoom, format: .percent.precision(.fractionLength(0))).tag(zoom)
                    }
                }
                Picker("Minimum font size", selection: $minimumFontSize) {
                    ForEach(Self.fontSizes, id: \.self) { size in
                        if size == 0 { Text("None").tag(size) } else { Text(verbatim: "\(Int(size)) pt").tag(size) }
                    }
                }
            }

            Section("Site Exceptions") {
                let exceptions = SitePermissions.shared.exceptions
                if exceptions.isEmpty {
                    Text("No site has its own settings yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(exceptions) { exception in
                    LabeledContent {
                        HStack {
                            Text(LocalizedStringKey(Self.describe(exception))).foregroundStyle(.secondary)
                            Button {
                                SitePermissions.shared.remove(exception)
                                store.applyWebSettings()
                            } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless)
                            .help("Use the default")
                        }
                    } label: {
                        Text(verbatim: exception.host)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: blockPopups) { store.applyWebSettings() }
        .onChange(of: autoplay) { store.applyWebSettings() }
        .onChange(of: defaultZoom) { store.applyWebSettings() }
        .onChange(of: minimumFontSize) { store.applyWebSettings() }
    }

    private func decisionPicker(_ title: LocalizedStringKey, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Ask").tag(SiteDecision.ask.rawValue)
            Text("Allow").tag(SiteDecision.allow.rawValue)
            Text("Block").tag(SiteDecision.deny.rawValue)
        }
    }

    private static func describe(_ exception: SitePermissions.Exception) -> String {
        let allowed = exception.value == "allow"
        return switch exception.kind {
        case .media(.camera): allowed ? "Camera: Allowed" : exception.value == "deny" ? "Camera: Blocked" : "Camera: Ask"
        case .media(.microphone): allowed ? "Microphone: Allowed" : exception.value == "deny" ? "Microphone: Blocked" : "Microphone: Ask"
        case .javaScript: allowed ? "JavaScript: Allowed" : "JavaScript: Blocked"
        case .zoom: "Zoom: \(exception.value)"
        case .notifications: allowed ? "Notifications: Allowed" : "Notifications: Blocked"
        }
    }
}

// MARK: - Appearance

struct AppearanceSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @AppStorage(AppearanceKey.roundness) private var roundness: Double = 1.0
    @AppStorage(AppearanceKey.transparency) private var transparency: Double = 0.5
    @AppStorage(AppearanceKey.material) private var material = SidebarMaterial.liquid
    @AppStorage(BrowserSettings.autoSiteThemesKey) private var autoSiteThemes = false
    @State private var themeUpdate: String?

    var body: some View {
        Form {
            Section("Sidebar") {
                // Two live previews to pick from, like System Settings' appearance picker.
                HStack(spacing: 12) {
                    ForEach(SidebarMaterial.allCases) { option in
                        Button { material = option } label: {
                            VStack(spacing: 6) {
                                GlassPreview(material: option, tint: 1 - transparency, space: store.activeSpace, roundness: roundness)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 100)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12 * roundness, style: .continuous)
                                            .strokeBorder(material == option ? Color.accentColor : .primary.opacity(0.12),
                                                          lineWidth: material == option ? 3 : 1)
                                    }
                                Text(option.title).font(.system(size: 12, weight: material == option ? .semibold : .regular))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(material == option ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)

                // Apple-style clear ↔ tinted slider (left: clearer, right: more Space colour).
                LabeledContent("Tint") {
                    Slider(value: Binding(get: { 1 - transparency }, set: { transparency = 1 - $0 }), in: 0...1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Image(systemName: "square.dashed").help("Clear")
                    } maximumValueLabel: {
                        Image(systemName: "square.fill").help("Tinted")
                    }
                }
            }
            Section("See-Through Websites") {
                Toggle("Use ready-made themes automatically", isOn: $autoSiteThemes)
                    .onChange(of: autoSiteThemes) { store.spaces.flatMap(\.allTabs).compactMap(\.webView).forEach { $0.reload() } }
                Text("YouTube, GitHub, Gemini and about 650 other sites get a see-through look made for them (Zen Internet themes). Turn it off for one site in its site settings.")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack {
                    Button("Update Themes") {
                        themeUpdate = String(localized: "Updating…")
                        Task {
                            do { themeUpdate = String(localized: "\(try await SiteThemes.update()) sites. Restart Eclipse to use them.") }
                            catch { themeUpdate = error.localizedDescription }
                        }
                    }
                    if let themeUpdate { Text(themeUpdate).font(.footnote).foregroundStyle(.secondary) }
                }
            }

            Section("Window") {
                LabeledContent("Corner Roundness") {
                    Slider(value: $roundness, in: 0.5...1.6) {
                        EmptyView()
                    } minimumValueLabel: {
                        Image(systemName: "square")
                    } maximumValueLabel: {
                        Image(systemName: "circle")
                    }
                }
                Button("Restore Defaults") {
                    roundness = 1
                    transparency = 0.5
                    material = .liquid
                }
                .disabled(roundness == 1 && transparency == 0.5 && material == .liquid)
            }
            Section {
                Text("Set each Space’s color and photo in Spaces.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Miniature window: a colourful "desktop" behind a sidebar drawn with the chosen material and tint.
struct GlassPreview: View {
    let material: SidebarMaterial
    let tint: Double
    let space: Space
    var roundness: Double = 1
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [.indigo, .blue, .teal, .green.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.pink.opacity(0.8)).frame(width: 60).offset(x: 20, y: 24)
            Circle().fill(.yellow.opacity(0.7)).frame(width: 36).offset(x: 54, y: -26)
            ZStack {
                SidebarBackdrop(material: material, blendingMode: .withinWindow).allowsHitTesting(false)
                Theme.windowGradient(for: space, dark: scheme == .dark)
                    .opacity(Theme.backdropTintOpacity(1 - tint, dark: scheme == .dark, space: space))
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 3) {
                        Circle().fill(.red)
                        Circle().fill(.yellow)
                        Circle().fill(.green)
                        Spacer(minLength: 0)
                        Image(systemName: "sidebar.left").foregroundStyle(.secondary)
                    }
                    .frame(height: 5)
                    Text(verbatim: "example.com")
                        .font(.system(size: 5)).lineLimit(1)
                        .padding(4).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.regularMaterial, in: .rect(cornerRadius: 4))
                    ForEach(0..<3) { i in
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 1).fill(.secondary).frame(width: 5, height: 5)
                            Capsule().fill(.secondary.opacity(0.5)).frame(height: 3)
                        }
                        .padding(3)
                        .background(.primary.opacity(i == 0 ? 0.10 : 0), in: .rect(cornerRadius: 3))
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: 66)
            RoundedRectangle(cornerRadius: 6 * roundness).fill(.background).padding(.leading, 70).padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12 * roundness, style: .continuous))
    }
}

// MARK: - Spaces

/// Arc-style Space management: list on the left, the selected Space's details on the right.
struct SpacesSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @State private var selection: UUID?
    @State private var confirmDelete = false

    var body: some View {
        let selected = store.spaces.first { $0.id == (selection ?? store.activeSpaceID) }
        HStack(spacing: 0) {
            List(selection: $selection) {
                    ForEach(store.spaces) { space in
                        HStack(spacing: 8) {
                            SpaceBadge(space: space, size: 22)
                            Text(space.name).lineLimit(1)
                        }
                        .tag(space.id)
                    }
                    .onMove { store.spaces.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 0) {
                    Button { store.addSpace(); selection = store.activeSpaceID } label: {
                        Image(systemName: "plus").frame(width: 24, height: 22)
                            .accessibilityLabel("New Space")
                    }
                    Button { confirmDelete = true } label: {
                        Image(systemName: "minus").frame(width: 24, height: 22)
                            .accessibilityLabel("Delete Space")
                    }
                    .disabled(store.spaces.count < 2)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 190)
            Divider()
            if let selected {
                SpaceDetailForm(space: selected).id(selected.id)
            }
        }
        .onAppear { selection = selection ?? store.activeSpaceID }
        .confirmationDialog("Delete “\(selected?.name ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Space", role: .destructive) {
                if let selected { store.delete(selected); selection = store.activeSpaceID }
            }
        } message: {
            Text("Its tabs, pins and website data (cookies, logins) are removed. This can't be undone.")
        }
    }
}

struct SpaceDetailForm: View {
    @Bindable var space: Space

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $space.name)
            }
            Section("Color") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), alignment: .leading, spacing: 8) {
                    swatch(nil)
                    ForEach(SpaceColorPreset.allCases) { swatch($0) }
                }
                .padding(.vertical, 2)
                ColorPicker("Custom", selection: Binding(
                    get: { space.color.map(Color.init(hex:)) ?? Color(hue: space.hue, saturation: 0.75, brightness: 0.75) },
                    set: { space.color = $0.toHex() }
                ), supportsOpacity: false)
            }
            Section("Photo") {
                HStack(spacing: 12) {
                    SpaceBadge(space: space, size: 44)
                    Button("Choose…") { choosePhoto() }
                    if space.avatar != nil {
                        Button("Remove", role: .destructive) { space.setAvatar(from: nil) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// nil = automatic (the Space's own hue).
    private func swatch(_ preset: SpaceColorPreset?) -> some View {
        let selected = preset.map { space.color?.uppercased() == $0.hex } ?? (space.color == nil)
        return Button {
            space.color = preset?.hex
        } label: {
            ZStack {
                if let preset {
                    Circle().fill(preset.color)
                } else {
                    Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center))
                }
                Circle().strokeBorder(.primary.opacity(selected ? 0.9 : 0.15), lineWidth: selected ? 2 : 0.5)
            }
            .frame(width: 22, height: 22)
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(LocalizedStringKey(preset?.rawValue ?? "Automatic"))
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { space.setAvatar(from: url) }
    }
}

// MARK: - Privacy & Security

struct PrivacySettingsView: View {
    @Environment(BrowserStore.self) private var store
    @AppStorage("settings.httpsOnly") private var httpsOnly = true
    @AppStorage(BrowserSettings.clearDataOnQuitKey) private var clearDataOnQuit = false
    @AppStorage(BrowserSettings.blockPopupsKey) private var blockPopups = true
    @AppStorage(BrowserSettings.cleanLinksKey) private var cleanLinks = true
    @AppStorage(BrowserSettings.preventCrossSiteTrackingKey) private var preventCrossSiteTracking = true
    @AppStorage(EncryptedDNS.providerKey) private var dnsProvider = EncryptedDNS.cloudflare.rawValue
    @AppStorage(EncryptedDNS.customURLKey) private var dnsCustomURL = ""
    @State private var dnsError: String?
    @State private var spaceToClearID: UUID?
    @State private var showClearConfirmation = false
    @State private var isClearing = false
    @State private var clearedSpaceName: String?

    var body: some View {
        Form {
            Section("Browsing Protection") {
                Toggle("HTTPS-Only Mode", isOn: $httpsOnly)
                Text("Automatically upgrades navigations to HTTPS and warns before loading an insecure HTTP page.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Toggle("Block Ads and Trackers", isOn: Binding(
                    get: { TrackerBlocker.shared.settings.enabled },
                    set: { newValue in
                        TrackerBlocker.shared.setEnabled(newValue, in: store)
                    }
                ))
                Button("Manage Protection…") { store.openLibrary(.protection) }
                    .buttonStyle(.link)

                Toggle("Remove Tracking from Links", isOn: $cleanLinks)
                Text("Strips utm_, fbclid, gclid and similar tags from links you click and copy.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Toggle("Prevent Cross-Site Tracking", isOn: $preventCrossSiteTracking)
                    .onChange(of: preventCrossSiteTracking) { store.applyWebSettings() }
                Text("WebKit limits cookies and deletes data from sites it classifies as trackers. Turn off if work sites that sign in through another service (Jira, Microsoft) keep signing you out.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Encrypted DNS") {
                Picker("Server", selection: $dnsProvider) {
                    ForEach(EncryptedDNS.allCases) { Text(LocalizedStringKey($0.title)).tag($0.rawValue) }
                }
                if dnsProvider == EncryptedDNS.custom.rawValue {
                    TextField("DoH URL", text: $dnsCustomURL, prompt: Text(verbatim: "https://dns.nextdns.io/…"))
                }
                HStack {
                    Button("Install Profile…") {
                        do {
                            try (EncryptedDNS(rawValue: dnsProvider) ?? .cloudflare).install(customURL: dnsCustomURL)
                            dnsError = nil
                        } catch {
                            dnsError = error.localizedDescription
                        }
                    }
                    Button("Manage Profiles…") { EncryptedDNS.openDeviceManagement() }
                }
                if let dnsError {
                    Text(dnsError).font(.footnote).foregroundStyle(.red)
                }
                Text("WebKit apps can't choose their own DNS, so Eclipse creates a DNS-over-HTTPS profile for macOS. Approve it in System Settings › General › Device Management; it then protects every app on this Mac. Remove it there to go back.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Website Data") {
                Picker("Space", selection: Binding(
                    get: { spaceToClearID ?? store.activeSpaceID },
                    set: { spaceToClearID = $0 }
                )) {
                    ForEach(store.spaces) { space in
                        Text(space.name).tag(space.id)
                    }
                }

                HStack {
                    Button(role: .destructive) {
                        showClearConfirmation = true
                    } label: {
                        if isClearing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Clear Website Data…")
                        }
                    }
                    .disabled(isClearing)

                    if let clearedSpaceName {
                        Spacer()
                        Text("Cleared data for \(clearedSpaceName)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .confirmationDialog(
                    "Clear Website Data?",
                    isPresented: $showClearConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Clear All Data", role: .destructive) {
                        clearDataForCurrentSpace()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This clears cookies, cache, and offline data for “\(targetSpace.name)”. You may be signed out of accounts in this Space.")
                }

                Toggle("Clear website data when quitting", isOn: $clearDataOnQuit)
                Text("Every Space starts fresh next time: you will be signed out of all sites.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Security Overview") {
                LabeledContent("Popup Windows") { Text(LocalizedStringKey(blockPopups ? "Need a user click to open" : "Allowed")) }
                LabeledContent("Downloads Quarantine") { Text("Verified with macOS Gatekeeper") }
                LabeledContent("Per-Space Isolation") { Text("Separate cookies and logins") }
            }
        }
        .formStyle(.grouped)
    }

    private var targetSpace: Space {
        store.spaces.first { $0.id == (spaceToClearID ?? store.activeSpaceID) } ?? store.activeSpace
    }

    private func clearDataForCurrentSpace() {
        let space = targetSpace
        isClearing = true
        Task {
            let dataStore = WKWebsiteDataStore(forIdentifier: space.id)
            let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
            await dataStore.removeData(ofTypes: allTypes, modifiedSince: .distantPast)
            SessionCookies.forget(space.id)
            await MainActor.run {
                isClearing = false
                clearedSpaceName = space.name
            }
        }
    }
}
