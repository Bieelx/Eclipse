import Foundation
import CryptoKit

private final class TransferFailures: @unchecked Sendable {
    let lock = NSLock()
    var errors: [String] = []
    func add(_ error: Error) { lock.withLock { errors.append(error.localizedDescription) } }
}

@main struct TransferCheck {
    static func reject(_ name: String, _ operation: () throws -> Void) {
        do { try operation(); fatalError("Expected rejection: \(name)") } catch { }
    }
    static func expect(_ value: Bool) { precondition(value) }
    static func main() throws {
        let tab = TabState(id: UUID(), url: URL(string: "https://example.com"), title: "Example")
        let folder = FolderState(id: UUID(), name: "Folder", isOpen: true, tabs: [tab])
        let space = SpaceState(id: UUID(), name: "Hits", hue: 0.5, folders: [folder], pinned: [], tabs: [], selectedTabID: tab.id)
        let credential = Credential(host: "example.com", username: "alice", password: "synthetic-secret", otp: "otpauth://totp/Test?secret=JBSWY3DPEHPK3PXP")
        let package = ProfileTransfer.Package(spaces: [space], credentials: [credential])
        let password = "synthetic transfer password"
        let text = try ProfileTransfer.encode(package, password: password)
        precondition(!text.contains(credential.password))
        let decoded = try ProfileTransfer.decode(text, password: password)
        precondition(decoded.id == package.id && decoded.spaces == package.spaces && decoded.credentials == package.credentials)
        expect(try ProfileTransfer.encode(package, password: password) != text)
        reject("wrong password") { _ = try ProfileTransfer.decode(text, password: "incorrect password") }
        var box = Data(base64Encoded: String(text.dropFirst(ProfileTransfer.prefix.count)))!
        box[box.count - 1] ^= 1
        reject("tampering") { _ = try ProfileTransfer.decode(ProfileTransfer.prefix + box.base64EncodedString(), password: password) }
        reject("oversized input") { _ = try ProfileTransfer.decode(String(repeating: "A", count: ProfileTransfer.maximumTextBytes + 1), password: password) }
        reject("short password") { _ = try ProfileTransfer.encode(package, password: "short") }
        var invalid = package
        invalid.spaces[0].tabs = [tab]
        reject("duplicate IDs") { try ProfileTransfer.validate(invalid) }
        invalid = package
        invalid.spaces[0].selectedTabID = UUID()
        reject("dangling selection") { try ProfileTransfer.validate(invalid) }
        invalid = package
        invalid.spaces[0].folders[0].tabs[0].url = URL(string: "javascript:alert(1)")
        reject("unsafe URL") { try ProfileTransfer.validate(invalid) }
        invalid = package
        var deep = folder
        for _ in 0..<16 { deep = FolderState(id: UUID(), name: "Nested", isOpen: true, tabs: [], folders: [deep]) }
        invalid.spaces[0].folders = [deep]
        reject("deep folders") { try ProfileTransfer.validate(invalid) }
        reject("deep JSON before decode") { try ProfileTransfer.validateJSONDepth(Data((String(repeating: "[", count: 70) + "0" + String(repeating: "]", count: 70)).utf8)) }
        let remapped = ProfileTransfer.remap(package.spaces)
        precondition(remapped[0].id != space.id)
        precondition(remapped[0].folders[0].id != folder.id)
        precondition(remapped[0].selectedTabID == remapped[0].folders[0].tabs[0].id)
        let destination = SessionSnapshot(spaces: [space], activeSpaceID: space.id, sidebarVisible: false)
        let added = try ProfileTransfer.adding(package, to: destination, receipts: [])
        precondition(added.spaces.count == 2 && added.spaces[0] == space && added.activeSpaceID == space.id && !added.sidebarVisible)
        reject("repeated package") { _ = try ProfileTransfer.adding(package, to: destination, receipts: [package.id]) }
        let replacement = Credential(host: "example.com", username: "alice", password: "different")
        let merged = ProfileTransfer.merge([credential], into: [replacement])
        precondition(merged.credentials == [replacement] && merged.conflicts == 1)
        let journalKey = SymmetricKey(size: .bits256)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sessionURL = dir.appending(path: "session.json")
        try Data("before".utf8).write(to: sessionURL)
        try TransferTransaction.commit(["session.json": Data("after".utf8), "Passwords.bin": Data("vault".utf8)], in: dir, key: journalKey)
        expect(try Data(contentsOf: sessionURL) == Data("after".utf8))
        // A durable rollback journal left by an interrupted import restores the whole previous state.
        try TransferTransaction.prepare(["session.json", "Passwords.bin", "TransferReceipts.bin"], in: dir, key: journalKey)
        let journal = try Data(contentsOf: dir.appending(path: "Transfer.pending"))
        precondition(SecureStorage.isSealed(journal) && !String(decoding: journal, as: UTF8.self).contains("after"))
        reject("wrong journal key") { try TransferTransaction.recover(in: dir, key: SymmetricKey(size: .bits256)) }
        try Data("interrupted".utf8).write(to: sessionURL)
        try Data("receipt".utf8).write(to: dir.appending(path: "TransferReceipts.bin"))
        try TransferTransaction.recover(in: dir, key: journalKey)
        expect(try Data(contentsOf: sessionURL) == Data("after".utf8))
        precondition(!FileManager.default.fileExists(atPath: dir.appending(path: "TransferReceipts.bin").path))
        // Invalid targets must fail before changing any destination file.
        reject("path traversal") { try TransferTransaction.commit(["../escape": Data()], in: dir, key: journalKey) }
        expect(try Data(contentsOf: sessionURL) == Data("after".utf8))
        let failures = TransferFailures()
        DispatchQueue.concurrentPerform(iterations: 40) { index in
            do {
                if index.isMultiple(of: 2) {
                    let bytes = Data(String(repeating: String(index) + "x", count: 30_000).utf8)
                    try TransferTransaction.commit(["session.json": bytes, "Passwords.bin": bytes, "TransferReceipts.bin": bytes], in: dir, key: journalKey)
                } else { try TransferTransaction.recover(in: dir, key: journalKey) }
            } catch { failures.add(error) }
        }
        precondition(failures.errors.isEmpty, "Concurrent recovery interrupted commit: \(failures.errors)")
        let committed = try Data(contentsOf: sessionURL)
        expect(try Data(contentsOf: dir.appending(path: "Passwords.bin")) == committed)
        expect(try Data(contentsOf: dir.appending(path: "TransferReceipts.bin")) == committed)
        print("PASS: transfer encryption, validation, remapping, conflicts and crash recovery")
    }
}
