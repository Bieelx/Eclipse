import Foundation
import Observation

nonisolated struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var url: URL
    var title: String
    var date: Date
    var visits = 1
}

nonisolated struct Bookmark: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var url: URL
    var title: String
    /// "Bookmarks Bar/Work" style path of the folder it came from; empty at the top.
    var folder = ""
    var date = Date()
}

nonisolated struct ArchivedTab: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var url: URL
    var title: String
    var space: String
    var date = Date()
}

/// History, bookmarks and archived tabs: encrypted JSON files next to the session, written in the
/// background a few seconds after the last change. Private windows never record anything.
@Observable
final class Library {
    static let shared = Library()
    static let historyLimit = 20_000, archiveLimit = 500

    private(set) var history: [HistoryEntry] { didSet { searchRevision &+= 1 } }
    private(set) var bookmarks: [Bookmark] { didSet { searchRevision &+= 1 } }
    private(set) var archived: [ArchivedTab]

    private(set) var searchRevision = 0
    @ObservationIgnored private let searchIndex = LibrarySearchIndex()

    @ObservationIgnored private var saveTasks: [String: Task<Void, Never>] = [:]

    nonisolated private static func file(_ name: String) -> URL {
        SessionFile.url.deletingLastPathComponent().appending(path: "\(name).bin")
    }

    private static func load<T: Decodable>(_ name: String) -> [T] {
        SecureStorage.read(file(name)).flatMap { try? JSONDecoder().decode([T].self, from: $0) } ?? []
    }

    private init() {
        history = Self.load("History")
        bookmarks = Self.load("Bookmarks")
        archived = Self.load("Archive")
    }

