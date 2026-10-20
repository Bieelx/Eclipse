import Foundation
import Observation
import WebKit

/// Shared declarative protection. Controllers are weakly registered, including popup and private views.
@Observable @MainActor
final class TrackerBlocker {
    static let blockTrackersKey = "settings.blockTrackers"
    static let shared: TrackerBlocker = {
        let directory = SessionFile.url.deletingLastPathComponent().appending(path: "ContentBlocking", directoryHint: .isDirectory)
        #if DEBUG
        if ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil {
            let name = "eclipse.blocking.fixture." + BlockingRules.digest(Data(directory.path.utf8))
            return TrackerBlocker(defaults: UserDefaults(suiteName: name)!, directory: directory)
        }
        #endif
        return TrackerBlocker(defaults: .standard, directory: directory)
    }()

    struct Settings: Codable {
        var enabled = true
        var ads = true
        var trackers = true
        /// Optional so settings saved before this list existed still decode; nil means on.
        var ublock: Bool?
        var hideCosmetic = true
        var automaticUpdates = true
        var disabledSites: [String] = []
        var customDomains: [String] = []
    }

    private(set) var settings: Settings
    private(set) var isWorking = false
    private(set) var isReady = false
    private(set) var errorMessage: String?
    private(set) var counts: [String: Int] = [:]
    private(set) var version = BlockingRules.bundledVersion
    private(set) var updatedAt: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let ruleStore: WKContentRuleListStore
    @ObservationIgnored private var lists: [String: WKContentRuleList] = [:]
    @ObservationIgnored private let controllers = NSHashTable<WKUserContentController>.weakObjects()
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var updateLoop: Task<Void, Never>?
    @ObservationIgnored private var lastAttempt = Date.distantPast

