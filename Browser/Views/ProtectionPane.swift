import SwiftUI

/// The library's Protection pane, laid out like a System Settings page: a status header with the
/// main switch, the current site, the lists, then allowed sites and advanced tools.
/// Changes never reload a page by themselves (a live call would drop); the site row offers a reload.
struct ProtectionPane: View {
    @Environment(BrowserStore.self) private var store
    @State private var exception = ""
    @State private var customDomains = ""
    @State private var showingCustom = false
    /// Host whose switch changed since its page loaded, so the reload offer appears only when useful.
    @State private var changedHost: String?
    private var blocker: TrackerBlocker { .shared }
    private var host: String? { SitePermissions.host(of: store.selectedTab?.url) }
    private var on: Bool { blocker.settings.enabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PaneHeader(title: "Protection") {
                if blocker.isWorking { ProgressView().controlSize(.small) }
            }
            Form {
                Section { status }
                site
                filters
                updates
                allowed
                advanced
                Section {
                    Text("Filtering happens on this Mac. List updates come from GitHub and never include the sites you visit.")
                    Link("Filter Sources and Compatibility", destination: URL(string: "https://github.com/bnema/ublock-webkit-filters")!)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .onAppear { customDomains = blocker.settings.customDomains.joined(separator: "\n") }
        .onChange(of: store.selectedTab?.id) { changedHost = nil }
    }

    // MARK: Sections

    private var status: some View {
        HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.shield.fill" : "shield.slash")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 42, height: 42)
                .background(on ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(.quaternary),
                            in: .rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(on ? "Ads and Trackers Blocked" : "Protection Is Off")
                    .font(.system(size: 13, weight: .semibold))
                Group {
                    if let error = blocker.errorMessage {
                        Text(error).foregroundStyle(.red)
                    } else if blocker.isWorking {
                        Text("Preparing protection…")
                    } else if on {
                        Text("\(blocker.activeRuleCount.formatted()) rules active")
                    } else {
                        Text("Pages load ads and trackers.")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(3)
            }
            Spacer(minLength: 8)
            Toggle("Block Ads and Trackers", isOn: Binding(get: { on }, set: { blocker.setEnabled($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.vertical, 4)
        .animation(Theme.motion, value: on)
    }

    @ViewBuilder private var site: some View {
        if let host, let tab = store.selectedTab {
            let protected = !BlockingRules.matches(host, domains: blocker.settings.disabledSites)
            Section {
                HStack(spacing: 10) {
                    TabIcon(tab: tab, space: store.activeSpace, size: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(host).lineLimit(1).truncationMode(.middle)
                        Text(on && protected ? "Protected" : on ? "Allowed: ads are shown" : "Protection is off")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle("Protect this website", isOn: Binding(
                        get: { protected },
                        set: { enabled in
                            changedHost = host
                            Task { await blocker.setSite(host, enabled: enabled) }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!on || blocker.isWorking)
                }
                if changedHost == host {
                    Button {
                        tab.webView?.reload()
                        changedHost = nil
                    } label: {
                        Label("Reload Page to Apply", systemImage: "arrow.clockwise")
                    }
                    .disabled(blocker.isWorking || !tab.isLoaded || tab.isCapturing || tab.isPoppedOut)
                    .transition(.opacity)
                }
            } header: {
                Text("This Website")
            }
            .animation(Theme.motion, value: changedHost)
        }
    }

    private var filters: some View {
        Section {
            ForEach(BlockingFilter.allCases) { filter in
                Toggle(isOn: Binding(get: { blocker.isOn(filter) }, set: { blocker.setFilter(filter, enabled: $0) })) {
                    SettingLabel(symbol: symbol(filter), color: color(filter), title: Text(filter.title),
                                 caption: blocker.isReady ? Text("\(detail(filter)) · \(blocker.counts[filter.rawValue, default: 0].formatted()) rules")
                                    : Text(detail(filter)))
                }
            }
            Toggle(isOn: Binding(get: { blocker.settings.hideCosmetic },
                                 set: { enabled in Task { await blocker.setCosmetic(enabled) } })) {
                SettingLabel(symbol: "rectangle.dashed", color: .gray, title: Text("Hide Empty Ad Spaces"),
                             caption: Text("Removes the gaps blocked ads leave behind."))
            }
        } header: {
            Text("Filter Lists")
        }
        .disabled(!on || blocker.isWorking)
    }

    private var updates: some View {
        Section {
            Toggle(isOn: Binding(get: { blocker.settings.automaticUpdates }, set: { blocker.setAutomaticUpdates($0) })) {
                SettingLabel(symbol: "arrow.triangle.2.circlepath", color: .blue, title: Text("Update Automatically"),
                             caption: blocker.updatedAt.map { Text("Version \(blocker.version) · \($0.formatted(.relative(presentation: .named)))") }
                                ?? Text("Version \(blocker.version) · Included with Eclipse"))
            }
            Button("Check for Updates Now") { Task { await blocker.updateLists() } }
                .disabled(blocker.isWorking)
        }
    }

    private var allowed: some View {
        Section {
            ForEach(blocker.settings.disabledSites, id: \.self) { site in
                HStack {
                    Text(site).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { Task { await blocker.setSite(site, enabled: true) } } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove Exception")
                    .accessibilityLabel(Text("Remove exception for \(site)"))
                    .disabled(blocker.isWorking)
                }
            }
            HStack {
                TextField("Add a Website", text: $exception, prompt: Text("Add a website, e.g. example.com").foregroundStyle(.tertiary))
                    .lineLimit(1)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .textFieldStyle(.plain)
                    .onSubmit(addException)
                Button(action: addException) { Image(systemName: "plus.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .help("Add")
                    .accessibilityLabel("Add")
                    .disabled(exception.trimmingCharacters(in: .whitespaces).isEmpty || blocker.isWorking)
            }
        } header: {
            Text("Allowed Websites")
        } footer: {
            Text("Ads and trackers are not blocked on these sites or their subdomains.")
        }
    }

    private var advanced: some View {
        Section {
            DisclosureGroup(isExpanded: $showingCustom) {
                TextEditor(text: $customDomains)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 90)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Blocked Domains")
                HStack {
                    Text("One domain per line, subdomains included.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save") { Task { await blocker.saveCustomDomains(customDomains) } }
                        .disabled(blocker.isWorking || customDomains == blocker.settings.customDomains.joined(separator: "\n"))
                }
            } label: {
                SettingLabel(symbol: "hand.raised.fill", color: .red, title: Text("Blocked Domains"),
                             caption: Text("\(blocker.settings.customDomains.count) domains"))
            }
            if let tab = store.selectedTab, host != nil {
                Button {
                    store.library = nil
                    ElementZapper.shared.toggle(tab, store: store)
                } label: {
                    SettingLabel(symbol: "cursorarrow.rays", color: .purple, title: Text("Hide an Element on This Page…"))
                }
                .buttonStyle(.plain)
                .disabled(!tab.isLoaded || tab.isPoppedOut)
            }
            Button { store.openLibrary(.removed) } label: {
                SettingLabel(symbol: "eye.slash.fill", color: .indigo, title: Text("Hidden Elements"),
                             caption: Text("Kept even when protection is off."))
            }
            .buttonStyle(.plain)
        } header: {
            Text("Advanced")
        }
    }

    // MARK: Helpers

    private func symbol(_ filter: BlockingFilter) -> String {
        switch filter {
        case .ads: "megaphone.fill"
        case .trackers: "eye.trianglebadge.exclamationmark.fill"
        case .ublock: "play.rectangle.fill"
        }
    }

    private func color(_ filter: BlockingFilter) -> Color {
        switch filter {
        case .ads: .orange
        case .trackers: .teal
        case .ublock: .red
        }
    }

    private func detail(_ filter: BlockingFilter) -> String {
        switch filter {
        case .ads: String(localized: "Ads")
        case .trackers: String(localized: "Trackers")
        case .ublock: String(localized: "YouTube, malware, annoyances")
        }
    }

    private func addException() {
        guard !blocker.isWorking else { return }
        let input = exception
        Task {
            await blocker.setSite(input, enabled: false)
            if blocker.errorMessage == nil { exception = "" }
        }
    }
}

/// System Settings–style row label: a white symbol on a small coloured tile, a title and an optional caption.
private struct SettingLabel: View {
    let symbol: String
    let color: Color
    let title: Text
    var caption: Text? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(color.gradient, in: .rect(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                title.font(.system(size: 13)).foregroundStyle(.primary)
                caption?.font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
    }
}
