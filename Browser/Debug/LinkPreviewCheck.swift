#if DEBUG
import AppKit
import WebKit

/// Exercises trusted WebKit input, rather than dispatchEvent (which the production bridge rejects).
enum LinkPreviewCheck {
    static func run(report: String) {
        Task { @MainActor in
            var failures: [String] = []
            let defaults = UserDefaults.standard
            let saved = defaults.object(forKey: LinkPreviewGesture.excludedHostsKey)
            defaults.set([], forKey: LinkPreviewGesture.excludedHostsKey)
            @MainActor func restoreDefaults() {
                if let saved { defaults.set(saved, forKey: LinkPreviewGesture.excludedHostsKey) }
                else { defaults.removeObject(forKey: LinkPreviewGesture.excludedHostsKey) }
            }
            func check(_ condition: Bool, _ message: String) {
                if !condition { failures.append(message) }
            }
            func pause(_ milliseconds: Int = 200) async {
                try? await Task.sleep(for: .milliseconds(milliseconds))
            }
            guard let store = PopOutPlayer.debugStore,
                  let window = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }) else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            let source = BrowserTab(url: nil)
            store.insert(source, after: nil, select: true)
            store.commandMode = nil
            let webView = source.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
            let url = URL(string: "http://127.0.0.1:9/source")!
            webView.loadHTMLString("""
                <html><body style="margin:0;background:#e8edf3;font:24px system-ui">
                <a id="link" href="http://127.0.0.1:9/destination"
                   style="display:block;padding:80px">Press and hold this link</a>
                <script>window.clicks=0; document.addEventListener('click', e => {
                  window.clicks++; if (new URL(e.target.closest('a').href).host === location.host) e.preventDefault();
                });</script></body></html>
                """, baseURL: url)
            for _ in 0..<80 {
                if (try? await webView.evaluateJavaScript("!!document.getElementById('link')")) as? Bool == true { break }
                await pause(100)
            }
            await pause(300)
            // loadHTMLString may report about:blank; the source model still represents this host.
            source.url = url
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(webView)
            await pause(300)
            for _ in 0..<10 where !window.isKeyWindow {
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
                await pause(150)
            }
            check(window.isKeyWindow, "test window did not become key")
            @MainActor func event(_ type: NSEvent.EventType, offset: CGFloat = 0, modifiers: NSEvent.ModifierFlags = []) {
                let local = NSPoint(x: 100 + offset, y: webView.isFlipped ? 100 : webView.bounds.height - 100)
                let point = webView.convert(local, to: nil)
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers,
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
                window.sendEvent(event)
            }
            event(.leftMouseDown)
            await pause(80)
            event(.leftMouseUp)
            await pause()
            check(store.linkPreview == nil, "short click opened a preview")
            let shortClicks = (try? await webView.evaluateJavaScript("window.clicks")) as? Int
            check(shortClicks == 1, "short click did not reach the page")

            event(.leftMouseDown)
            await pause(800)
            event(.leftMouseUp)
            await pause(300)
            check(store.linkPreview != nil, "long click did not open the internal preview")
            check(source.webView === webView && source.url == url, "source page changed")
            check((try? await webView.evaluateJavaScript("window.clicks")) as? Int == shortClicks,
                  "long click also reached the page")

            if let preview = store.linkPreview {
                let page = preview.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
                check(store.tab(for: page) === preview, "preview is missing from delegate lookup")
                let tabs = store.activeSpace.tabs.count
                let windows = NSApp.windows.filter { $0.isVisible }.count
                store.expandLinkPreview()
                await pause(350) // beyond the normal preview close/unload delay
                check(store.linkPreview == nil && store.selectedTab === preview, "expand did not select the preview tab")
                check(store.activeSpace.tabs.count == tabs + 1 && preview.webView === page && preview.isLoaded,
                      "expand recreated or unloaded the page")
                check(NSApp.windows.filter { $0.isVisible }.count == windows, "expand opened a window")
                check(page.navigationDelegate === store.delegate, "expand changed the page delegate")
                check(page.window === window, "expanded page did not attach to the original window: page=\(String(describing: page.window)), host=\(String(describing: preview.pageView?.superview)), selected=\(store.selectedTab === preview)")
                store.close(preview)
                store.select(source)
            }
            await pause()
            event(.leftMouseDown)
            await pause(100)
            event(.leftMouseDragged, offset: 30)
            await pause(650)
            event(.leftMouseUp, offset: 30)
            await pause()
            check(store.linkPreview == nil, "drag opened a preview")