    init(defaults: UserDefaults, directory: URL) {
        self.defaults = defaults
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ruleStore = WKContentRuleListStore(url: directory)
        settings = defaults.data(forKey: "blocking.settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
            ?? Settings(enabled: defaults.object(forKey: Self.blockTrackersKey) as? Bool ?? true)
    }

    var activeRuleCount: Int {
        guard settings.enabled, isReady else { return 0 }
        return BlockingFilter.allCases.filter(isOn).reduce(settings.customDomains.count) { $0 + counts[$1.rawValue, default: 0] }
    }

    func isOn(_ filter: BlockingFilter) -> Bool {
        switch filter {
        case .ads: settings.ads
        case .trackers: settings.trackers
        case .ublock: settings.ublock ?? true
        }
    }

    /// Whether the page fixes in blocking-scriptlets.js run for a page whose top frame is `host`.
    func runsScriptlets(onTopHost host: String) -> Bool {
        settings.enabled && isOn(.ublock) && !BlockingRules.matches(host, domains: settings.disabledSites)
    }

    func setup(with store: BrowserStore) async {
        for space in store.spaces { apply(to: space) }
        await prepare()
        if updateLoop == nil {
            updateLoop = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.updateIfNeeded()
                    do { try await Task.sleep(for: .seconds(6 * 60 * 60)) } catch { return }
                }
            }
        }
    }

    func apply(to space: Space) { install(on: space.configuration.userContentController) }

    func install(on controller: WKUserContentController) {
        guard !controllers.contains(controller) else { return }
        controllers.add(controller)
        applyRules(to: controller)
        // Page fixes (YouTube, Outlook) run in the page world to reach its fetch/JSON. The script
        // returns at once on other hosts, and asks here whether it may act, so switches need no reinstall.
        if let source = Self.scriptletSource {
            controller.addScriptMessageHandler(scriptletGate, contentWorld: .page, name: "eclipseShield")
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
    }

    @ObservationIgnored private lazy var scriptletGate = ScriptletGate(blocker: self)
    private static let scriptletSource = Bundle.main.url(forResource: "blocking-scriptlets", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    private func applyRules(to controller: WKUserContentController) {
        for list in lists.values { controller.remove(list) }
        guard settings.enabled else { return }
        for (key, list) in lists where BlockingFilter(rawValue: key).map(isOn) ?? true { controller.add(list) }
    }

    /// Every initial navigation awaits the same task, so restored tabs do not race list compilation.
    func prepare() async {
        if let preparation { await preparation.value; return }
        guard !isReady else { return }
        let task = Task { await rebuild() }
        preparation = task
        await task.value
        preparation = nil
    }

    func setEnabled(_ enabled: Bool, in store: BrowserStore? = nil) {
        settings.enabled = enabled
        saveSettings()
        refreshControllers()
    }

    func setFilter(_ filter: BlockingFilter, enabled: Bool) {
        switch filter {
        case .ads: settings.ads = enabled
        case .trackers: settings.trackers = enabled
        case .ublock: settings.ublock = enabled
        }
        saveSettings()
        refreshControllers()
    }

    func setAutomaticUpdates(_ enabled: Bool) {
        settings.automaticUpdates = enabled
        saveSettings()
        if enabled { Task { await updateIfNeeded() } }
    }

    func setSite(_ host: String, enabled: Bool) async {
        guard let host = BlockingRules.host(host) else { errorMessage = BlockingRules.Failure.invalidSite.localizedDescription; return }
        var sites = settings.disabledSites
        if enabled {
            // Remove the parent exception too, otherwise this host would still be exempt.
            sites.removeAll { host == $0 || host.hasSuffix("." + $0) }
        } else if !BlockingRules.matches(host, domains: sites) { sites.append(host) }
        await rebuild(disabledSites: sites.sorted())
    }

    func setCosmetic(_ enabled: Bool) async { await rebuild(hideCosmetic: enabled) }

    func saveCustomDomains(_ text: String) async {
        do { await rebuild(customDomains: try BlockingRules.domains(text)) }
        catch { errorMessage = error.localizedDescription }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: "blocking.settings") }
        defaults.set(settings.enabled, forKey: Self.blockTrackersKey)
    }

    private func refreshControllers() {
        for controller in controllers.allObjects { applyRules(to: controller) }
    }

    private func rebuild(snapshot replacement: BlockingSnapshot? = nil, disabledSites: [String]? = nil,
                         hideCosmetic: Bool? = nil, customDomains: [String]? = nil) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        let sites = disabledSites ?? settings.disabledSites
        let cosmetic = hideCosmetic ?? settings.hideCosmetic
        let custom = customDomains ?? settings.customDomains
        let cache = directory.appending(path: "lists.plist")
        let bundled = Dictionary(uniqueKeysWithValues: BlockingFilter.allCases.compactMap { filter in
            Bundle.main.url(forResource: "blocking-" + filter.rawValue, withExtension: "json").map { (filter.rawValue, $0) }
        })
        do {
            let (source, prepared) = try await Task.detached(priority: .utility) {
                func bundledSnapshot() throws -> BlockingSnapshot {
                    var data: [String: Data] = [:]
                    for filter in BlockingFilter.allCases {
                        guard let url = bundled[filter.rawValue] else { throw BlockingRules.Failure.invalidList }
                        data[filter.rawValue] = try Data(contentsOf: url)
                    }
                    return BlockingSnapshot(lists: data, version: BlockingRules.bundledVersion, updatedAt: nil)
                }
                func prepareSnapshot(_ source: BlockingSnapshot) throws -> [String: BlockingRules.Prepared] {
                    var prepared: [String: BlockingRules.Prepared] = [:]
                    for filter in BlockingFilter.allCases {
                        guard let data = source.lists[filter.rawValue] else { throw BlockingRules.Failure.invalidList }
                        prepared[filter.rawValue] = try BlockingRules.prepare(data, disabledSites: sites, hideCosmetic: cosmetic,
                                                                              extra: filter == .ublock ? BlockingRules.builtin : [])
                    }
                    prepared["custom"] = try BlockingRules.custom(domains: custom, disabledSites: sites)
                    return prepared
                }
                var source: BlockingSnapshot
                let cacheSize = (try? cache.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max
                if let replacement { source = replacement }
                else if cacheSize <= BlockingRules.maxBytes * 2 + 4096, let data = try? Data(contentsOf: cache),
                        var cached = try? PropertyListDecoder().decode(BlockingSnapshot.self, from: data) {
                    // A cache from before a list was added borrows that list from the bundle.
                    for filter in BlockingFilter.allCases where cached.lists[filter.rawValue] == nil {
                        if let url = bundled[filter.rawValue], let data = try? Data(contentsOf: url) { cached.lists[filter.rawValue] = data }
                    }
                    source = cached
                }
                else { source = try bundledSnapshot() }
                do { return (source, try prepareSnapshot(source)) }
                catch {
                    guard replacement == nil else { throw error }
                    // A corrupt local cache must not prevent offline startup with the bundled lists.
                    source = try bundledSnapshot()
                    return (source, try prepareSnapshot(source))
                }
            }.value
            var next: [String: WKContentRuleList] = [:]
            for key in prepared.keys.sorted() {
                let item = prepared[key]!
                let identifier = "eclipse-blocking-v2-" + key + "-" + item.fingerprint
                if let cached = try? await ruleStore.contentRuleList(forIdentifier: identifier) { next[key] = cached }
                else {
                    guard let compiled = try await ruleStore.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: item.json)
                    else { throw BlockingRules.Failure.invalidList }
                    next[key] = compiled
                }
            }
            // Commit only after ALL lists compile and the replacement is safely on disk.
            if replacement != nil {
                try await Task.detached(priority: .utility) {
                    let encoder = PropertyListEncoder()
                    encoder.outputFormat = .binary
                    try encoder.encode(source).write(to: cache, options: .atomic)
                }.value
            }
            for controller in controllers.allObjects { for list in lists.values { controller.remove(list) } }
            lists = next
            counts = prepared.mapValues(\.count)
            settings.disabledSites = sites
            settings.hideCosmetic = cosmetic
            settings.customDomains = custom
            version = source.version
            updatedAt = source.updatedAt
            isReady = true
            saveSettings()
            refreshControllers()
        } catch { errorMessage = error.localizedDescription }
        // Failed candidates and superseded versions must not accumulate on disk.
        let keep = Set(lists.values.compactMap(\.identifier))
        for id in await ruleStore.availableIdentifiers() ?? [] where id.hasPrefix("eclipse-blocking-v2-") && !keep.contains(id) {
            try? await ruleStore.removeContentRuleList(forIdentifier: id)
        }
    }

    #if DEBUG
    func testInvalidReplacement() async {
        await rebuild(snapshot: BlockingSnapshot(lists: ["easylist": Data("invalid".utf8)], version: "invalid", updatedAt: Date()))
    }
    #endif

    private func updateIfNeeded() async {
        guard settings.automaticUpdates, isReady, !isWorking,
              Date().timeIntervalSince(lastAttempt) > 60 * 60 else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy.MM.dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let age = updatedAt ?? formatter.date(from: version) ?? .distantPast
        guard Date().timeIntervalSince(age) > 24 * 60 * 60 else { return }
        await updateLists()
    }

    func updateLists() async {
        guard !isWorking else { return }
        lastAttempt = Date()
        isWorking = true
        errorMessage = nil
        do {
            let snapshot = try await Self.downloadSnapshot()
            isWorking = false
            await rebuild(snapshot: snapshot)
        } catch {
            errorMessage = error.localizedDescription
            isWorking = false
        }
    }

    nonisolated private static func downloadSnapshot() async throws -> BlockingSnapshot {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        func fetch(_ path: String, limit: Int) async throws -> Data {
            let url = URL(string: BlockingRules.releaseRoot + path)!
            let (file, response) = try await session.download(from: url)
            defer { try? FileManager.default.removeItem(at: file) }
            guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                  response.url?.scheme == "https",
                  let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit
            else { throw BlockingRules.Failure.download }
            return try Data(contentsOf: file)
        }
        struct Manifest: Decodable { let version: String }
        let manifest = try JSONDecoder().decode(Manifest.self, from: await fetch("latest/download/manifest.json", limit: 64 * 1024))
        guard manifest.version.range(of: #"^20[0-9]{2}\.[0-9]{2}\.[0-9]{2}$"#, options: .regularExpression) != nil
        else { throw BlockingRules.Failure.download }
        let path = "download/v" + manifest.version + "/"
        let checksums = String(decoding: try await fetch(path + "checksums.txt", limit: 64 * 1024), as: UTF8.self)
        var lists: [String: Data] = [:]
        for filter in BlockingFilter.allCases {
            var parts: [Data] = []
            for part in filter.parts {
                let file = part + ".json"
                let data = try await fetch(path + file, limit: BlockingRules.maxBytes)
                let expected = checksums.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                    let fields = line.split(whereSeparator: \.isWhitespace)
                    return fields.count == 2 && fields[1] == file ? String(fields[0]) : nil
                }.first
                guard expected == BlockingRules.digest(data) else { throw BlockingRules.Failure.checksum }
                parts.append(data)
            }
            lists[filter.rawValue] = try BlockingRules.combine(parts)
        }
        return BlockingSnapshot(lists: lists, version: manifest.version, updatedAt: Date())
    }
}

/// Answers blocking-scriptlets.js: may it act on this page? Weak, so controllers don't retain the blocker.
private final class ScriptletGate: NSObject, WKScriptMessageHandlerWithReply {
    weak var blocker: TrackerBlocker?
    init(blocker: TrackerBlocker) { self.blocker = blocker }

    @MainActor
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let host = (message.webView?.url?.host() ?? message.frameInfo.securityOrigin.host).lowercased()
        return (blocker?.runsScriptlets(onTopHost: host) ?? false, nil)
    }
}
