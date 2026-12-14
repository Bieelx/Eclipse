#if DEBUG
import AppKit
import WebKit

enum InteractionCheck {
    static func run(report: String) {
        Task { @MainActor in
            guard let store = PopOutPlayer.debugStore else { return }
            var failures: [String] = []
            let library = Library.shared
            library.clearHistory()
            let entries = (0..<Library.historyLimit).map {
                HistoryEntry(url: URL(string: "https://example.test/\($0)")!,
                             title: "History page \($0)", date: Date())
            }
            library.importHistory(entries)
            var heartbeat = false
            let searchStart = ContinuousClock.now
            let search = Task { @MainActor in
                let results = await library.search("no-such-page", limit: 30)
                if !heartbeat { failures.append("history search blocked the main actor") }
                if !results.isEmpty { failures.append("unmatched history returned results") }
            }
            Task { @MainActor in heartbeat = true }
            await search.value
            let searchDuration = searchStart.duration(to: .now)
            if searchDuration > .milliseconds(500) { failures.append("20,000-entry history search took \(searchDuration)") }
            let matches = await library.search("History page", limit: 6)
            if matches.count != 6 { failures.append("history result limit changed") }
            var warmDuration = Duration.zero
            for query in ["h", "hi", "his", "hist", "history", "history p", "history page", "history page 19", "h", "no-such-page"] {
                let start = ContinuousClock.now
                let answer = await library.search(query, limit: 30)
                warmDuration = max(warmDuration, start.duration(to: .now))
                let expected = query == "no-such-page" ? 0 : 30
                if answer.count != expected { failures.append("incremental/backspace results incorrect for \(query)") }
            }
            if warmDuration > .milliseconds(100) { failures.append("warm history lookup took \(warmDuration)") }
            if await library.search("", limit: 6).count != 6 { failures.append("empty command field lost start sites") }
            if !(await library.search("history", limit: 0)).isEmpty { failures.append("zero limit returned results") }
            let cancelled = Task { await library.search("history", limit: 30) }
            cancelled.cancel()
            if !(await cancelled.value).isEmpty { failures.append("cancelled query published results") }

            // A relevant older host must survive hundreds of recent matches buried in URL paths.
            library.clearHistory()
            let target = HistoryEntry(url: URL(string: "https://needle.test")!, title: "Relatório de Saúde",
                                      date: Date().addingTimeInterval(-86_400), visits: 20)
            library.importHistory((0..<300).map {
                HistoryEntry(url: URL(string: "https://noise.test/needle/\($0)")!, title: "Unrelated page", date: Date())
            } + [target])
            let relevant = await library.search("needle", limit: 6)
            if relevant.first?.url != target.url { failures.append("relevant older host lost before ranking") }
            if relevant.contains(where: { $0.url.host() == "noise.test" }) { failures.append("URL path noise in command results") }
            if await library.search("relatorio saude", limit: 6).first?.url != target.url {
                failures.append("accent-insensitive history search failed")
            }
            library.remove(target)
            if !(await library.search("needle", limit: 6)).isEmpty { failures.append("deleted history remained in search") }
            library.toggleBookmark(url: target.url, title: "Relatório de Saúde")
            if await library.search("relatorio", limit: 6).first?.kind != .bookmark {
                failures.append("new bookmark missing from index")
            }
            library.toggleBookmark(url: target.url, title: "Relatório de Saúde")
            if !(await library.search("relatorio", limit: 6)).isEmpty { failures.append("removed bookmark remained in index") }
            library.clearHistory()
            let now = Date()
            let frequent = HistoryEntry(url: URL(string: "https://portal-frequent.test")!, title: "Portal", date: now, visits: 20)
            let recent = HistoryEntry(url: URL(string: "https://portal-recent.test")!, title: "Portal", date: now, visits: 1)
            let old = HistoryEntry(url: URL(string: "https://portal-old.test")!, title: "Portal", date: now.addingTimeInterval(-604_800), visits: 1)
            library.importHistory([old, recent, frequent])
            if await library.search("portal", limit: 3).map(\.url) != [frequent.url, recent.url, old.url] {
                failures.append("frequency/recency ranking changed")
            }
            library.record(recent.url, title: "Updated health dashboard")
            if await library.search("updated health", limit: 3).first?.url != recent.url {
                failures.append("changed history title missing from index")
            }
            library.clearHistory()
            if !(await library.search("portal", limit: 3)).isEmpty { failures.append("cleared history remained in index") }

            // A receive-only call can have neither local capture nor a playing element yet.
            store.commandMode = nil
            let meeting = BrowserTab(url: URL(string: "about:blank"))
            store.insert(meeting, after: nil, select: true)
            let webView = meeting.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
            try? await Task.sleep(for: .milliseconds(500))
            meeting.url = URL(string: "https://teams.cloud.microsoft/v2/")
            let other = BrowserTab(url: URL(string: "about:blank"))
            store.insert(other, after: meeting, select: true)
            try? await Task.sleep(for: .milliseconds(500))
            if !meeting.keepsAlive { failures.append("silent meeting not kept alive") }
            if webView.window == nil { failures.append("silent meeting detached from window") }
            await store.unloadIdleTabs(olderThan: 0)
            if !meeting.isLoaded { failures.append("silent meeting unloaded") }
            meeting.url = URL(string: "https://teams.microsoft.com.example.org/")
            if meeting.keepsAlive { failures.append("lookalike meeting host kept alive") }

            // Simulate a quick quit and WebKit discarding session cookies between launches.
            let dataStore = store.activeSpace.configuration.websiteDataStore
            let cookies = dataStore.httpCookieStore
            let cookie = HTTPCookie(properties: [.domain: "login.example.test", .path: "/",
                                                 .name: "session", .value: "synthetic", .secure: "TRUE"])!
            await SessionCookies.ready(dataStore)
            await cookies.setCookie(cookie)
            await SessionCookies.flushOnQuit()
            await cookies.deleteCookie(cookie)
            let blank = BrowserTab(url: nil)
            let view = blank.loadedWebView(configuration: store.activeSpace.configuration, delegate: store.delegate)
            blank.load(URL(string: "about:blank")!)
            for _ in 0..<40 {
                if view.url != nil && !view.isLoading { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            let restored = await cookies.allCookies().first { $0.domain == cookie.domain && $0.name == cookie.name }
            if restored?.value != cookie.value || restored?.isSecure != true {
                failures.append("blank tab lost session after quick quit")
            }
            if let restored { await cookies.deleteCookie(restored) }
            await SessionCookies.flushOnQuit()
            await SessionCookies.ready(dataStore)
            if await cookies.allCookies().contains(where: { $0.domain == cookie.domain && $0.name == cookie.name }) {
                failures.append("signed-out session restored")
            }

            let result = failures.isEmpty
                ? "PASS: 20,000-entry search (cold: \(searchDuration), worst warm: \(warmDuration)); main actor heartbeat; ranking before limits; accents; frequency/recency; cancellation; index invalidation; meetings; session restore and sign-out"
                : "FAIL: " + failures.joined(separator: "; ") + "; cold: \(searchDuration); worst warm: \(warmDuration)"
            try? result.write(toFile: report, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}
#endif
