import SwiftUI
import WebKit

struct SettingsView: View {
    @Environment(BrowserStore.self) private var store
    /// Reopens on the last tab used.
    @AppStorage("settings.tab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsView()
                .environment(store)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag("general")
            SpacesSettingsView()
                .environment(store)
                .tabItem {
                    Label("Spaces", systemImage: "square.stack")
                }
                .tag("spaces")
            AppearanceSettingsView()
                .environment(store)
                .tabItem {
                    Label("Appearance", systemImage: "paintbrush")
                }
                .tag("appearance")
            PrivacySettingsView()
                .environment(store)
                .tabItem {
                    Label("Privacy & Security", systemImage: "lock.shield")
                }
                .tag("privacy")
        }
        .frame(width: 600, height: 470)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage(AddressInput.searchEngineKey) private var searchEngine = SearchEngine.google.rawValue
    @AppStorage(BrowserStore.idleTimeoutKey) private var idleTimeout = 30

    var body: some View {
        Form {
            Section("Search") {
                Picker("Default search engine", selection: $searchEngine) {
                    ForEach(SearchEngine.allCases) { engine in
                        Text(engine.rawValue).tag(engine.rawValue)
                    }
                }
            }

            Section("Performance") {
                Picker("Idle tab unload timeout", selection: $idleTimeout) {
                    ForEach(IdleUnloadTimeout.allCases) { timeout in
                        Text(timeout.title).tag(timeout.rawValue)
                    }
                }
                Text("Inactive tabs are automatically unloaded to save system memory. Audio, video, and active calls stay loaded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Extensions") {
                LabeledContent("Chrome and Firefox extensions") {
                    Button("Manage…") { openWindow(id: ExtensionsView.windowID) }
                }
            }

            Section("Import") {
                LabeledContent("Zen Browser") {
                    Button("Import Spaces and Tabs…") { store.importFromZen() }
                }
                Text("Adds Zen's Spaces, Essentials, folders, pinned and open tabs as new Spaces. Passwords, cookies, history and extensions are not imported.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Appearance

struct AppearanceSettingsView: View {
    @AppStorage(AppearanceKey.roundness) private var roundness: Double = 1.0
    @AppStorage(AppearanceKey.transparency) private var transparency: Double = 0.5

    var body: some View {
        Form {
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
                LabeledContent("Transparency") {
                    Slider(value: $transparency, in: 0...1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Image(systemName: "circle.fill")
                    } maximumValueLabel: {
                        Image(systemName: "circle.dotted")
                    }
                }
                Button("Restore Defaults") {
                    roundness = 1
                    transparency = 0.5
                }
                .disabled(roundness == 1 && transparency == 0.5)
            }
            Section {
                Text("Each Space's colour and photo are set in the Spaces tab.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
                    }
                    Button { confirmDelete = true } label: {
                        Image(systemName: "minus").frame(width: 24, height: 22)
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
        .help(preset?.rawValue ?? "Automatic")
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var passkeys = BrowserPasskeys()
    @AppStorage("settings.httpsOnly") private var httpsOnly = true
    @AppStorage("settings.blockTrackers") private var blockTrackers = true
    @AppStorage("settings.askWhereToSaveDownloads") private var askWhereToSave = false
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

                Toggle("Block Trackers", isOn: Binding(
                    get: { blockTrackers },
                    set: { newValue in
                        blockTrackers = newValue
                        TrackerBlocker.shared.setEnabled(newValue, in: store)
                    }
                ))
                Text("Blocks known third-party tracking, pixel, and analytics domains across web pages.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Downloads") {
                Toggle("Ask where to save each download", isOn: $askWhereToSave)
                Text("When disabled, files are saved directly into your ~/Downloads folder.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Passkeys") {
                LabeledContent("Saved Passkeys", value: passkeys.status)
                Text(passkeys.explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if passkeys.canRequestAccess || passkeys.isRequesting {
                    Button(passkeys.isRequesting ? "Requesting Access…" : "Allow Passkey Access…") {
                        passkeys.requestAccess()
                    }
                    .disabled(passkeys.isRequesting)
                }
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
            }

            Section("Security Overview") {
                LabeledContent("Popup Windows", value: "Need a user click to open")
                LabeledContent("Downloads Quarantine", value: "Verified with macOS Gatekeeper")
                LabeledContent("Per-Space Isolation", value: "Separate cookies and logins")
            }
        }
        .formStyle(.grouped)
        .onAppear { passkeys.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { passkeys.refresh() }
        }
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
            await MainActor.run {
                isClearing = false
                clearedSpaceName = space.name
            }
        }
    }
}
