import SwiftUI
import WebKit

/// Row of the enabled extensions' toolbar buttons for the selected tab: icon, badge, popup on click.
/// Needs `BrowserStore` in the environment. Place it anywhere, e.g. `ExtensionActionsView(iconSize: 16)`.
struct ExtensionActionsView: View {
    var iconSize: CGFloat = 16
    var spacing: CGFloat = 2
    @Environment(BrowserStore.self) private var store

    var body: some View {
        let items = ExtensionManager.shared.extensions.filter { $0.context != nil }
        HStack(spacing: spacing) {
            ForEach(items) { ExtensionActionButton(item: $0, tab: store.selectedTab, iconSize: iconSize) }
        }
    }
}

private struct ExtensionActionButton: View {
    let item: InstalledExtension
    let tab: BrowserTab?
    let iconSize: CGFloat
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false

    var body: some View {
        let _ = item.actionRevision
        let manager = ExtensionManager.shared
        if let action = manager.action(for: item, tab: tab) {
            Button { manager.performAction(item, tab: tab) } label: {
                Image(nsImage: action.icon(for: CGSize(width: iconSize, height: iconSize))
                      ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)!)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .opacity(action.isEnabled ? 1 : 0.4)
                    .frame(width: iconSize + 12, height: iconSize + 12)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(hovering ? 0.1 : 0))
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !action.badgeText.isEmpty {
                            Text(action.badgeText)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3)
                                .frame(minWidth: 12, minHeight: 12)
                                .background(Capsule().fill(Color.accentColor))
                                .fixedSize()
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(action.label.isEmpty ? item.name : action.label)
            .accessibilityLabel(item.name)
            .background(ActionAnchor(id: item.id))
            .contextMenu {
                if item.context?.optionsPageURL != nil {
                    Button("Options") { manager.openOptions(item) }
                }
                Button("Manage Extensions…") { openWindow(id: ExtensionsView.windowID) }
            }
        }
    }
}

/// Registers the button's AppKit view so WebKit's popover can point at it.
private struct ActionAnchor: NSViewRepresentable {
    let id: String
    func makeNSView(context: Context) -> NSView { PassthroughView() }
    func updateNSView(_ view: NSView, context: Context) { ExtensionManager.shared.registerAnchor(view, for: id) }
}

/// Installed extensions: enable/disable, permissions, WebKit errors, removal.
struct ExtensionsView: View {
    static let windowID = "extensions"

    var body: some View {
        let manager = ExtensionManager.shared
        Group {
            if manager.extensions.isEmpty {
                ContentUnavailableView("No Extensions", systemImage: "puzzlepiece.extension",
                                       description: Text("Install Chrome or Firefox extensions from a file or a store link."))
            } else {
                // A plain stack, not List: rows grow with their content (List mis-draws tall rows).
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(manager.extensions) { item in
                            ExtensionRow(item: item).padding(.horizontal, 16).padding(.vertical, 8)
                            Divider().padding(.leading, 16)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            HStack {
                if let busy = manager.busy {
                    ProgressView().controlSize(.small)
                    Text(LocalizedStringKey(busy)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Install from File…") { manager.chooseFileToInstall() }
                Button("Install from Store…") { manager.askForStoreLink() }
            }
            .disabled(manager.busy != nil)
            .padding(12)
            .background(.bar)
        }
        .frame(minWidth: 340, minHeight: 320)
    }
}

private struct ExtensionRow: View {
    let item: InstalledExtension
    @State private var confirmingRemoval = false

    var body: some View {
        let manager = ExtensionManager.shared
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(nsImage: item.webExtension?.icon(for: CGSize(width: 32, height: 32))
                      ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)!)
                    .resizable().scaledToFit().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.headline)
                    Text([item.webExtension?.displayVersion ?? item.webExtension?.version, item.record.source.label,
                          item.webExtension.map { "Manifest v\(Int($0.manifestVersion))" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if item.context?.optionsPageURL != nil {
                    Button("Options") { manager.openOptions(item) }.controlSize(.small)
                }
                Button("Remove", role: .destructive) { confirmingRemoval = true }.controlSize(.small)
                Toggle("Enabled", isOn: Binding(get: { item.record.enabled },
                                                set: { on in Task { await manager.setEnabled(item, on) } }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            if let context = item.context {
                DisclosureGroup("Permissions") {
                    let permissions = context.currentPermissions.map(\.rawValue).sorted()
                    let sites = context.currentPermissionMatchPatterns.map(\.string).sorted()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(permissions.isEmpty ? String(localized: "No API permissions") : permissions.joined(separator: ", "))
                        Text(sites.isEmpty ? String(localized: "No site access") : String(localized: "Sites: ") + sites.joined(separator: ", "))
                    }
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
            }
            if ExtensionManager.needsBlockingWebRequest(item.webExtension?.manifest ?? [:]) {
                Label("Needs blocking webRequest, which WebKit doesn’t support: it can’t block content here.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !item.errors.isEmpty {
                // WebKit's own messages: which manifest keys or APIs it couldn't support.
                DisclosureGroup("Issues reported by WebKit: \(item.errors.count)") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(item.errors, id: \.self) { Text($0).lineLimit(4) }
                    }
                    .foregroundStyle(.orange).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog("Remove “\(item.name)”?", isPresented: $confirmingRemoval) {
            Button("Remove", role: .destructive) { Task { await manager.remove(item) } }
        } message: {
            Text("Its files and stored data are deleted.")
        }
    }
}

/// Extensions menu: install from a file or a store link, and open the manager window.
struct ExtensionCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Extensions") {
            Button("Install Extension…") { ExtensionManager.shared.chooseFileToInstall() }
            Button("Install from Store…") { ExtensionManager.shared.askForStoreLink() }
            Divider()
            Button("Manage Extensions…") { openWindow(id: ExtensionsView.windowID) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
    }
}
