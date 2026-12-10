import SwiftUI
import Translation

@main
struct BrowserApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = BrowserStore()

    var body: some Scene {
        Window("Eclipse", id: "main") {
            BrowserRoot(store: store)
                .onOpenURL { url in
                    guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                          url.host?.isEmpty == false else { return }
                    store.insert(BrowserTab(url: url), after: store.selectedTab, select: true)
                    store.commandMode = nil
                }
                .task { AppUpdates.shared.start(); await ExtensionManager.shared.start(store) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.disabled)
        .commands {
            BrowserCommands(main: store)
            ExtensionCommands()
        }

        // ⇧⌘N: each private window has its own throwaway store, gone when the window closes.
        WindowGroup("Private Window", id: "private") {
            PrivateWindowRoot()
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Settings", id: "settings") {
            SettingsView().environment(store)
        }
        .defaultSize(width: 920, height: 700)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Extensions", id: ExtensionsView.windowID) {
            ExtensionsView()
        }
        .defaultSize(width: 560, height: 440)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

/// A browser window for `store`, with the page overlays and the translation host.
struct BrowserRoot: View {
    let store: BrowserStore
    private var translator: Translator { .shared }

    var body: some View {
        BrowserWindow()
            .overlay(alignment: .topTrailing) { PageOverlays() }
            .environment(store)
            .frame(minWidth: 640, minHeight: 420)
            .focusedSceneValue(\.browserStore, store)
            .translationTask(translator.configuration) { session in await translator.run(session) }
    }
}

struct PrivateWindowRoot: View {
    @State private var store = BrowserStore.makePrivate()

    var body: some View {
        BrowserRoot(store: store)
            .onAppear { store.newTab() }
            .onDisappear { store.closeAll() }
    }
}

extension FocusedValues {
    /// The store of the focused browser window, so menu commands act on that window.
    @Entry var browserStore: BrowserStore?
}

struct BrowserCommands: Commands {
    let main: BrowserStore
    @FocusedValue(\.browserStore) private var focused
    @Environment(\.openWindow) private var openWindow

    private var store: BrowserStore { focused ?? main }
    private var tab: BrowserTab? { store.linkPreview ?? store.selectedTab }
    private var hasPage: Bool { tab?.isLoaded == true }
    /// isLoaded is observed; webView is not, so it cannot drive menu state. Detached tools count too.
    private var canInspect: Bool { hasPage || DeveloperTools.target(for: nil) != nil }

    var body: some Commands {
        CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openWindow(id: "settings") }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { store.newTab() }.keyboardShortcut("t")
            Button("New Private Window") { openWindow(id: "private") }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Open Location") { store.commandMode = .navigate }.keyboardShortcut("l")
            Button("Open File…") { PageTools.openFile(in: store) }.keyboardShortcut("o")
            Button("Reopen Closed Tab") { store.reopenClosedTab() }.keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
            Button("Close Tab") { store.closeSelectedTab() }.keyboardShortcut("w")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Page As…") { PageTools.saveWebArchive(tab) }.keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(!hasPage)
            Button("Export as PDF…") { PageTools.exportPDF(tab) }.disabled(!hasPage)
            Menu("Share") {
                Button("Share…") { PageTools.share(tab) }
                Button("Copy Link") { copyLink() }.keyboardShortcut("c", modifiers: [.command, .shift])
            }
            .disabled(tab?.url == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { PageTools.print(tab) }.keyboardShortcut("p").disabled(!hasPage)
        }
        CommandGroup(replacing: .importExport) {
            Menu("Import Bookmarks and History") { ImportMenu(target: store) }
            Button("Import from Zen…") { store.importFromZen() }
            Button("Import Passwords…") { store.importPasswords() }
            Button("Transfer between Macs…") {
                UserDefaults.standard.set("transfer", forKey: "settings.sidebarTab")
                store.library = .settings
            }
            .disabled(store.isPrivate)
            Divider()
            Button("Export Space…") { store.exportActiveSpace() }
            Button("Import Space…") { store.importSpace() }
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find…") { store.showFind() }.keyboardShortcut("f").disabled(!hasPage)
            Button("Find Next") { store.findNext(backwards: false) }.keyboardShortcut("g").disabled(!hasPage)
            Button("Find Previous") { store.findNext(backwards: true) }.keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!hasPage)
        }
        CommandMenu("Tab") {
            Button("Back") { tab?.webView?.goBack() }.keyboardShortcut("[")
            Button("Forward") { tab?.webView?.goForward() }.keyboardShortcut("]")
            Button("Reload") { tab?.webView?.reload() }.keyboardShortcut("r")
            Button("Stop") { tab?.webView?.stopLoading() }.keyboardShortcut(".")
            Divider()
            Button("Duplicate Tab") { if let tab { store.duplicate(tab) } }.keyboardShortcut("d", modifiers: [.command, .option])
                .disabled(tab?.url == nil)
            Button(tab?.isMuted == true ? "Unmute Tab" : "Mute Tab") { if let tab { store.toggleMute(tab) } }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(!hasPage)
            Button("Pin / Unpin Tab") { if let tab { store.togglePin(tab) } }.keyboardShortcut("d")
            Button("Back to Pinned Page") { if let tab { store.resetToPinned(tab) } }
                .disabled(tab?.hasLeftPinnedPage != true)
            Button(Library.shared.isBookmarked(tab?.url) ? "Remove Bookmark" : "Add Bookmark") {
                if let tab, let url = tab.url { Library.shared.toggleBookmark(url: url, title: tab.displayTitle) }
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(tab?.url == nil || store.isPrivate)
            Divider()
            Button(store.splitTab(in: store.activeSpace) == nil ? "Split View with Next Tab" : "Close Split View") {
                if store.splitTab(in: store.activeSpace) != nil { store.closeSplit() } else if let tab { store.openInSplit(tab) }
            }
            .keyboardShortcut("\\", modifiers: [.command, .option])
            Button("Switch Split Sides") { store.focusSplit() }.disabled(store.splitTab(in: store.activeSpace) == nil)
            Divider()
            Button("Picture in Picture") { if let tab { PopOutPlayer.shared.toggle(tab) } }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(!hasPage)
            Button(ElementZapper.shared.zappingTabID == nil ? "Remove Elements…" : "Stop Removing Elements") {
                if let tab { ElementZapper.shared.toggle(tab) }
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(!hasPage)
            Button("Make Parts See-Through…") { if let tab { ElementZapper.shared.toggle(tab, mode: .seeThrough, store: store) } }
                .keyboardShortcut("e", modifiers: [.command, .option, .shift])
                .disabled(!hasPage)
            Divider()
            Button("Zoom In") { store.stepZoom(1) }.keyboardShortcut("+")
            Button("Zoom Out") { store.stepZoom(-1) }.keyboardShortcut("-")
            Button("Actual Size") { store.stepZoom(0) }.keyboardShortcut("0")
            Divider()
            ForEach(1...9, id: \.self) { n in
                Button(n == 9 ? String(localized: "Last Tab") : String(localized: "Tab \(n)")) { store.selectTab(number: n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")))
            }
        }
        CommandMenu("Page") {
            Button("Reader") { PageTools.toggleReader(tab) }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!hasPage)
            Button(Translator.shared.isTranslated(tab) ? "Show Original" : "Translate Page") { Translator.shared.toggle(tab) }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(!hasPage)
            Button("Summarize Page") { PageAssistant.shared.summarize(tab) }
                .keyboardShortcut("k", modifiers: [.command, .option])
                .disabled(!hasPage)
            Divider()
            Button("Screenshot of Visible Area") { PageTools.screenshot(tab, fullPage: false) }
                .keyboardShortcut("3", modifiers: [.command, .option]).disabled(!hasPage)
            Button("Screenshot of Whole Page") { PageTools.screenshot(tab, fullPage: true) }
                .keyboardShortcut("4", modifiers: [.command, .option]).disabled(!hasPage)
            Divider()
            Button("View Source") { PageTools.viewSource(tab) }.keyboardShortcut("u", modifiers: [.command, .option]).disabled(!hasPage)
        }
        CommandMenu("Develop") {
            Button("Toggle Developer Tools") { DeveloperTools.perform(.toggle, tab: tab) }
                .keyboardShortcut(KeyEquivalent("\u{F70F}"), modifiers: []) // F12
                .disabled(!canInspect)
            Button("Web Inspector") { DeveloperTools.perform(.toggle, tab: tab) }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!canInspect)
            Divider()
            Button("JavaScript Console") { DeveloperTools.perform(.console, tab: tab) }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(!canInspect)
            Button("Select Element") { DeveloperTools.perform(.selectElement, tab: tab) }
                .keyboardShortcut("x", modifiers: [.command, .option])
                .disabled(!canInspect)
            Button("Sources and Debugger") { DeveloperTools.perform(.sources, tab: tab) }
                .disabled(!canInspect)
            Divider()
            Button("Reload Without Cache") { DeveloperTools.target(for: tab)?.reloadFromOrigin() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!canInspect)
            Button("Copy Call Diagnostics") { PageTools.copyCallDiagnostics(tab) }
                .disabled(tab?.isMeetingSite != true || !hasPage)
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
                withAnimation(Theme.motion) { store.isSidebarVisible.toggle() }
            }
            .keyboardShortcut("s")
            Button("History") { store.openLibrary(.history) }.keyboardShortcut("y")
            Button("Bookmarks") { store.openLibrary(.bookmarks) }.keyboardShortcut("b", modifiers: [.command, .option])
            Button("Open Pages") { store.openLibrary(.pages) }
        }
    }

    private func copyLink() {
        guard let url = tab?.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((BrowserSettings.cleanLinks ? AddressInput.cleaned(url) : nil)?.absoluteString ?? url.absoluteString,
                                       forType: .string)
    }
}
