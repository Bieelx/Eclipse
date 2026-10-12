import SwiftUI
import WebKit

/// Connection state, camera/microphone, zoom and stored data for the tab's site.
/// Present it from a button: `.popover(isPresented: $shown, arrowEdge: .bottom) { SiteSettingsPopover(tab: tab) }`.
struct SiteSettingsPopover: View {
    let tab: BrowserTab
    @Environment(BrowserStore.self) private var store: BrowserStore?

    @State private var records: [WKWebsiteDataRecord]?
    @State private var clearing = false

    private var settings: SitePermissions { .shared }
    private var host: String? { SitePermissions.host(of: tab.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            if let host {
                Divider().padding(.vertical, 6)
                mediaRow(.camera, host: host)
                mediaRow(.microphone, host: host)
                zoomRow(host: host)
                Divider().padding(.vertical, 6)
                dataRow(host: host)
            }
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(width: 300)
        .task(id: host) { await loadRecords() }
    }

    // MARK: Rows

    private var header: some View {
        let secure = tab.url?.scheme == "https" && tab.webView?.hasOnlySecureContent == true
        return HStack(spacing: 10) {
            Image(systemName: secure ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(secure ? "Connection is Secure" : "Connection is Not Secure")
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
                Text(decision == .ask ? "Ask" : "Blocked").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Toggle(device == .camera ? "Camera" : "Microphone", isOn: on)
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .contextMenu {
            Button("Ask Every Time") { settings.set(.ask, device, for: host) }.disabled(decision == .ask)
        }
        .help("Off blocks this site; right-click to ask every time")
    }

    private func zoomRow(host: String) -> some View {
        let zoom = settings.zoom(for: host)
        return SiteSettingsRow(icon: "plus.magnifyingglass", title: "Zoom") {
            HStack(spacing: 2) {
                stepButton("minus", "Zoom Out", disabled: zoom <= SitePermissions.zoomSteps[0]) {
                    setZoom(SitePermissions.step(from: zoom, by: -1), host: host)
                }
                Button { setZoom(1, host: host) } label: {
                    Text(zoom, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 44)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.primary)
                .help("Reset to 100%")
                stepButton("plus", "Zoom In", disabled: zoom >= SitePermissions.zoomSteps.last!) {
                    setZoom(SitePermissions.step(from: zoom, by: 1), host: host)
                }
            }
        }
    }

    private func dataRow(host: String) -> some View {
        SiteSettingsRow(icon: "externaldrive", title: "Data and Cookies") {
            Text(recordsLabel).font(.system(size: 12)).foregroundStyle(.secondary)
            Button("Clear") { Task { await clearData() } }
                .controlSize(.small)
                .disabled(clearing || records?.isEmpty != false)
        }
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
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Actions

    private var recordsLabel: String {
        switch records?.count {
        case nil: "…"
        case 0: "None"
        case 1: "1 site"
        case let n?: "\(n) sites"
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
            Text(title).lineLimit(1)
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
