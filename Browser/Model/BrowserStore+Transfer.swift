import Foundation

extension BrowserStore {
    private var transferReceiptsURL: URL { SessionFile.url.deletingLastPathComponent().appending(path: "TransferReceipts.bin") }

    private func transferReceipts() throws -> Set<UUID> {
        try TransferTransaction.recover(in: SessionFile.url.deletingLastPathComponent())
        guard FileManager.default.fileExists(atPath: transferReceiptsURL.path) else { return [] }
        return try JSONDecoder().decode(Set<UUID>.self, from: SecureStorage.readRequired(transferReceiptsURL))
    }

    /// The preview is advisory; import recomputes against current state to preserve changes since preview.
    func checkTransfer(_ package: ProfileTransfer.Package) throws -> Int {
        guard !isPrivate, persistsSession, !SessionFile.recoveryBlocked, SecureStorage.isAvailable else { throw ProfileTransfer.Failure.locked }
        _ = try ProfileTransfer.adding(package, to: SessionSnapshot(self), receipts: transferReceipts())
        if package.credentials.isEmpty { return 0 }
        return try Passwords.shared.transferFile(adding: package.credentials).conflicts
    }

    @discardableResult func importTransfer(_ package: ProfileTransfer.Package) throws -> Int {
        try TransferTransaction.withLock {
            guard !isPrivate, persistsSession, !SessionFile.recoveryBlocked, SecureStorage.isAvailable else { throw ProfileTransfer.Failure.locked }
            var receipts = try transferReceipts()
            let session = try ProfileTransfer.adding(package, to: SessionSnapshot(self), receipts: receipts)
            receipts.insert(package.id)
            guard receipts.count <= 10_000 else { throw ProfileTransfer.Failure.invalid }
            var clearFiles: [String: Data] = [
                "session.json": try JSONEncoder().encode(session),
                "TransferReceipts.bin": try JSONEncoder().encode(receipts)
            ]
            var vault: (data: Data, credentials: [Credential], conflicts: Int)?
            if !package.credentials.isEmpty {
                vault = try Passwords.shared.transferFile(adding: package.credentials)
                clearFiles["Passwords.bin"] = vault!.data
            }
            var sealed: [String: Data] = [:]
            for (name, data) in clearFiles {
                guard let data = SecureStorage.seal(data) else { throw ProfileTransfer.Failure.locked }
                sealed[name] = data
            }
            // No await: normal saves cannot interleave with journal/commit or memory application.
            try TransferTransaction.commit(sealed, in: SessionFile.url.deletingLastPathComponent())
            if let vault { Passwords.shared.acceptTransfer(vault.credentials) }
            for state in session.spaces.dropFirst(spaces.count) { spaces.append(Space(state: state, isPrivate: isPrivate)) }
            save()
            return vault?.conflicts ?? 0
        }
    }
}
