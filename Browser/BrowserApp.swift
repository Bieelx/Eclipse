import SwiftUI

@main
struct BrowserApp: App {
    @State private var store = BrowserStore()

    var body: some Scene {
        Window("Browser", id: "main") {
            BrowserWindow()
                .environment(store)
                .frame(minWidth: 640, minHeight: 420)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.save()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .commands { BrowserCommands(store: store) }
    }
}

struct BrowserCommands: Commands {
    let store: BrowserStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { store.commandMode = .newTab }.keyboardShortcut("t")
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
            Button("Pin / Unpin Tab") { if let t = store.selectedTab { store.togglePin(t) } }.keyboardShortcut("d")
            Divider()
            Button("Zoom In") { zoom(by: 0.1) }.keyboardShortcut("+")
            Button("Zoom Out") { zoom(by: -0.1) }.keyboardShortcut("-")
            Button("Actual Size") { store.selectedTab?.webView?.pageZoom = 1 }.keyboardShortcut("0")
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

    private func zoom(by delta: Double) {
        guard let webView = store.selectedTab?.webView else { return }
        webView.pageZoom = min(3, max(0.3, webView.pageZoom + delta))
    }
}
