import SwiftUI
import WebKit

/// Connection state, camera/microphone, zoom and stored data for the tab's site.
/// Present it from a button: `.popover(isPresented: $shown, arrowEdge: .bottom) { SiteSettingsPopover(tab: tab) }`.
struct SiteSettingsPopover: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store: BrowserStore?

    @State private var records: [WKWebsiteDataRecord]?
    @State private var clearing = false
    @State private var editingCSS = false
    /// Remembered: the page-customizing rows stay folded away unless wanted.
    @AppStorage("siteSettings.customizing") private var customizing = false
    @Environment(\.dismiss) private var dismiss

    private var settings: SitePermissions { .shared }
    private var host: String? { SitePermissions.host(of: tab.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            if let host {
                if let store { quickActions(host: host, store: store).padding(.top, 10).padding(.bottom, 6) }
                // Only what this site actually uses: camera/mic it asked for, notifications it was answered.
                ForEach(MediaDevice.allCases, id: \.self) { device in
                    if settings.hasRequested(device, host: host) || isCapturing(device) {
                        mediaRow(device, host: host)
                    }
                }
                if settings.notificationDecision(for: host) != .ask { notificationsRow(host: host) }
                if let store {
                    Button {
                        dismiss()
                        store.openLibrary(.protection)
                    } label: {
                        Label("Ads and Trackers", systemImage: "shield.lefthalf.filled")
                    }
                    .buttonStyle(.borderless)
                    .padding(8)
                }
                javaScriptRow(host: host)
                zoomRow(host: host)
                if let store {
                    DisclosureGroup(isExpanded: $customizing) {
                        customizeRows(host: host, store: store)
                    } label: {
                        Text("Customize Page").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                }
                Divider().padding(.vertical, 8)
                dataFooter
            }
            if !ExtensionManager.shared.extensions.filter({ $0.context != nil }).isEmpty {
                Divider().padding(.vertical, 8)
                ExtensionActionsView(iconSize: 18, spacing: 4)
                    .padding(.horizontal, 4)
            }
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(width: 300)
        .task(id: host) { await loadRecords() }
    }

    private func isCapturing(_ device: MediaDevice) -> Bool {
        guard let webView = tab.webView else { return false }
        return (device == .camera ? webView.cameraCaptureState : webView.microphoneCaptureState) != .none
    }

    // MARK: Rows

    private var header: some View {
        let secure = tab.url?.scheme == "https" && tab.webView?.hasOnlySecureContent == true
        return HStack(spacing: 10) {
            Image(systemName: secure ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(secure ? "Connection is Secure" : "Connection is Not Secure"))
                    .font(.system(size: 14, weight: .semibold))
                if let host {
                    Text(host).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .foregroundStyle(secure ? Color.green : Color.orange)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func mediaRow(_ device: MediaDevice, host: String) -> some View {
        let decision = settings.decision(device, for: host)
        let on = Binding(
            get: { decision == .allow },
            set: { allow in
                settings.set(allow ? .allow : .deny, device, for: host)
                if !allow { stopCapture(device, host: host) }
            })
        return SiteSettingsRow(icon: device == .camera ? "video" : "mic",
                               title: device == .camera ? "Camera" : "Microphone") {
            if decision != .allow {
                Text(LocalizedStringKey(decision == .ask ? "Ask" : "Blocked")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Toggle(LocalizedStringKey(device == .camera ? "Camera" : "Microphone"), isOn: on)
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .contextMenu {
            Button("Ask Every Time") { settings.set(.ask, device, for: host) }.disabled(decision == .ask)
        }
        .help("Off blocks this site; right-click to ask every time")
    }

    private func javaScriptRow(host: String) -> some View {
        let on = Binding(
            get: { settings.allowsJavaScript(host) },
            set: { allowed in
                settings.setJavaScript(allowed, for: host)
                webViews(host: host).forEach { $0.reload() } // takes effect on the next load
            })
        return SiteSettingsRow(icon: "curlybraces", title: "JavaScript") {
            Toggle("JavaScript", isOn: on).toggleStyle(.switch).labelsHidden()
        }
    }

    private func zoomRow(host: String) -> some View {
        let zoom = settings.zoom(for: host)
        return SiteSettingsRow(icon: "plus.magnifyingglass", title: "Zoom") {
            HStack(spacing: 2) {
                stepButton("minus", "Zoom Out", disabled: zoom <= SitePermissions.zoomSteps[0]) {
                    setZoom(SitePermissions.step(from: zoom, by: -1), host: host)
                }
                Button { setZoom(BrowserSettings.defaultZoom, host: host) } label: {
                    Text(zoom, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 44)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.primary)
                .help("Reset to default zoom")
                stepButton("plus", "Zoom In", disabled: zoom >= SitePermissions.zoomSteps.last!) {
                    setZoom(SitePermissions.step(from: zoom, by: 1), host: host)
                }
            }
        }
    }

    private func notificationsRow(host: String) -> some View {
        let on = Binding(get: { settings.notificationDecision(for: host) == .allow },
                         set: { settings.setNotifications($0 ? .allow : .deny, for: host) })
        return SiteSettingsRow(icon: "bell", title: "Notifications") {
            Toggle("Notifications", isOn: on).toggleStyle(.switch).labelsHidden()
        }
        .contextMenu { Button("Ask Every Time") { settings.setNotifications(.ask, for: host) } }
    }

    /// Four big toggles for what people reach for most: see-through, dark, remove parts, reader.
    private func quickActions(host: String, store: BrowserStore) -> some View {
        let zapper = ElementZapper.shared
        let style = zapper.style(for: host)
        let removing = zapper.zappingTabID == tab.id && zapper.zappingMode == .hide
        return HStack(spacing: 6) {
            QuickAction(symbol: "square.on.square.dashed", title: "See-Through", on: zapper.isSeeThrough(host)) {
                zapper.setSeeThrough(!zapper.isSeeThrough(host), for: host, store: store)
            }
            .help("Shows the window behind the page, tinted like the sidebar")
            QuickAction(symbol: "moon", title: "Dark", on: style.dark) {
                var updated = style
                updated.dark.toggle()
                zapper.setStyle(updated, for: host, store: store)
            }
            .help("Inverts the page's colors (photos and videos keep theirs)")
            QuickAction(symbol: "eraser", title: "Remove", on: removing) {
                if !removing { dismiss() } // the page needs the clicks
                zapper.toggle(tab)
            }
            .help("Click parts of the page to hide them on this site")
            .disabled(!tab.isLoaded)
            QuickAction(symbol: "book", title: "Reader", on: false) {
                dismiss()
                PageTools.toggleReader(tab)
            }
            .disabled(!tab.isLoaded)
        }
    }

    /// Fine-tuning, folded away by default: site theme extras, picked parts, custom CSS.
    @ViewBuilder private func customizeRows(host: String, store: BrowserStore) -> some View {
        let zapper = ElementZapper.shared
        let style = zapper.style(for: host)
        let features = SiteThemes.features(for: host)
        VStack(spacing: 0) {
            if !features.isEmpty {
                SiteSettingsRow(icon: "sparkles", title: "Site Theme") {
                    let on = features.filter { style.themeFeatures[$0.id] ?? $0.isOnByDefault }.count
                    Menu("\(on) of \(features.count)") {
                        ForEach(features) { feature in
                            Toggle(isOn: Binding(get: { style.themeFeatures[feature.id] ?? feature.isOnByDefault },
                                                 set: { zapper.setThemeFeature(feature.id, on: $0, for: host, store: store) })) {
                                Text(feature.title)
                                if let detail = feature.detail { Text(detail) }
                            }
                        }
                    }
                    .menuStyle(.button)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!zapper.isSeeThrough(host))
                }
                .help("A ready-made see-through look for this site, from the Zen Internet project. Turn extras on or off.")
            }
            SiteSettingsRow(icon: "hand.tap", title: "See-Through Parts") {
                let picked = zapper.seeThroughCount(for: host)
                if picked > 0 {
                    Button("Restore \(picked)") { zapper.restoreSeeThrough(host: host, store: store) }
                        .controlSize(.small)
                        .help("Give every picked part its background back")
                }
                let picking = zapper.zappingTabID == tab.id && zapper.zappingMode == .seeThrough
                Button(picking ? "Done" : "Pick…") {
                    if !picking { dismiss() }
                    zapper.toggle(tab, mode: .seeThrough, store: store)
                }
                .controlSize(.small)
                .disabled(!tab.isLoaded)
            }
            .help("Click parts that still have a solid background (headers, panels) to make them see-through. Bars stuck to the top turn into frosted glass.")
            SiteSettingsRow(icon: "square.fill", title: "Opaque Parts") {
                if !style.solid.isEmpty {
                    Button("Reset") { zapper.restoreSolid(host: host, store: store) }
                        .controlSize(.small)
                }
                let picking = zapper.zappingTabID == tab.id && zapper.zappingMode == .solid
                Button(picking ? "Done" : "Pick…") {
                    if !picking { dismiss() }
                    zapper.toggle(tab, mode: .solid, store: store)
                }
                .controlSize(.small)
                .disabled(!tab.isLoaded || !zapper.isSeeThrough(host))
            }
            .help("Restore a part's background while keeping the rest of the page see-through")
            let hidden = zapper.count(for: host)
            if hidden > 0 {
                SiteSettingsRow(icon: "eye.slash", title: "Removed Elements") {
                    Button("Restore \(hidden)") { zapper.restore(host: host, store: store) }
                        .controlSize(.small)
                        .help("Show every element removed on this site again")
                }
            }
            SiteSettingsRow(icon: "paintbrush", title: "Custom Style") {
                if !style.css.isEmpty { Text("On").font(.system(size: 11)).foregroundStyle(.secondary) }
                Button("Edit…") { editingCSS = true }.controlSize(.small)
            }
            .sheet(isPresented: $editingCSS) { CustomStyleEditor(host: host, store: store) }
        }
        .padding(.top, 4)
        .padding(.horizontal, -8) // rows carry their own inset
    }

    /// One quiet line instead of a full row: what the site stores, and a way to clear it.
    private var dataFooter: some View {
        HStack(spacing: 6) {
            Image(systemName: "externaldrive").foregroundStyle(.secondary)
            Text("Cookies and data: \(recordsLabel)").foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Button("Clear") { Task { await clearData() } }
                .buttonStyle(.borderless)
                .disabled(clearing || records?.isEmpty != false)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 8)
        .help(records?.map(\.displayName).sorted().joined(separator: ", ") ?? "")
    }

    private func stepButton(_ symbol: String, _ label: String, disabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .help(LocalizedStringKey(label))
        .accessibilityLabel(LocalizedStringKey(label))
    }

    // MARK: Actions

    private var recordsLabel: String {
        switch records?.count {
        case nil: "…"
        case 0: String(localized: "None")
        case 1: String(localized: "1 site")
        case let n?: String(localized: "\(n) sites")
        }
    }

    /// Live web views on this host, or just this tab's when the view sits outside the store's environment.
    private func webViews(host: String) -> [WKWebView] {
        store?.webViews(host: host) ?? [tab.webView].compactMap(\.self)
    }

    private func setZoom(_ zoom: Double, host: String) {
        if let store { store.setZoom(zoom, host: host) } else {
            settings.setZoom(zoom, for: host)
            tab.webView?.pageZoom = zoom
        }
    }

    private func stopCapture(_ device: MediaDevice, host: String) {
        for webView in webViews(host: host) {
            switch device {
            case .camera where webView.cameraCaptureState != .none: webView.setCameraCaptureState(.none)
            case .microphone where webView.microphoneCaptureState != .none: webView.setMicrophoneCaptureState(.none)
            default: break
            }
        }
    }

    /// The tab's own Space store; an unloaded tab falls back to its Space's configuration.
    private var dataStore: WKWebsiteDataStore? {
        tab.webView?.configuration.websiteDataStore
            ?? store?.space(of: tab)?.configuration.websiteDataStore
    }

    /// WebKit groups records by registrable domain (displayName), so a record matches when it is the host
    /// or a parent of it. WebKit exposes no sizes publicly, so only the count is shown.
    private func loadRecords() async {
        guard let host, let dataStore else { records = []; return }
        let all = await dataStore.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        records = all.filter { record in
            let name = record.displayName.lowercased()
            return host == name || host.hasSuffix("." + name)
        }
    }

    private func clearData() async {
        guard let records, !records.isEmpty, let dataStore else { return }
        clearing = true
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records)
        tab.webView?.reload()
        await loadRecords()
        clearing = false
    }
}

/// Icon, title and trailing controls on a rounded row that highlights on hover.
struct SiteSettingsRow<Trailing: View>: View {
    let icon: String
    let title: String
    @ViewBuilder let trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(LocalizedStringKey(title)).lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 36)
        .background(.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: 10))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// CSS for one site, applied from the first paint of every page on it.
struct CustomStyleEditor: View {
    let host: String
    let store: BrowserStore
    @State private var css = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom Style for \(host)").font(.headline)
            Text("CSS added to every page on this site. Example: body { font-size: 18px }")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            TextEditor(text: $css)
                .font(.system(size: 12, design: .monospaced))
                .frame(minWidth: 460, minHeight: 240)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8))
            HStack {
                Button("Remove", role: .destructive) { save("") }.disabled(css.isEmpty)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { save(css) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .onAppear { css = ElementZapper.shared.style(for: host).css }
    }

    private func save(_ text: String) {
        var style = ElementZapper.shared.style(for: host)
        style.css = text
        ElementZapper.shared.setStyle(style, for: host, store: store)
        dismiss()
    }
}

/// Square toggle tile for the popover's top row.
private struct QuickAction: View {
    let symbol: String
    let title: LocalizedStringKey
    let on: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .symbolVariant(on ? .fill : .none)
                    .frame(height: 18)
                Text(title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary.opacity(isEnabled ? 0.85 : 0.35)))
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(hovering ? 0.1 : 0.06)),
                        in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: on)
    }
}
