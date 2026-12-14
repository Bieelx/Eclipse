import WebKit

/// WebKit drops session cookies (no expiry date) on quit. Microsoft's sign-in keeps its login in one
/// unless "Stay signed in?" was accepted, so every quit signed it out. Like Chrome restoring a session,
/// each Space's session cookies are mirrored to disk and put back before its first page loads.
final class SessionCookies: NSObject, WKHTTPCookieStoreObserver {
    private static var mirrors: [UUID: SessionCookies] = [:]

    /// Returns once the store's saved session cookies are back; immediate after the first call.
    static func ready(_ dataStore: WKWebsiteDataStore) async {
        guard let id = dataStore.identifier else { return }
        let mirror = mirrors[id] ?? SessionCookies(id: id, cookieStore: dataStore.httpCookieStore)
        mirrors[id] = mirror
        await mirror.restore?.value
    }

    /// Capture even changes whose WebKit notification has not arrived at quit.
    static func flushOnQuit() async {
        for mirror in mirrors.values {
            await mirror.restore?.value
            guard mirrors[mirror.id] === mirror else { continue }
            mirror.cookieStore.remove(mirror)
            mirror.saveTask?.cancel()
            await mirror.save()
            mirrors[mirror.id] = nil
        }
    }

    /// Deletes the saved copy, e.g. when the Space or its website data goes away.
    static func forget(_ id: UUID, dropMirror: Bool = false) {
        mirrors[id]?.saveTask?.cancel()
        if dropMirror, let mirror = mirrors.removeValue(forKey: id) {
            mirror.restore?.cancel()
            mirror.cookieStore.remove(mirror)
        }
        try? FileManager.default.removeItem(at: file(id))
    }

    private static func file(_ id: UUID) -> URL {
        SessionFile.url.deletingLastPathComponent()
            .appending(path: "SessionCookies/\(id.uuidString).plist")
    }

    private let id: UUID
    private let cookieStore: WKHTTPCookieStore
    private var restore: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?

    private init(id: UUID, cookieStore: WKHTTPCookieStore) {
        self.id = id
        self.cookieStore = cookieStore
        super.init()
        restore = Task {
            for cookie in load() {
                guard !Task.isCancelled else { return }
                await cookieStore.setCookie(cookie)
            }
            guard !Task.isCancelled else { return }
            cookieStore.add(self) // only now, so restoring doesn't trigger a save
        }
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in self.scheduleSave() }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await save()
        }
    }

    private func save() async {
        guard SecureStorage.isAvailable else { return } // locked this run: keep the saved copy as is
        let cookies = await cookieStore.allCookies().filter(\.isSessionOnly)
        guard !Task.isCancelled, Self.mirrors[id] === self else { return }
        let url = Self.file(id)
        guard !cookies.isEmpty else { try? FileManager.default.removeItem(at: url); return }
        // Only plist-safe values; WebKit's properties are strings, numbers, dates and bools.
        let list = cookies.compactMap { $0.properties }.map { props in
            Dictionary(uniqueKeysWithValues: props.compactMap { key, value in
                value is String || value is NSNumber || value is Date ? (key.rawValue, value) : nil
            })
        }
        do {
            // Live login tokens: encrypted and readable by this user only.
            try SecureStorage.write(try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0), to: url)
        } catch {
            NSLog("%@", "Saving session cookies for Space \(id) failed: \(error)")
        }
    }

    private func load() -> [HTTPCookie] {
        guard let data = SecureStorage.read(Self.file(id)),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        else { return [] }
        return list.compactMap { props in
            HTTPCookie(properties: Dictionary(uniqueKeysWithValues: props.map { (HTTPCookiePropertyKey($0.key), $0.value) }))
        }
    }
}
