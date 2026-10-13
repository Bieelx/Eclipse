import SwiftUI

@main
struct BrowserApp: App {
    @State private var store = BrowserStore()

    var body: some Scene {
        Window("Browser", id: "main") {
            BrowserWindow()
                .environment(store)
                .frame(minWidth: 640, minHeight: 420)
                .onOpenURL { url in
                    guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                          url.host?.isEmpty == false else { return }
                    store.insert(BrowserTab(url: url), after: store.selectedTab, select: true)
                    store.commandMode = nil
                }
                .task { await ExtensionManager.shared.start(store) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .commands {
            BrowserCommands(store: store)
            ExtensionCommands()
        }

        Settings {
            SettingsView()
                .environment(store)
        }

        Window("Extensions", id: ExtensionsView.windowID) {
            ExtensionsView()
        }
        .defaultSize(width: 560, height: 440)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

struct BrowserCommands: Commands {
    let store: BrowserStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { store.newTab() }.keyboardShortcut("t")
            Button("Open Location") { store.commandMode = .navigate }.keyboardShortcut("l")
            Button("Reopen Closed Tab") { store.reopenClosedTab() }.keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
            Button("Close Tab") { store.closeSelectedTab() }.keyboardShortcut("w")
        }
        CommandGroup(replacing: .importExport) {
            Button("Import from Zen…") { store.importFromZen() }
        }
        CommandMenu("Tab") {
            Button("Back") { store.selectedTab?.webView?.goBack() }.keyboardShortcut("[")
            Button("Forward") { store.selectedTab?.webView?.goForward() }.keyboardShortcut("]")
            Button("Reload") { store.selectedTab?.webView?.reload() }.keyboardShortcut("r")
            Button("Stop") { store.selectedTab?.webView?.stopLoading() }.keyboardShortcut(".")
            Divider()
            Button("Picture in Picture") { if let t = store.selectedTab { PopOutPlayer.shared.toggle(t) } }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(store.selectedTab?.isLoaded != true)
            Button("Pin / Unpin Tab") { if let t = store.selectedTab { store.togglePin(t) } }.keyboardShortcut("d")
            Divider()
            Button("Zoom In") { store.stepZoom(1) }.keyboardShortcut("+")
            Button("Zoom Out") { store.stepZoom(-1) }.keyboardShortcut("-")
            Button("Actual Size") { store.stepZoom(0) }.keyboardShortcut("0")
            Divider()
            ForEach(1...9, id: \.self) { n in
                Button(n == 9 ? "Last Tab" : "Tab \(n)") { store.selectTab(number: n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")))
            }
        }
        CommandMenu("Spaces") {
            Button("Next Space") { store.switchSpace(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Previous Space") { store.switchSpace(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("New Space") { store.addSpace() }.keyboardShortcut("n", modifiers: [.command, .control])
            Divider()
            ForEach(1...9, id: \.self) { n in
                Button("Space \(n)") { store.switchSpace(number: n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .control)
            }
        }
        CommandGroup(after: .sidebar) {
            Button("Toggle Sidebar") {
                withAnimation(.snappy(duration: 0.3)) { store.isSidebarVisible.toggle() }
            }
            .keyboardShortcut("s")
        }
    }
}
