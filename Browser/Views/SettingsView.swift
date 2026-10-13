import SwiftUI
import WebKit

struct SettingsView: View {
    @Environment(BrowserStore.self) private var store

    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
            AppearanceSettingsView()
                .environment(store)
                .tabItem {
                    Label("Appearance", systemImage: "paintbrush")
                }
            PrivacySettingsView()
                .environment(store)
                .tabItem {
                    Label("Privacy & Security", systemImage: "lock.shield")
                }
        }
        .frame(width: 520, height: 440)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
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
        }
        .formStyle(.grouped)
    }
}

// MARK: - Appearance

struct AppearanceSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @State private var selectedSpaceID: UUID?
    @AppStorage(AppearanceKey.roundness) private var roundness: Double = 1.0
    @AppStorage(AppearanceKey.transparency) private var transparency: Double = 0.5

    var body: some View {
        Form {
            Section("Space Colors") {
                if !store.spaces.isEmpty {
                    Picker("Space", selection: Binding(
                        get: { selectedSpaceID ?? store.activeSpaceID },
                        set: { selectedSpaceID = $0 }
                    )) {
                        ForEach(store.spaces) { space in
                            Text(space.name).tag(space.id)
                        }
                    }

                    if let space = currentSpace {
                        TextField("Space Name", text: Binding(
                            get: { space.name },
                            set: { space.name = $0; store.save() }
                        ))

                        HStack(spacing: 8) {
                            Text("Palette")
                            Spacer()
                            ForEach(SpaceColorPreset.allCases) { preset in
                                Button {
                                    space.color = preset.hex
                                    store.save()
                                } label: {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 18, height: 18)
                                        .overlay {
                                            if space.color?.uppercased() == preset.hex.uppercased() {
                                                Circle()
                                                    .strokeBorder(.white, lineWidth: 2)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                                .help(preset.rawValue)
                            }
                        }

                        ColorPicker("Custom Color", selection: Binding(
                            get: {
                                if let hex = space.color {
                                    return Color(hex: hex)
                                }
                                return Color(hue: space.hue, saturation: 0.75, brightness: 0.75)
                            },
                            set: { newColor in
                                space.color = newColor.toHex()
                                store.save()
                            }
                        ), supportsOpacity: false)
                    }
                }
            }

            Section("Window Appearance") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Corner Roundness")
                        Spacer()
                        Text("\(String(format: "%.1f", roundness))x")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $roundness, in: 0.5...1.6, step: 0.05)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Window Transparency")
                        Spacer()
                        Text("\(Int(transparency * 100))%")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $transparency, in: 0.0...1.0, step: 0.05)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var currentSpace: Space? {
        store.spaces.first { $0.id == (selectedSpaceID ?? store.activeSpaceID) }
    }
}

// MARK: - Privacy & Security

struct PrivacySettingsView: View {
    @Environment(BrowserStore.self) private var store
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
