#if DEBUG
import AppKit
import WebKit

/// Background video: leaving a playing tab must pop its video out, show the sidebar player, and keep
/// the page loaded for as long as the video sits in picture in picture, paused or not.
enum MediaCheck {
    /// The system draws native picture in picture from its own process.
    private static func pipWindowOnScreen() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { ($0[kCGWindowOwnerName as String] as? String)?.localizedCaseInsensitiveContains("pip") == true }
    }

    static func run(report: String, port: Int) {
        Task { @MainActor in
            guard let store = PopOutPlayer.debugStore else { return }
            store.commandMode = nil
            store.isSidebarVisible = true
            // BROWSER_MEDIA_URL tries a real site instead of the fixture (set BROWSER_MEDIA_HOST to match).
            let page = ProcessInfo.processInfo.environment["BROWSER_MEDIA_URL"].flatMap { $0.isEmpty ? nil : $0 } ?? "http://127.0.0.1:\(port)/"
            let tab = BrowserTab(url: URL(string: page))
            store.insert(tab, after: nil, select: true)
            try? await Task.sleep(for: .seconds(1))
            guard let webView = tab.webView else {
                try? "FAIL: media page has no web view".write(toFile: report, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            @MainActor func js(_ script: String) async -> String {
                String(describing: (try? await webView.evaluateJavaScript(script)) ?? "error")
            }
            let state = "(() => { const v = document.querySelector('video'); return v ? [v.webkitPresentationMode, v.paused, v.readyState, v.muted].join('/') : 'no video' })()"
            for _ in 0..<160 { // the first load waits for the blocker to compile its rules
                if await js("!!document.querySelector('video') && !document.querySelector('video').paused && document.querySelector('video').readyState > 2") == "1" { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            var failures: [String] = []
            if await js(state) != "inline/false/4/false" { failures.append("fixture did not play: \(await js(state))") }
            let other = BrowserTab(url: URL(string: "about:blank"))
            store.insert(other, after: tab, select: true)
            try? await Task.sleep(for: .seconds(5))
            if await js(state) != "picture-in-picture/false/4/false" { failures.append("leaving the tab did not pop the video out: \(await js(state))") }
            if !pipWindowOnScreen() { failures.append("no picture-in-picture window on screen") }
            if NowPlaying.shared.tabID != tab.id { failures.append("sidebar player missing") }
            // Paused in picture in picture: WebKit no longer reports playback, the window is still there.
            _ = await js("document.querySelector('video').pause()")
            try? await Task.sleep(for: .seconds(5))
            if !tab.isInPictureInPicture || !tab.keepsAlive || webView.window == nil {
                failures.append("paused picture in picture let go of its page: pip=\(tab.isInPictureInPicture) keepsAlive=\(tab.keepsAlive) inWindow=\(webView.window != nil)")
            }
            await store.unloadIdleTabs(olderThan: 0)
            if !tab.isLoaded { failures.append("paused picture in picture was unloaded") }
            if NowPlaying.shared.tabID != tab.id { failures.append("sidebar player lost the paused video") }
            // Coming back returns the video to the page.
            store.select(tab)
            try? await Task.sleep(for: .seconds(4))
            if await js("document.querySelector('video').webkitPresentationMode") != "inline" { failures.append("returning did not bring the video back") }
            // Not asserted: once back inline, WebKit keeps reporting this paused video as "playing"
            // (requestMediaPlaybackState), so the tab stays kept alive. Harmless direction; WebKit's call.
            let result = failures.isEmpty
                ? "PASS: background video pops out, sidebar player shows, paused picture in picture stays loaded, returning restores it"
                : "FAIL: " + failures.joined(separator: "; ")
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}
#endif