            // Pointer movement alone (including a resting trackpad finger) must not start a hold.
            event(.mouseMoved)
            await pause(700)
            check(store.linkPreview == nil, "hover opened a preview")
            event(.leftMouseDown, modifiers: .shift)
            await pause(700)
            event(.leftMouseUp, modifiers: .shift)
            await pause()
            check(store.linkPreview == nil, "modified long click opened a preview")

            let destination = "https://www.youtube.com/watch?v=preview-test"
            _ = try? await webView.evaluateJavaScript("document.getElementById('link').href = '\(destination)'")
            event(.leftMouseDown)
            await pause(80)
            event(.leftMouseUp)
            await pause(400)
            let externalState = (try? await webView.evaluateJavaScript("JSON.stringify({clicks:window.clicks,href:document.getElementById('link')?.href,selection:String(getSelection())})")) as? String ?? "no document"
            check(store.linkPreview?.url?.host() == "www.youtube.com", "external click did not open a preview: key=\(window.isKeyWindow), eligible=\(LinkPreviewGesture.source(in: webView) != nil), selected=\(store.selectedTab === source), command=\(String(describing: store.commandMode)), page=\(externalState)")
            check(source.url == url, "external click navigated the original page")
            store.closeLinkPreview()
            await pause(250)
            _ = try? await webView.evaluateJavaScript("document.getElementById('link').target = '_blank'")
            let tabs = store.activeSpace.tabs.count
            event(.leftMouseDown)
            await pause(80)
            event(.leftMouseUp)
            await pause(400)
            check(store.linkPreview != nil && store.activeSpace.tabs.count == tabs, "target=_blank escaped the preview: key=\(window.isKeyWindow), eligible=\(LinkPreviewGesture.source(in: webView) != nil), tabs=\(store.activeSpace.tabs.count)/\(tabs)")
            store.closeLinkPreview()
            await pause(250)
            event(.leftMouseDown, modifiers: .command)
            await pause(80)
            event(.leftMouseUp, modifiers: .command)
            await pause(400)
            check(store.linkPreview == nil && store.activeSpace.tabs.count == tabs + 1, "Cmd-click did not stay a background tab")
            if let background = store.activeSpace.tabs.first(where: { $0 !== source }) { store.close(background) }
            _ = try? await webView.evaluateJavaScript("document.getElementById('link').target = ''; document.getElementById('link').href = 'http://127.0.0.1:9/destination'")
            check(!LinkPreviewGesture.changesDomain(from: URL(string: "https://example.com/a")!,
                                                    to: URL(string: "https://www.example.com/b")!), "www alias changed domain")
            check(LinkPreviewGesture.changesDomain(from: URL(string: "https://outlook.office.com")!,
                                                   to: URL(string: destination)!), "Outlook to YouTube did not change domain")
            store.openLinkPreview(URL(string: "https://example.com")!, from: source)
            store.excludeLinkPreviewHost()
            check(defaults.stringArray(forKey: LinkPreviewGesture.excludedHostsKey)?.contains("127.0.0.1") == true,
                  "source host exclusion was not saved")
            event(.leftMouseDown)
            await pause(750)
            event(.leftMouseUp)
            await pause()
            check(store.linkPreview == nil, "excluded host opened a preview")
            store.openLinkPreview(URL(string: "https://example.com")!, from: source)
            store.closeSelectedTab()
            check(store.linkPreview == nil && store.selectedTab === source, "close command closed the original tab")
            let result = failures.isEmpty ? "PASS: short/long clicks, hover and drag cancellation, external links, target=_blank, Cmd-click, exclusion and expansion into the same window"
                : failures.map { "FAIL: " + $0 }.joined(separator: "\n")
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            restoreDefaults()
            NSApp.terminate(nil)
        }
    }
}
#endif
