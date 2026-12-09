import CryptoKit
import Foundation

/// Encrypted rollback journal preserves original bytes, including legacy plaintext files.
/// Removing the journal is the commit point. Recovery runs before normal storage access.
nonisolated enum TransferTransaction {
    private static let journalName = "Transfer.pending"
    private static let allowed: Set<String> = ["session.json", "Passwords.bin", "TransferReceipts.bin"]
    private struct Entry: Codable { var name: String; var previous: Data? }
    // ponytail: one lock serializes all profile I/O; use one lock per directory if parallel profiles are added.
    private static let lock = NSRecursiveLock()

    static func withLock<T>(_ operation: () throws -> T) rethrows -> T { try lock.withLock(operation) }

    static func recover(in directory: URL, key: @autoclosure () -> SymmetricKey? = SecureStorage.key) throws {
        try withLock {
            let journal = directory.appending(path: journalName)
            guard FileManager.default.fileExists(atPath: journal.path) else { return }
            let sealed = try Data(contentsOf: journal)
            guard (SecureStorage.isTestRun || SecureStorage.isSealed(sealed)),
                  let data = SecureStorage.open(sealed, with: key()) else { throw CocoaError(.fileReadCorruptFile) }
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            guard !entries.isEmpty, Set(entries.map(\.name)).count == entries.count,
                  entries.allSatisfy({ allowed.contains($0.name) }) else { throw CocoaError(.fileReadCorruptFile) }
            for entry in entries {
                let target = directory.appending(path: entry.name)
                if let previous = entry.previous { try write(previous, to: target) }
                else if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            }
            try FileManager.default.removeItem(at: journal)
        }
    }

    static func prepare(_ names: [String], in directory: URL, key: @autoclosure () -> SymmetricKey? = SecureStorage.key) throws {
        try withLock {
            guard !names.isEmpty, Set(names).count == names.count, names.allSatisfy({ allowed.contains($0) }) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            try recover(in: directory, key: key())
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let entries = try names.sorted().map { name in
                let url = directory.appending(path: name)
                return Entry(name: name, previous: FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil)
            }
            guard let sealed = SecureStorage.seal(try JSONEncoder().encode(entries), with: key()) else { throw CocoaError(.fileWriteNoPermission) }
            try write(sealed, to: directory.appending(path: journalName))
        }
    }

    static func commit(_ files: [String: Data], in directory: URL, key: @autoclosure () -> SymmetricKey? = SecureStorage.key) throws {
        try withLock {
            try prepare(Array(files.keys), in: directory, key: key())
            do {
                for name in files.keys.sorted() { try write(files[name]!, to: directory.appending(path: name)) }
                try FileManager.default.removeItem(at: directory.appending(path: journalName))
            } catch {
                // Failed rollback keeps the journal, preventing normal writes until recovery succeeds.
                do { try recover(in: directory, key: key()) } catch { throw CocoaError(.fileReadCorruptFile) }
                throw error
            }
        }
    }

    private static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }
}
