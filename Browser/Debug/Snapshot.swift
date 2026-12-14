#if DEBUG
import AppKit
import SwiftUI
import WebKit

/// Debug aid: `BROWSER_SNAPSHOT=/path/shot.png` writes the window's own rendering after launch,
/// so UI work can be reviewed without screen-recording permission.
enum Snapshot {
    /// Integration check in a throwaway app session; exercises interrupted transitions and PiP ownership.
    private static func checkMotion(report: String) {
        Task { @MainActor in
            guard let store = PopOutPlayer.debugStore,
                  let window = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }) else {
                try? "FAIL: no main window".write(toFile: report, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            var failures: [String] = []
            if !SiteThemes.files(for: "").isEmpty { failures.append("hostless page received a site theme") }
            @MainActor func hasNativeBackdrop(_ view: NSView) -> Bool {
                if let effect = view as? NSVisualEffectView,
                   effect.blendingMode == .behindWindow,
                   effect.material == .sidebar || effect.material == .windowBackground { return true }
                return view.subviews.contains(where: hasNativeBackdrop)
            }
            if window.isOpaque || window.backgroundColor.alphaComponent != 0 {
                failures.append("window blocks the desktop backdrop")
            }
            if !hasNativeBackdrop(window.contentView!.superview!) { failures.append("native frosted backdrop missing") }
            // Native controls must travel with the sidebar, including a reversal mid-flight.
            store.commandMode = nil
            store.isSidebarVisible = true
            try? await Task.sleep(for: .milliseconds(350))
            let footprint = store.windowControls
            if let close = window.standardWindowButton(.closeButton) {
                withAnimation(Theme.motion) { store.isSidebarVisible = false }
                var translations: [CGFloat] = []
                for _ in 0..<24 {
                    try? await Task.sleep(for: .milliseconds(16))
                    translations.append(close.layer?.affineTransform().tx ?? 0)
                }
                if !close.isHidden { failures.append("collapsed sidebar left native controls visible") }
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                   !translations.contains(where: { $0 < -1 && $0 > -footprint.maxX }) {
                    failures.append("native controls did not slide with sidebar: \(translations)")
                }
                if store.windowControls != footprint { failures.append("sidebar animation changed title-bar metrics") }
                withAnimation(Theme.motion) { store.isSidebarVisible = true }
                try? await Task.sleep(for: .milliseconds(60))
                withAnimation(Theme.motion) { store.isSidebarVisible = false }
                try? await Task.sleep(for: .milliseconds(60))
                withAnimation(Theme.motion) { store.isSidebarVisible = true }
                try? await Task.sleep(for: .milliseconds(500))
                if close.isHidden || abs(close.layer?.affineTransform().tx ?? 0) > 0.5 {
                    failures.append("interrupted sidebar animation did not restore native controls")
                }
            } else { failures.append("native close control unavailable") }
            let original = store.activeSpace
            store.addSpace()
            let other = store.activeSpace
            for _ in 0..<6 {
                store.switchSpace(to: original)
                store.switchSpace(to: other)
            }
            try? await Task.sleep(for: .milliseconds(350))
            if store.activeSpaceID != other.id { failures.append("space switch did not settle") }
            let tab = BrowserTab(url: nil)
            store.insert(tab, after: nil, select: true)
            let webView = tab.loadedWebView(configuration: other.configuration, delegate: store.delegate)
            webView.loadHTMLString("""
                <meta name="viewport" content="width=device-width,initial-scale=1">
                <style>body{background:#181818}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr))}</style>
                <main><video controls></video><div>Responsive page</div></main>
                <script>window.resizeCount=0;addEventListener('resize',()=>window.resizeCount++)</script>
                """, baseURL: nil)
            try? await Task.sleep(for: .milliseconds(350))
            PopOutPlayer.shared.open(tab)
            let panel = webView.window
            PopOutPlayer.shared.open(tab)
            if !tab.isPoppedOut || !(panel is NSPanel) || webView.window !== panel {
                failures.append("repeated PiP open lost its panel")
            }
            PopOutPlayer.shared.close()
            try? await Task.sleep(for: .milliseconds(350))
            if tab.isPoppedOut || tab.webView !== webView || webView.window !== window {
                failures.append("PiP return: popped=\(tab.isPoppedOut), sameView=\(tab.webView === webView), mainWindow=\(webView.window === window)")
            }
            // The visible viewport must follow the panel throughout animation, without clipping a frozen page.
            let pageSize = webView.frame.size
            var pageWasVisible = window.occlusionState.contains(.visible)
            do {
                _ = try await webView.evaluateJavaScript("window.resizeCount=0;addEventListener('resize',()=>window.resizeCount++);true")
            } catch { failures.append("could not install viewport probe: \(error)") }
            /// Widths seen mid-animation, other than the start and end (a sub-pixel landing tail is fine).
            @MainActor func widths(during change: () -> Void) async -> [CGFloat] {
                let start = webView.frame.width
                var seen: [CGFloat] = []
                change()
                for _ in 0..<45 {
                    try? await Task.sleep(for: .milliseconds(16))
                    seen.append(webView.frame.width)
                    pageWasVisible = pageWasVisible && window.occlusionState.contains(.visible)
                }
                let end = webView.frame.width
                return seen.filter { abs($0 - start) > 1 && abs($0 - end) > 1 }
            }
            let opening = await widths { PopOutPlayer.debugStore?.library = .settings }
            if (!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && opening.count < 2)
                || webView.frame.width >= pageSize.width - 100 {
                failures.append("opening settings did not resize the viewport continuously: \(opening)")
            }
            let closing = await widths { store.library = nil }
            if (!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && closing.count < 2)
                || abs(webView.frame.width - pageSize.width) > 1 {
                failures.append("closing settings did not resize continuously or restore the viewport: \(closing)")
            }
            let resizeCount = (try? await webView.evaluateJavaScript("window.resizeCount")) as? Int ?? 0
            // WebKit can defer DOM resize events for a window on another Space or fully covered.
            let checkedDOMResize = pageWasVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if checkedDOMResize && resizeCount < 2 {
                failures.append("page did not receive continuous viewport resize events: count=\(resizeCount)")
            }
            let hiding = await widths { withAnimation(Theme.motion) { store.isSidebarVisible = false } }
            let showing = await widths { withAnimation(Theme.motion) { store.isSidebarVisible = true } }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && (hiding.count < 2 || showing.count < 2) {
                failures.append("sidebar toggle did not resize the viewport continuously")
            }
            if abs(webView.frame.width - pageSize.width) > 1 { failures.append("sidebar toggle lost original viewport") }
            // Exercise the native container directly, as a continuous sidebar drag does.
            if let host = tab.pageView, let container = host.superview as? PageContainer {
                let originalSize = container.frame.size
                for delta in [40.0, 120.0, 60.0, 0.0] {
                    container.setFrameSize(NSSize(width: originalSize.width - delta, height: originalSize.height))
                    if abs(host.frame.width - container.bounds.width) > 0.5 {
                        failures.append("page lagged behind container during resize")
                    }
                }
                // WebKit applies viewport messages in its web process after AppKit commits the frame.
                var viewport = 0.0
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(25))
                    viewport = (try? await webView.evaluateJavaScript("window.innerWidth")) as? Double ?? 0
                    if abs(viewport * webView.pageZoom - webView.bounds.width) <= 2 { break }
                }
                if abs(viewport * webView.pageZoom - webView.bounds.width) > 2 {
                    failures.append("WebKit viewport did not settle: js=\(viewport), native=\(webView.bounds.width), zoom=\(webView.pageZoom)")
                }
            } else { failures.append("page container unavailable for resize check") }
            if let pid = tab.contentProcessID {
                if (BrowserTab.residentBytes(processID: pid) ?? 0) == 0 { failures.append("live page RAM unavailable") }
            } else { failures.append("live page PID unavailable") }
            if BrowserTab.residentBytes(processID: -1) != nil { failures.append("invalid PID returned RAM") }
            tab.url = URL(string: "https://teams.microsoft.com/v2/")
            PopOutPlayer.shared.toggle(tab)
            if !tab.isPoppedOut || !(webView.window is NSPanel) { failures.append("meeting PiP did not open") }
            let hiddenControls = (try? await webView.evaluateJavaScript("!!document.getElementById('browser-pip-style')")) as? Bool
            if hiddenControls != false { failures.append("meeting PiP hid call controls") }
            await store.unloadIdleTabs(olderThan: 0)
            if !tab.isLoaded { failures.append("PiP was unloaded") }
            PopOutPlayer.shared.close()
            try? await Task.sleep(for: .milliseconds(350))
            if webView.window !== window { failures.append("meeting PiP did not return") }
            for host in ["meet.google.com", "teams.live.com", "teams.cloud.microsoft"] {
                tab.url = URL(string: "https://" + host)
                if !tab.isMeetingSite { failures.append("meeting host not recognized: " + host) }
            }
            tab.url = URL(string: "https://teams.microsoft.com.example.org")
            if tab.isMeetingSite { failures.append("unrelated host treated as meeting") }
            window.miniaturize(nil)
            try? await Task.sleep(for: .milliseconds(800))
            if !window.isMiniaturized { failures.append("native minimize failed") }
            window.deminiaturize(nil)
            try? await Task.sleep(for: .milliseconds(800))
            if window.isMiniaturized || !window.isVisible { failures.append("native restore failed") }
            // Exercise AppKit's real full-screen lifecycle: hidden title-bar controls must not
            // reserve sidebar space, and their measured footprint must return on exit.
            for _ in 0..<2 {
                window.toggleFullScreen(nil)
                for _ in 0..<60 {
                    try? await Task.sleep(for: .milliseconds(100))
                    if window.styleMask.contains(.fullScreen), store.windowControls == .zero { break }
                }
                if !window.styleMask.contains(.fullScreen) || store.windowControls != .zero || window.toolbar?.isVisible != false {
                    failures.append("full screen retained title-bar footprint: \(store.windowControls)")
                }
                try? await Task.sleep(for: .seconds(1)) // let the native transition finish before reversing
                window.toggleFullScreen(nil)
                for _ in 0..<60 {
                    try? await Task.sleep(for: .milliseconds(100))
                    if !window.styleMask.contains(.fullScreen), store.windowControls.width > 0, window.toolbar?.isVisible == true { break }
                }
                if window.styleMask.contains(.fullScreen) || store.windowControls.width <= 0 || window.toolbar?.isVisible != true {
                    failures.append("windowed title-bar footprint was not restored")
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            let result = failures.isEmpty ? "PASS: native frosted backdrop, continuous sidebar/settings viewport (DOM resize \(checkedDOMResize ? "checked" : "skipped while occluded or reduced motion")), live process RAM, meeting PiP and controls, host boundaries, rapid Space switches, PiP return, minimize/restore, and full-screen round trips" : "FAIL: " + failures.joined(separator: "; ")
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    private static func checkSweep(report: String) {
        let store = BrowserStore.makePrivate()
        let space = store.activeSpace
        let a = BrowserTab(url: URL(string: "about:blank"), title: "Close me")
        let b = BrowserTab(url: nil, title: "Pinned during animation")
        let c = BrowserTab(url: nil, title: "Moved during animation")
        let pin = BrowserTab(url: nil, title: "Pinned")
        let essential = BrowserTab(url: nil, title: "Essential")
        let nested = BrowserTab(url: nil, title: "Folder tab")
        space.tabs = [a, b, c]
        space.pinnedTabs = [pin]
        space.essentials = [essential]
        space.folders = [TabFolder(name: "Folder", tabs: [nested])]
        space.selectedTabID = a.id
        _ = a.loadedWebView(configuration: space.configuration, delegate: store.delegate)
        _ = pin.loadedWebView(configuration: space.configuration, delegate: store.delegate)
        let captured = Set(space.tabs.map(\.id))
        store.place(b, in: .pinned, at: .max)
        let other = Space(name: "Other", hue: 0.5)
        other.isPrivate = true
        store.spaces.append(other)
        store.move(c, to: other)
        let opened = BrowserTab(url: nil, title: "Opened during animation")
        space.tabs.append(opened)
        store.splitTabIDs[space.id] = a.id
        store.closeUnpinnedTabs(in: space, matching: captured)
        var failures: [String] = []
        if space.tabs.map(\.id) != [opened.id] { failures.append("new tab lost or captured tab retained") }
        if a.isLoaded { failures.append("closed web view retained") }
        if !pin.isLoaded || space.pinnedTabs.map(\.id) != [pin.id, b.id] { failures.append("pins changed") }
        if space.essentials.first?.id != essential.id || space.folders.first?.tabs.first?.id != nested.id {
            failures.append("essential or folder changed")
        }
        if other.tabs.first?.id != c.id { failures.append("another Space changed") }
        if store.splitTabIDs[space.id] != nil { failures.append("stale split") }
        store.reopenClosedTab()
        if store.selectedTab?.id != a.id { failures.append("reopen failed") }
        space.selectedTabID = pin.id
        store.closeUnpinnedTabs(in: space, matching: Set(space.tabs.map(\.id)))
        store.closeUnpinnedTabs(in: space, matching: [])
        if !space.tabs.isEmpty || space.selectedTabID != pin.id { failures.append("empty sweep or pinned selection") }

        let imported = Space(state: SpaceState(other), isPrivate: store.isPrivate)
        if imported.configuration.websiteDataStore.isPersistent || imported.configuration.webExtensionController != nil {
            failures.append("imported private Space has persistent storage or extensions")
        }
        let folder = space.folders[0]
        let foreign = TabFolder(name: "Other Space")
        other.folders.append(foreign)
        store.move(folder, into: foreign)
        if space.folders.first !== folder || !foreign.folders.isEmpty { failures.append("folder crossed Spaces") }

        let page = URL(string: "https://example.test/start")!
        let regular = BrowserTab(url: page)
        store.insert(regular, after: nil, select: true)
        let local = TabFolder(name: "Local")
        space.folders.append(local)
        store.place(regular, in: local)
        regular.url = URL(string: "https://example.test/other")
        store.close(regular)
        if regular.url != page { failures.append("folder pin lost original URL") }

        store.select(pin)
        store.openInSplit(essential)
        store.close(essential)
        if store.splitTabIDs[space.id] != nil { failures.append("unloaded pin still in split") }
        store.openInSplit(essential)
        store.select(essential)
        if store.splitTab(in: space) !== pin { failures.append("selecting right pane lost left pane") }
        store.openInSplit(pin)
        store.close(essential)
        if store.selectedTab !== pin || store.splitTabIDs[space.id] != nil { failures.append("lost surviving pane") }

        store.select(pin)
        store.openInSplit(regular)
        store.openLinkPreview(page, from: regular)
        store.move(regular, to: other)
        if store.linkPreview != nil || store.splitTabIDs[space.id] != nil { failures.append("moved tab left preview or split") }

        let rows = (0..<3).map { BrowserTab(url: page, title: "Row \($0)") }
        space.tabs = rows
        store.select(rows[1])
        store.openInSplit(rows[1])
        if store.splitTab(in: space) !== rows[2] { failures.append("split ignored next tab") }
        let popup = BrowserTab(url: page)
        popup.openerID = rows[1].id
        store.insert(popup, after: rows[1], select: true)
        store.close(popup)
        if store.selectedTab !== rows[1] || store.splitTab(in: space) !== rows[2] {
            failures.append("popup did not restore opener and split")
        }
        let result = failures.isEmpty
            ? "PASS: sweep closes regular tabs, unloads pages, clears split, preserves pins/folders/Spaces/new tabs, supports reopen, isolates private imports, and preserves folder and split state"
            : "FAIL: " + failures.joined(separator: "; ")
        try? result.write(toFile: report, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    private static func checkDeveloperTools(report: String) {
        Task { @MainActor in
            guard let store = PopOutPlayer.debugStore else { return }
            var failures: [String] = []
            func waitFor(_ condition: () -> Bool) async -> Bool {
                for _ in 0..<60 {
                    if condition() { return true }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return false
            }
            let tab = BrowserTab(url: nil, title: "Inspector check")
            store.insert(tab, after: nil, select: true)
            let view = tab.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
            view.loadHTMLString("<title>Inspector check</title><h1 id='sample'>Inspect me</h1><script>window.inspectorCheck = 42; console.log('Inspector ready');</script>", baseURL: nil)
            _ = await waitFor { view.window != nil && !view.isLoading }
            view.window?.makeKeyAndOrderFront(nil)
            view.window?.makeFirstResponder(view)
            NSApp.activate()
            try? await Task.sleep(for: .milliseconds(500))
            let inspector = DeveloperTools.inspector(for: view)
            // SwiftUI refreshes command state when a menu updates; a synthetic key event skips that.
            for menu in NSApp.mainMenu?.items.compactMap({ $0.submenu }) ?? [] { menu.delegate?.menuNeedsUpdate?(menu) }
            try? await Task.sleep(for: .milliseconds(300))
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function], timestamp: 0,
                                         windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                         characters: "\u{F70F}", charactersIgnoringModifiers: "\u{F70F}", isARepeat: false, keyCode: 111)!
            if NSApp.mainMenu?.performKeyEquivalent(with: event) != true { failures.append("F12 menu shortcut not handled") }
            if !(await waitFor { DeveloperTools.flag("isVisible", on: inspector) }) { failures.append("F12 did not open inspector") }
            if !(await waitFor { DeveloperTools.flag("isConnected", on: inspector) }) { failures.append("inspector backend not connected") }
            if !DeveloperTools.run(.console, on: view) { failures.append("console unavailable") }
            if !DeveloperTools.run(.sources, on: view) { failures.append("sources unavailable") }
            if !DeveloperTools.run(.selectElement, on: view) { failures.append("element picker unavailable") }
            if !(await waitFor { DeveloperTools.flag("isElementSelectionActive", on: inspector) }) { failures.append("element picker not active") }
            _ = DeveloperTools.run(.selectElement, on: view)
            // WebKit must own the layout inside the per-tab host when docked.
            if inspector?.responds(to: NSSelectorFromString("attach")) == true { inspector?.perform(NSSelectorFromString("attach")) }
            if !(await waitFor { (tab.pageView?.subviews.count ?? 0) > 1 }) { failures.append("docked inspector missing") }
            let other = BrowserTab(url: nil, title: "Other tab")
            store.insert(other, after: tab, select: true)
            try? await Task.sleep(for: .milliseconds(300))
            store.select(tab)
            try? await Task.sleep(for: .milliseconds(300))
            if tab.pageView?.subviews.contains(where: { $0 is WKWebView && $0 !== view }) != true { failures.append("switching tabs removed inspector") }
            if let host = tab.pageView {
                host.setFrameSize(NSSize(width: host.frame.width - 40, height: host.frame.height - 20))
                try? await Task.sleep(for: .milliseconds(300))
                // Docked, the inspector is a card inset from the panel edges, overlapping the page by the inset.
                let inset = PageHost.inset
                if let card = host.subviews.first(where: { $0 is WKWebView && $0 !== view }) {
                    let overlap = view.frame.intersection(card.frame)
                    if abs(card.frame.minX - inset) > 0.5 || abs(host.bounds.maxX - card.frame.maxX - inset) > 0.5
                        || abs(card.frame.minY - inset) > 0.5 || overlap.height > inset + 0.5 || host.subviews.last !== card {
                        failures.append("docked inspector card misplaced: \(view.frame) / \(card.frame) in \(host.bounds)")
                    }
                }
            }
            // Detached tools must still route to their own page, even with another selected tab.
            if inspector?.responds(to: NSSelectorFromString("detach")) == true { inspector?.perform(NSSelectorFromString("detach")) }
            try? await Task.sleep(for: .milliseconds(500))
            if DeveloperTools.target(for: other) !== view { failures.append("detached inspector targets another page") }
            _ = DeveloperTools.run(.toggle, on: view)
            if !(await waitFor { !DeveloperTools.flag("isVisible", on: inspector) }) { failures.append("toggle did not close inspector") }
            _ = DeveloperTools.run(.toggle, on: view)
            _ = await waitFor { DeveloperTools.flag("isVisible", on: inspector) }
            store.close(tab)
            if !(await waitFor { !DeveloperTools.flag("isVisible", on: inspector) }) { failures.append("closing tab left inspector open") }
            let result = failures.isEmpty ? "PASS: F12, inspector connection, console, debugger, element picker, docking, tab switching, detach routing, close and unload" : "FAIL: " + failures.joined(separator: "; ")
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    /// Presses and double-clicks a text field at the very top of a page, under the transparent title
    /// bar: the page must get the clicks, and the window must neither move nor zoom.
    private static func checkTitlebar(report: String) {
        Task { @MainActor in
            guard let store = PopOutPlayer.debugStore,
                  let window = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }) else {
                try? "FAIL: no main window".write(toFile: report, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            let tab = BrowserTab(url: nil)
            store.commandMode = nil // a fresh session starts on a blank tab with the new-tab field open
            store.insert(tab, after: nil, select: true)
            let webView = tab.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
            webView.loadHTMLString("""
                <input id=q value="hello world" style="position:fixed;top:2px;left:20px;width:300px;height:30px">
                <script>window.log=[];for(const e of ['mousedown','dblclick'])q.addEventListener(e,()=>log.push(e))</script>
                """, baseURL: nil)
            for _ in 0..<80 {
                if (try? await webView.evaluateJavaScript("!!document.getElementById('q')")) as? Bool == true { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            NSApp.activate() // an inactive window spends the first click on activation
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(300))
            let local = NSPoint(x: 60, y: webView.isFlipped ? 16 : webView.bounds.height - 16)
            let point = webView.convert(local, to: nil)
            let hit = window.contentView?.superview?.hitTest(point)
            let before = window.frame
            for clicks in 1...2 {
                @MainActor func event(_ type: NSEvent.EventType) -> NSEvent? {
                    .mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
                }
                guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { continue }
                NSApp.postEvent(up, atStart: false) // ends any window-drag tracking loop the press starts
                window.sendEvent(down)
                try? await Task.sleep(for: .milliseconds(60))
            }
            try? await Task.sleep(for: .milliseconds(800))
            let log = (try? await webView.evaluateJavaScript("log.join(',')")) as? String ?? "?"
            var failures: [String] = []
            if window.frame != before { failures.append("window moved or zoomed \(before) -> \(window.frame)") }
            // macOS won't hand an inactive window the click while the user works in another app.
            if window.isKeyWindow, !log.contains("dblclick") { failures.append("page got [\(log)], hit \(hit.map { String(describing: type(of: $0)) } ?? "nil")") }
            // Dragging the page's input must select text rather than moving the window.
            _ = try? await webView.evaluateJavaScript("q.focus();q.setSelectionRange(0,0)")
            let end = NSPoint(x: point.x + 100, y: point.y)
            @MainActor func dragEvent(_ type: NSEvent.EventType, at location: NSPoint) -> NSEvent? {
                .mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            if let down = dragEvent(.leftMouseDown, at: point),
               let drag = dragEvent(.leftMouseDragged, at: end), let up = dragEvent(.leftMouseUp, at: end) {
                NSApp.postEvent(drag, atStart: false)
                NSApp.postEvent(up, atStart: false)
                window.sendEvent(down)
                try? await Task.sleep(for: .milliseconds(400))
                let selected = (try? await webView.evaluateJavaScript("q.selectionEnd > q.selectionStart")) as? Bool
                if window.isKeyWindow, selected != true { failures.append("page input drag did not select text") }
                if window.frame != before { failures.append("page input drag moved window") }
            }
            // ⌘T opens the floating field only; the tab appears once something is submitted.
            store.commandMode = nil
            let count = store.activeSpace.tabs.count
            store.newTab()
            if store.activeSpace.tabs.count != count || store.commandMode != .newTab { failures.append("⌘T opened a tab before searching") }
            store.submit("example.com")
            if store.activeSpace.tabs.count != count + 1 || store.selectedTab?.url?.host() != "example.com" || store.selectedTab === tab
                || store.commandMode != nil { failures.append("new-tab submit did not open one new tab") }
            let reached = window.isKeyWindow ? "reach the page" : "(window not key: page delivery unchecked)"
            let result = failures.isEmpty ? "PASS: presses under the title bar \(reached); window stays put; ⌘T opens a tab only on submit" : "FAIL: " + failures.joined(separator: "; ")
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    private static func setPreviewSettings(_ section: String) {
        var values = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        values["settings.sidebarTab"] = section
        values["settings.tab"] = section
        UserDefaults.standard.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
    }

    // Exercise the native viewer's Save action with a local PDF and a disposable download folder.
    private static func checkPDF(report: String) async {
        var result = "FAIL: PDF toolbar unavailable"
        defer {
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
        guard let store = PopOutPlayer.debugStore else { return }
        let folder = SessionFile.url.deletingLastPathComponent()
        let defaults = UserDefaults.standard
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain([BrowserSettings.downloadFolderKey: folder.path,
                                    Downloads.askWhereToSaveKey: false], forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        guard BrowserSettings.downloadFolder.path == folder.path,
              !defaults.bool(forKey: Downloads.askWhereToSaveKey) else { return }
        let source = folder.appending(path: "sample.pdf")
        let label = NSTextField(labelWithString: "Eclipse PDF test")
        label.sizeToFit()
        let pdf = label.dataWithPDF(inside: label.bounds)
        do { try pdf.write(to: source, options: .withoutOverwriting) }
        catch { result = "FAIL: PDF fixture failed"; return }
        let tab = BrowserTab(url: source)
        store.commandMode = nil
        store.insert(tab, after: nil, select: true)
        let webView = tab.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
        let save = NSSelectorFromString("saveAction")
        @MainActor func toolbar(_ view: NSView) -> NSView? {
            if String(describing: type(of: view)).contains("PDFHUD"), view.responds(to: save) { return view }
            for child in view.subviews {
                if let found = toolbar(child) { return found }
            }
            return nil
        }
        for _ in 0..<80 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let hud = toolbar(webView), !webView.isLoading else { continue }
            _ = hud.perform(save)
            result = "FAIL: PDF toolbar did not save"
            break
        }
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let item = Downloads.shared.items.first else { continue }
            guard item.state == .finished, item.filename == "sample 2.pdf",
                  (try? Data(contentsOf: item.destination)) == pdf, (try? Data(contentsOf: source)) == pdf
            else { result = "FAIL: PDF bytes or destination changed"; return }
            result = "PASS: native PDF download, original bytes, duplicate name and download history"
            return
        }
    }

    static func scheduleIfRequested() {
        if let report = ProcessInfo.processInfo.environment["BROWSER_PDF_CHECK"], SecureStorage.isTestRun {
            Task {
                try? await Task.sleep(for: .seconds(1))
                await checkPDF(report: report)
            }
            return
        }
        if let report = ProcessInfo.processInfo.environment["BROWSER_TRANSFER_CHECK"], SecureStorage.isTestRun {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { TransferCheck.run(report: report) }
        }
        if let report = ProcessInfo.processInfo.environment["BROWSER_INTERACTION_CHECK"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { InteractionCheck.run(report: report) }
            return
        }
        if let report = ProcessInfo.processInfo.environment["BROWSER_MEDIA_CHECK"],
           let port = ProcessInfo.processInfo.environment["BROWSER_MEDIA_PORT"].flatMap(Int.init),
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MediaCheck.run(report: report, port: port) }
            return
        }
        if let report = ProcessInfo.processInfo.environment["BROWSER_LINK_PREVIEW_CHECK"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { LinkPreviewCheck.run(report: report) }
            return
        }
        // Benchmark aid: BROWSER_SPEEDOMETER=/path/result.txt runs Speedometer 3.1 in a new tab of the
        // throwaway session, writes the score and quits.
        if let report = ProcessInfo.processInfo.environment["BROWSER_SPEEDOMETER"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let store = PopOutPlayer.debugStore else { return }
                let iterations = ProcessInfo.processInfo.environment["BROWSER_SPEEDOMETER_ITERATIONS"] ?? "10"
                let tab = BrowserTab(url: URL(string: "https://browserbench.org/Speedometer3.1/?startAutomatically=true&iterationCount=\(iterations)"))
                store.insert(tab, after: nil, select: true)
                Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        tab.webView?.evaluateJavaScript("document.querySelector('#result-number')?.textContent || ''") { result, _ in
                            guard let score = result as? String, !score.isEmpty else { return }
                            try? score.write(toFile: report, atomically: true, encoding: .utf8)
                            NSApp.terminate(nil)
                        }
                    }
                }
            }
        }

        // Visual aid: BROWSER_INSPECTOR_PREVIEW=docked|window opens a page with its inspector and stays up.
        if let mode = ProcessInfo.processInfo.environment["BROWSER_INSPECTOR_PREVIEW"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let store = PopOutPlayer.debugStore else { return }
                let tab = BrowserTab(url: URL(string: "https://example.com"), title: "")
                store.insert(tab, after: nil, select: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard let view = tab.webView, let inspector = DeveloperTools.inspector(for: view) else { return }
                    DeveloperTools.run(.toggle, on: view)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        inspector.perform(NSSelectorFromString(mode == "window" ? "detach" : "attach"))
                    }
                }
            }
        }

        if let report = ProcessInfo.processInfo.environment["BROWSER_DEVELOPER_CHECK"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { checkDeveloperTools(report: report) }
        }

        if let report = ProcessInfo.processInfo.environment["BROWSER_SWEEP_CHECK"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { checkSweep(report: report) }
        }

        if let report = ProcessInfo.processInfo.environment["BROWSER_TITLEBAR_CHECK"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { checkTitlebar(report: report) }
        }

        if let report = ProcessInfo.processInfo.environment["BROWSER_BLOCKING_CHECK"],
           let port = ProcessInfo.processInfo.environment["BROWSER_BLOCKING_PORT"].flatMap(Int.init),
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            BlockingCheck.run(report: report, port: port)
        }

        if let report = ProcessInfo.processInfo.environment["BROWSER_MOTION_CHECK"],
           ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { checkMotion(report: report) }
        }

        // Measurement aid: BROWSER_CYCLE_TABS=1 selects every tab of the active Space in turn, so each
        // one loads as if the user had clicked through them.
        if ProcessInfo.processInfo.environment["BROWSER_CYCLE_TABS"] == "1", let store = PopOutPlayer.debugStore {
            for (i, tab) in store.activeSpace.allTabs.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(i) * 2.5) { store.select(tab) }
            }
        }
        // Measurement aid: BROWSER_ANIMATE=<n> hides and shows the sidebar, then goes back and forward,
        // n times, so the toolbar animations can be traced (xctrace Animation Hitches / Time Profiler).
        if let count = ProcessInfo.processInfo.environment["BROWSER_ANIMATE"].flatMap(Int.init),
           let store = PopOutPlayer.debugStore {
            // A second page, so Back and Forward have somewhere to go.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                store.selectedTab?.webView?.load(URLRequest(url: URL(string: "https://www.iana.org/help/example-domains")!))
            }
            for i in 0..<count {
                let start = 3 + Double(i) * 6
                for (offset, step) in [(0.0, "toggle"), (1.5, "toggle"), (3.0, "back"), (4.5, "forward")] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + start + offset) {
                        switch step {
                        case "toggle": withAnimation(Theme.motion) { store.isSidebarVisible.toggle() }
                        case "back": store.selectedTab?.webView?.goBack()
                        default: store.selectedTab?.webView?.goForward()
                        }
                    }
                }
            }
        }
        guard let path = ProcessInfo.processInfo.environment["BROWSER_SNAPSHOT"] else { return }
        let delay = Double(ProcessInfo.processInfo.environment["BROWSER_SNAPSHOT_DELAY"] ?? "") ?? 4
        if let swipe = ProcessInfo.processInfo.environment["BROWSER_SWIPE"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 1.2) {
                postSwipe(dx: swipe, end: ProcessInfo.processInfo.environment["BROWSER_SWIPE_END"] != "0")
            }
        }
        if let look = ProcessInfo.processInfo.environment["BROWSER_APPEARANCE"], !look.isEmpty {
            NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua)
        }
        if let tab = ProcessInfo.processInfo.environment["BROWSER_SETTINGS"], !tab.isEmpty {
            let standalone = tab.hasPrefix("window:")
            setPreviewSettings(standalone ? String(tab.dropFirst(7)) : tab)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, delay - 2)) {
                if standalone {
                    guard let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { menu in
                        menu.items.contains { $0.title == String(localized: "Settings…") }
                    }),
                          let index = menu.items.firstIndex(where: { $0.title == String(localized: "Settings…") }) else { return }
                    menu.performActionForItem(at: index)
                } else { PopOutPlayer.debugStore?.library = .settings }
            }
        }
        // BROWSER_LIBRARY=<section>[:<settings section>] opens the sidebar library, e.g. "settings:general".
        if let value = ProcessInfo.processInfo.environment["BROWSER_LIBRARY"], !value.isEmpty {
            let parts = value.split(separator: ":").map(String.init)
            setPreviewSettings(parts.count > 1 ? parts[1] : "")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 1.5) {
                PopOutPlayer.debugStore?.library = LibrarySection(rawValue: parts[0])
            }
        }
        if ProcessInfo.processInfo.environment["BROWSER_PIP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 1.5) {
                guard let root = NSApp.windows.first(where: \.isVisible)?.contentView,
                      let webView = firstWebView(in: root),
                      let tab = PopOutPlayer.debugTab(for: webView) else { return }
                PopOutPlayer.shared.open(tab)
            }
        }
        // BROWSER_SPLIT=1 splits the first two tabs; BROWSER_LIBRARY=<section> opens the Library;
        // BROWSER_READER=1 opens reader view; BROWSER_FIND=<text> searches the page.
        let env = ProcessInfo.processInfo.environment
        DispatchQueue.main.asyncAfter(deadline: .now() + delay - 2.5) {
            guard let store = PopOutPlayer.debugStore else { return }
            if env["BROWSER_SPLIT"] == "1", let other = store.activeSpace.tabs.first(where: { $0.id != store.selectedTab?.id }) {
                store.openInSplit(other)
            }
            if let section = env["BROWSER_LIBRARY"].flatMap(LibrarySection.init(rawValue:)) { store.openLibrary(section) }
            if env["BROWSER_READER"] == "1" { PageTools.toggleReader(store.selectedTab) }
            if env["BROWSER_FIND"] == "1" { store.showFind() }
            if let value = env["BROWSER_LINK_PREVIEW"], let url = URL(string: value),
               let source = store.selectedTab {
                store.openLinkPreview(url, from: source)
            }
        }
        // Fixture-only switches for page-style integration checks.
        if env["BROWSER_SEETHROUGH"] == "1", env["BROWSER_SESSION"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let store = PopOutPlayer.debugStore, let host = store.selectedTab?.url?.host() else { return }
                ElementZapper.shared.setSeeThrough(true, for: host, store: store)
            }
        }
        // BROWSER_ZAP=1 puts the selected tab in remove-elements mode before BROWSER_EVAL runs.
        if ProcessInfo.processInfo.environment["BROWSER_ZAP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 2) {
                if let tab = PopOutPlayer.debugStore?.selectedTab {
                    let mode = ElementZapper.PickMode(rawValue: env["BROWSER_ZAP_MODE"] ?? "") ?? .hide
                    ElementZapper.shared.toggle(tab, mode: mode, store: PopOutPlayer.debugStore)
                }
            }
        }
        if let script = ProcessInfo.processInfo.environment["BROWSER_EVAL"], !script.isEmpty {
            // Runs JS in the visible page and stores the result next to the PNG (out.png.eval.txt).
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 0.8) {
                // Prefer a floating panel's page (picture in picture), else the main window's.
                let roots = NSApp.windows.filter(\.isVisible).sorted { ($0 is NSPanel ? 0 : 1) < ($1 is NSPanel ? 0 : 1) }
                guard let webView = roots.lazy.compactMap({ $0.contentView.flatMap(firstWebView(in:)) }).first else { return }
                webView.evaluateJavaScript(script) { result, error in
                    let text = error.map { "error: \($0)" } ?? String(describing: result ?? "nil")
                    try? text.write(toFile: path + ".eval.txt", atomically: true, encoding: .utf8)
                }
            }
        }
        // BROWSER_MIDDLECLICK=1 middle-clicks the middle of the visible page, after BROWSER_EVAL.
        if ProcessInfo.processInfo.environment["BROWSER_MIDDLECLICK"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 0.5) { postMiddleClick() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            // Floating panels (picture in picture) are written next to the main shot.
            let standalone = env["BROWSER_SETTINGS"]?.hasPrefix("window:") == true
            let main = NSApp.windows.first {
                $0.isVisible && (standalone ? $0.title == String(localized: "Settings") : !($0 is NSPanel) && $0.toolbar != nil)
            }
            for (i, panel) in NSApp.windows.filter({ $0.isVisible && $0 !== main && $0.contentView != nil }).enumerated() {
                // Web content is drawn out of process; cacheDisplay renders it black, so ask WebKit.
                if let webView = panel.contentView as? WKWebView {
                    webView.takeSnapshot(with: nil) { image, _ in
                        guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path + ".panel\(i).png"))
                    }
                    continue
                }
                guard let v = panel.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(filePath: path + ".panel\(i).png"))
            }
            guard let view = main?.contentView?.superview,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            // Window chrome geometry next to the PNG, for checking alignment numerically.
            if let window = NSApp.windows.first(where: \.isVisible),
               let close = window.standardWindowButton(.closeButton), let zoom = window.standardWindowButton(.zoomButton) {
                var info = "windows=\(NSApp.windows.map { "\(type(of: $0)):\($0.title):\($0.isVisible)" })\nclose=\(close.convert(close.bounds, to: nil)) zoom=\(zoom.convert(zoom.bounds, to: nil)) window=\(window.frame.size)"
                for tab in PopOutPlayer.debugStore?.spaces.flatMap(\.allTabs).filter(\.isLoaded) ?? [] {
                    let pid = tab.contentProcessID
                    info += "\npageRAM pid=\(pid ?? 0) bytes=\(pid.flatMap(BrowserTab.residentBytes(processID:)) ?? 0)"
                }
                // Which view would receive a click at these window points (top-left coords)?
                let frame = window.contentView!.superview!
                for p in (ProcessInfo.processInfo.environment["BROWSER_HITTEST"] ?? "").split(separator: ";") {
                    let xy = p.split(separator: ",").compactMap { Double($0) }
                    guard xy.count == 2 else { continue }
                    let hit = frame.hitTest(NSPoint(x: xy[0], y: frame.bounds.height - xy[1]))
                    info += "\nhit \(p): \(hit.map { String(describing: type(of: $0)) } ?? "nil")"
                }
                try? info.write(toFile: path + ".txt", atomically: true, encoding: .utf8)
            }
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
        }
    }

    private static func firstWebView(in view: NSView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        return view.subviews.lazy.compactMap(firstWebView(in:)).first
    }

    /// Feeds a real middle-button click through the app's event queue at the page's centre.
    private static func postMiddleClick() {
        guard let window = NSApp.windows.first(where: \.isVisible), let content = window.contentView,
              let webView = firstWebView(in: content) else { return }
        window.setFrameOrigin(NSScreen.screens[0].frame.origin)
        let center = webView.convert(NSPoint(x: webView.bounds.midX, y: webView.bounds.midY), to: nil)
        let point = CGPoint(x: center.x, y: NSScreen.screens[0].frame.height - center.y)
        for (i, type) in [CGEventType.otherMouseDown, .otherMouseUp].enumerated() {
            guard let cg = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .center)
            else { continue }
            cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
            cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) {
                if let event = NSEvent(cgEvent: cg) { window.sendEvent(event) }
            }
        }
    }

    /// Feeds a synthetic two-finger trackpad swipe through the app's event queue at mid-sidebar.
    private static func postSwipe(dx: Double, end: Bool) {
        guard let window = NSApp.windows.first(where: \.isVisible) else { return }
        // Synthetic events carry no window, so their location is in screen space; park the window
        // at the screen origin to make the two coincide.
        window.setFrameOrigin(NSScreen.screens[0].frame.origin)
        let point = CGPoint(x: 120, y: NSScreen.screens[0].frame.height - window.frame.height / 2)
        let steps = 12
        var phases: [Int64] = [1] + Array(repeating: 2, count: steps)
        if end { phases.append(4) }
        for (i, phase) in phases.enumerated() {
            let step = phase == 2 ? Int32(dx / Double(steps)) : 0
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                   wheel1: 0, wheel2: step, wheel3: 0) else { continue }
            cg.location = point
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.016) {
                if let event = NSEvent(cgEvent: cg) { NSApp.postEvent(event, atStart: false) }
            }
        }
    }
}
#endif
