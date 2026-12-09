import CryptoKit
import Foundation
import Security

/// Encrypts what Eclipse keeps on disk (session, session cookies, site settings, favicons, Space
/// photos, removed elements) with AES-256-GCM. The key lives in the login keychain, never next to
/// the files: copies of Application Support, backups or another account can't read them, and macOS
/// asks before any other app reads the key.
nonisolated enum SecureStorage {
    private static let magic = Data("ECL1".utf8)
    private static let service = "Eclipse Safe Storage"

    /// Throwaway sessions (snapshots, smoke runs) stay plaintext so scripted runs never hit a keychain prompt.
    static let isTestRun: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["BROWSER_SESSION"] != nil
        #else
        false
        #endif
    }()

    /// Nil when the keychain refused (the user denied access): then nothing is read or written,
    /// so a locked file is never mistaken for a missing one and overwritten.
    static let key: SymmetricKey? = isTestRun ? nil : loadKey()

    static var isAvailable: Bool { isTestRun || key != nil }

    /// Encrypts `data`; nil when there is no key to do it with.
    static func seal(_ data: Data, with key: @autoclosure () -> SymmetricKey? = key) -> Data? {
        if isTestRun { return data }
        guard let key = key(), let box = try? AES.GCM.seal(data, using: key).combined else { return nil }
        return magic + box
    }

    /// Decrypts sealed data. Files written before encryption existed are plaintext and pass through
    /// once; the next save seals them.
    static func open(_ data: Data, with key: @autoclosure () -> SymmetricKey? = key) -> Data? {
        guard data.starts(with: magic) else { return data }
        guard let key = key(), let box = try? AES.GCM.SealedBox(combined: data.dropFirst(magic.count)) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    static func isSealed(_ data: Data) -> Bool { data.starts(with: magic) }

    static func read(_ url: URL) -> Data? {
        try? readRequired(url)
    }

    static func readRequired(_ url: URL) throws -> Data {
        try TransferTransaction.withLock {
            try TransferTransaction.recover(in: url.deletingLastPathComponent())
            guard let data = open(try Data(contentsOf: url)) else { throw CocoaError(.fileReadNoPermission) }
            return data
        }
    }

    /// Atomic, owner-only write; serialized with profile transfer and recovery.
    static func write(_ data: Data, to url: URL) throws {
        try TransferTransaction.withLock {
            try TransferTransaction.recover(in: url.deletingLastPathComponent())
            guard let sealed = seal(data) else { throw CocoaError(.fileWriteNoPermission) }
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try sealed.write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    private static func loadKey() -> SymmetricKey? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "Eclipse",
                                    kSecReturnData as String: true]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound else {
            NSLog("%@", "Eclipse Safe Storage key unavailable (\(status)); browser data stays locked this run")
            return nil
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        var add = query
        add.removeValue(forKey: kSecReturnData as String)
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = service
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else {
            NSLog("%@", "Creating Eclipse Safe Storage key failed (\(added))")
            return nil
        }
        return key
    }
}