    private func save<T: Encodable & Sendable>(_ name: String, _ value: [T]) {
        saveTasks[name]?.cancel()
        saveTasks[name] = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                do { try SecureStorage.write(try JSONEncoder().encode(value), to: Self.file(name)) }
                catch { NSLog("%@", "Saving \(name) failed: \(error)") }
            }.value
        }
    }

    // MARK: History

    static func isRecordable(_ url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https" || scheme == "file"
    }

    /// One entry per URL: a revisit moves it to the top and counts the visit.
    func record(_ url: URL, title: String) {
        guard Self.isRecordable(url) else { return }
        var entry = HistoryEntry(url: url, title: title, date: Date())
        if let i = history.firstIndex(where: { $0.url == url }) {
            entry = history.remove(at: i)
            entry.date = Date()
            entry.visits += 1
            if !title.isEmpty { entry.title = title }
        }
        history.insert(entry, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        save("History", history)
    }

    /// Late titles (single-page apps set them after load) update the newest entry for the URL.
    func updateTitle(_ title: String, for url: URL) {
        guard !title.isEmpty, let i = history.prefix(20).firstIndex(where: { $0.url == url }),
              history[i].title != title else { return }
        history[i].title = title
        save("History", history)
    }

    func remove(_ entry: HistoryEntry) {
        history.removeAll { $0.id == entry.id }
        save("History", history)
    }

    /// Everything since `date` (`.distantPast` clears it all).
    func clearHistory(since date: Date = .distantPast) {
        history.removeAll { $0.date >= date }
        save("History", history)
    }

    /// Merges imported visits, keeping the newest date and the larger visit count per URL.
    func importHistory(_ entries: [HistoryEntry]) {
        var byURL = Dictionary(history.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        for entry in entries where Self.isRecordable(entry.url) {
            if var existing = byURL[entry.url] {
                existing.date = max(existing.date, entry.date)
                existing.visits = max(existing.visits, entry.visits)
                if existing.title.isEmpty { existing.title = entry.title }
                byURL[entry.url] = existing
            } else {
                byURL[entry.url] = entry
            }
        }
        history = Array(byURL.values.sorted { $0.date > $1.date }.prefix(Self.historyLimit))
        save("History", history)
    }

    // MARK: Bookmarks

    func isBookmarked(_ url: URL?) -> Bool { url.map { u in bookmarks.contains { $0.url == u } } ?? false }

    func toggleBookmark(url: URL, title: String) {
        if isBookmarked(url) { bookmarks.removeAll { $0.url == url } } else {
            bookmarks.insert(Bookmark(url: url, title: title), at: 0)
        }
        save("Bookmarks", bookmarks)
    }

    func remove(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        save("Bookmarks", bookmarks)
    }

    /// Adds imported bookmarks that aren't there yet (same URL in the same folder).
    func importBookmarks(_ list: [Bookmark]) -> Int {
        let known = Set(bookmarks.map { "\($0.folder)\n\($0.url.absoluteString)" })
        let fresh = list.filter { !known.contains("\($0.folder)\n\($0.url.absoluteString)") }
        bookmarks.append(contentsOf: fresh)
        save("Bookmarks", bookmarks)
        return fresh.count
    }

    // MARK: Archive

    func archive(_ tab: BrowserTab, space: String) {
        guard let url = tab.url else { return }
        archived.insert(ArchivedTab(url: url, title: tab.displayTitle, space: space), at: 0)
        if archived.count > Self.archiveLimit { archived.removeLast(archived.count - Self.archiveLimit) }
        save("Archive", archived)
    }

    func remove(_ item: ArchivedTab) {
        archived.removeAll { $0.id == item.id }
        save("Archive", archived)
    }

    func clearArchive() {
        archived = []
        save("Archive", archived)
    }

    // MARK: Search

    nonisolated struct Match: Identifiable, Hashable, Sendable {
        enum Kind: Sendable { case bookmark, history }
        let kind: Kind
        let url: URL
        let title: String
        var id: String { url.absoluteString }
    }

    /// Rank the complete library before limiting; never let URL-path noise hide a relevant page.
    func search(_ query: String, limit: Int) async -> [Match] {
        while !Task.isCancelled {
            let revision = searchRevision
            let matches = await searchIndex.search(query, limit: limit, revision: revision,
                                                   bookmarks: bookmarks, history: history)
            guard !Task.isCancelled else { return [] }
            if revision == searchRevision { return matches }
        }
        return []
    }
}

/// In-memory only: prepares changed pages off the main actor and reuses them across keystrokes.
/// The encrypted history files remain the source of truth; deleted pages leave the next revision.
private actor LibrarySearchIndex {
    private struct Entry {
        let match: Library.Match
        let page: CommandRanking.Page
        let usage: Double
    }
    private var revision: Int?
    private var entries: [Entry] = []
    private var lastWords: [String] = []
    private var lastCandidates: [Int] = []

    func search(_ query: String, limit: Int, revision: Int,
                bookmarks: [Bookmark], history: [HistoryEntry]) -> [Library.Match] {
        guard limit > 0, !Task.isCancelled else { return [] }
        if self.revision != revision {
            let previous = Dictionary(entries.map { ($0.match.url, $0) }, uniquingKeysWith: { a, _ in a })
            var updated: [Entry] = [], seen = Set<URL>()
            let now = Date()
            let visits = Dictionary(history.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
            func append(_ match: Library.Match, visits: Int, date: Date) {
                guard seen.insert(match.url).inserted else { return }
                let old = previous[match.url]
                let page: CommandRanking.Page
                if let old, old.match.title == match.title { page = old.page }
                else { page = CommandRanking.Page(title: match.title, url: match.url) }
                let usage = log2(Double(max(1, visits)) + 1) * 4 + min(date, now).timeIntervalSinceReferenceDate / 604_800
                updated.append(Entry(match: match, page: page, usage: usage))
            }
            for bookmark in bookmarks {
                guard !Task.isCancelled else { return [] }
                let visit = visits[bookmark.url]
                append(.init(kind: .bookmark, url: bookmark.url, title: bookmark.title),
                       visits: visit?.visits ?? 1, date: visit?.date ?? bookmark.date)
            }
            for visit in history {
                guard !Task.isCancelled else { return [] }
                append(.init(kind: .history, url: visit.url, title: visit.title), visits: visit.visits, date: visit.date)
            }
            // Pre-sort tie breakers once per revision, not for every matching page on every key.
            entries = updated.sorted {
                if $0.match.kind != $1.match.kind { return $0.match.kind == .bookmark }
                return $0.usage > $1.usage
            }
            self.revision = revision
            lastWords = []; lastCandidates = []
        }
        let words = CommandRanking.words(query)
        if words.isEmpty {
            lastWords = []; lastCandidates = []
            return entries.prefix(limit).map(\.match)
        }
        // Extending the last word or adding another can only narrow the previous result set.
        let narrows = !lastWords.isEmpty && words.count >= lastWords.count
            && zip(words, lastWords).enumerated().allSatisfy { offset, pair in
                offset == lastWords.count - 1 ? pair.0.hasPrefix(pair.1) : pair.0 == pair.1
            }
        let candidates = narrows ? lastCandidates : Array(entries.indices)
        var matched: [Int] = []
        var best: [(index: Int, relevance: Int)] = []
        for index in candidates {
            guard !Task.isCancelled else { return [] }
            let entry = entries[index]
            guard let relevance = entry.page.score(words) else { continue }
            matched.append(index)
            if best.count == limit, let last = best.last, relevance <= last.relevance { continue }
            // ponytail: bounded insertion suits 6–30 rows; use a heap if result limits grow.
            let position = best.firstIndex { relevance > $0.relevance } ?? best.endIndex
            if position < limit {
                best.insert((index, relevance), at: position)
                if best.count > limit { best.removeLast() }
            }
        }
        lastWords = words; lastCandidates = matched
        return best.map { entries[$0.index].match }
    }
}

// MARK: Archiving old tabs

enum ArchiveAfter: Int, CaseIterable, Identifiable {
    case never = 0, twelveHours = 12, day = 24, week = 168

    static let key = "settings.archiveAfterHours"
    var id: Int { rawValue }

    static var current: ArchiveAfter { ArchiveAfter(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .never }

    var title: LocalizedStringResource {
        switch self {
        case .never: "Never"
        case .twelveHours: "After 12 hours"
        case .day: "After 1 day"
        case .week: "After 1 week"
        }
    }
}

extension BrowserStore {
    /// Regular tabs untouched for the chosen time go to the Library's archive (pins and Essentials never do).
    func archiveOldTabs() {
        let hours = ArchiveAfter.current.rawValue
        guard !isPrivate, hours > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(hours) * 3600)
        for space in spaces {
            for tab in space.tabs where tab.id != space.selectedTabID && !tab.keepsAlive && tab.lastActive < cutoff
                && tab.url != nil && splitTabIDs[space.id] != tab.id {
                Library.shared.archive(tab, space: space.name)
                close(tab)
            }
        }
    }

    /// Opens a URL from the Library in a new tab of the active Space.
    func open(_ url: URL) {
        insert(BrowserTab(url: url), after: selectedTab, select: true)
        commandMode = nil
    }
}
