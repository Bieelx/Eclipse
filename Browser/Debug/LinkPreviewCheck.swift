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
            func restoreDefaults() {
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
            func event(_ type: NSEvent.EventType, offset: CGFloat = 0, modifiers: NSEvent.ModifierFlags = []) {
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
            check(store.linkPreview == nil, "held mouse button opened an internal link preview")
            check(source.webView === webView && source.url == url, "source page changed")
            check((try? await webView.evaluateJavaScript("window.clicks")) as? Int == (shortClicks ?? 0) + 1,
                  "held mouse button swallowed the normal click")

            guard let sensor = webView as? LinkPreviewWebView else { return }
            sensor.hoveredLink = URL(string: "http://127.0.0.1:9/destination")!
            sensor.hoveredPage = webView.url
            sensor.trackContact(count: 0, position: nil)
            sensor.trackContact(count: 1, position: NSPoint(x: 20, y: 20))
            await pause(700)
            check(store.linkPreview != nil, "stationary contact did not open the internal link preview")
            sensor.trackContact(count: 0, position: nil)

            if let preview = store.linkPreview {
                let page = preview.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
                check(store.tab(for: page) === preview, "preview is missing from delegate lookup")
                let id = store.detachLinkPreview()
                let detached = id.flatMap { LinkPreviewWindows.stores[$0] }
                check(detached?.selectedTab === preview && preview.webView === page, "detach recreated the page")
                check(detached?.activeSpace.configuration.websiteDataStore === store.activeSpace.configuration.websiteDataStore,
                      "detach changed the website profile")
                check(detached?.persistsSession == false && BrowserStore.main === store, "detach replaced the main session")
                detached?.closeAll()
                if let id { LinkPreviewWindows.stores.removeValue(forKey: id) }
            }
            await pause()
            event(.leftMouseDown)
            await pause(100)
            event(.leftMouseDragged, offset: 30)
            await pause(650)
            event(.leftMouseUp, offset: 30)
            await pause()
            check(store.linkPreview == nil, "drag opened a preview")

            sensor.trackContact(count: 1, position: NSPoint(x: 20, y: 20))
            await pause(100)
            sensor.trackContact(count: 0, position: nil)
            await pause(600)
            check(store.linkPreview == nil, "lifting a finger did not cancel the hold")
            sensor.trackContact(count: 2, position: NSPoint(x: 20, y: 20))
            sensor.trackContact(count: 1, position: NSPoint(x: 20, y: 20))
            await pause(650)
            check(store.linkPreview == nil, "two-finger scroll became a hold")
            sensor.trackContact(count: 0, position: nil)

            let destination = "https://www.youtube.com/watch?v=preview-test"
            _ = try? await webView.evaluateJavaScript("document.getElementById('link').href = '\(destination)'")
            event(.leftMouseDown)
            await pause(80)
            event(.leftMouseUp)
            await pause(400)
            check(store.linkPreview?.url?.host() == "www.youtube.com", "external click did not open a preview")
            check(source.url == url, "external click navigated the original page")
            store.closeLinkPreview()
            await pause(250)
            _ = try? await webView.evaluateJavaScript("document.getElementById('link').target = '_blank'")
            let tabs = store.activeSpace.tabs.count
            event(.leftMouseDown)
            await pause(80)
            event(.leftMouseUp)
            await pause(400)
            check(store.linkPreview != nil && store.activeSpace.tabs.count == tabs, "target=_blank escaped the preview")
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
            sensor.hoveredLink = URL(string: destination)
            sensor.hoveredPage = webView.url
            sensor.trackContact(count: 1, position: NSPoint(x: 20, y: 20))
            await pause(650)
            sensor.trackContact(count: 0, position: nil)
            check(store.linkPreview == nil, "excluded host accepted trackpad contact")
            store.openLinkPreview(URL(string: "https://example.com")!, from: source)
            store.closeSelectedTab()
            check(store.linkPreview == nil && store.selectedTab === source, "close command closed the original tab")
            let result = failures.isEmpty ? "PASS: internal clicks, trackpad hold/cancellation, external links, target=_blank, Cmd-click, exclusion and detach"
                : failures.map { "FAIL: " + $0 }.joined(separator: "\n")
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            restoreDefaults()
            NSApp.terminate(nil)
        }
    }
}
#endif
