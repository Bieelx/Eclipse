import CommonCrypto
import CryptoKit
import Foundation

/// Portable data only. The local Keychain key never leaves this Mac.
nonisolated enum ProfileTransfer {
    static let prefix = "ECLIPSE-TRANSFER-1:"
    static let maximumTextBytes = 32 * 1024 * 1024
    private static let rounds: UInt32 = 600_000

    struct Package: Codable, Sendable {
        var version = 1
        var id = UUID()
        var created = Date()
        var spaces: [SpaceState]
        var credentials: [Credential]
    }

    enum Failure: LocalizedError {
        case invalid, password, locked, repeated, recovery, clipboardChanged
        var errorDescription: String? {
            switch self {
            case .clipboardChanged: String(localized: "The clipboard changed while preparing the transfer. Copy the transfer again when you are ready.")
            case .invalid: String(localized: "Invalid transfer. Use an Eclipse transfer with web tabs, up to 32 MB and 16 folder levels.")
            case .password: String(localized: "Could not unlock transfer. Check the password and copied text. Use a password with at least 12 characters.")
            case .locked: String(localized: "Browser data is locked or unreadable. Unlock the vault before transferring.")
            case .repeated: String(localized: "This transfer has already been imported.")
            case .recovery: String(localized: "An interrupted transfer could not be recovered. Existing data was preserved; check disk access and restart Eclipse.")
            }
        }
    }

    private static func key(password: String, salt: Data) throws -> SymmetricKey {
        guard password.count >= 12, password.utf8.count <= 1024 else { throw Failure.password }
        var output = [UInt8](repeating: 0, count: 32)
        let secret = Array(password.utf8)
        let status = secret.withUnsafeBytes { pass in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.baseAddress!.assumingMemoryBound(to: CChar.self), secret.count,
                                     saltBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &output, output.count)
            }
        }
        guard status == kCCSuccess else { throw Failure.password }
        defer { _ = output.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        return SymmetricKey(data: output)
    }

    static func encode(_ package: Package, password: String) throws -> String {
        try validate(package)
        let data = try JSONEncoder().encode(package)
        guard data.count < maximumTextBytes * 3 / 4 - 64 else { throw Failure.invalid }
        var salt = Data(count: 16)
        guard salt.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }) == errSecSuccess else {
            throw Failure.password
        }
        let box = try AES.GCM.seal(data, using: key(password: password, salt: salt), authenticating: Data(prefix.utf8))
        guard let combined = box.combined else { throw Failure.invalid }
        return prefix + (salt + combined).base64EncodedString()
    }

    static func decode(_ text: String, password: String) throws -> Package {
        guard text.utf8.count <= maximumTextBytes else { throw Failure.invalid }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(prefix), let bytes = Data(base64Encoded: String(text.dropFirst(prefix.count))),
              bytes.count >= 44 else { throw Failure.invalid }
        let clear: Data
        do {
            clear = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes.dropFirst(16)),
                                     using: key(password: password, salt: bytes.prefix(16)), authenticating: Data(prefix.utf8))
        } catch { throw Failure.password }
        try validateJSONDepth(clear)
        guard let package = try? JSONDecoder().decode(Package.self, from: clear) else { throw Failure.invalid }
        try validate(package)
        return package
    }

    /// Bound nesting before Foundation or Codable allocates recursive arrays.
    static func validateJSONDepth(_ data: Data) throws {
        var depth = 0, quoted = false, escaped = false
        for byte in data {
            if quoted {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { quoted = false }
            } else if byte == 34 { quoted = true }
            else if byte == 91 || byte == 123 {
                depth += 1
                guard depth <= 64 else { throw Failure.invalid }
            } else if byte == 93 || byte == 125 {
                depth -= 1
                guard depth >= 0 else { throw Failure.invalid }
            }
        }
        guard depth == 0, !quoted else { throw Failure.invalid }
    }

    static func validate(_ package: Package) throws {
        guard package.version == 1, !package.spaces.isEmpty, package.spaces.count <= 100,
              package.credentials.count <= 100_000 else { throw Failure.invalid }
        var ids = Set<UUID>()
        func id(_ value: UUID) throws {
            guard ids.insert(value).inserted else { throw Failure.invalid }
        }
        func url(_ value: URL?) throws {
            guard let value else { return }
            guard value.absoluteString.utf8.count <= 65_536,
                  (["http", "https"].contains(value.scheme?.lowercased() ?? "") && value.host?.isEmpty == false)
                    || value.absoluteString == "about:blank" else { throw Failure.invalid }
        }
        for space in package.spaces {
            try id(space.id)
            guard !space.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, space.name.utf8.count <= 1024,
                  space.hue.isFinite, (0...1).contains(space.hue) else { throw Failure.invalid }
            if let color = space.color {
                guard color.count == 7, color.first == "#", color.dropFirst().allSatisfy(\.isHexDigit) else { throw Failure.invalid }
            }
            var tabIDs = Set<UUID>()
            func tabs(_ tabs: [TabState]) throws {
                for tab in tabs {
                    try id(tab.id); tabIDs.insert(tab.id)
                    guard tab.title.utf8.count <= 65_536 else { throw Failure.invalid }
                    try url(tab.url); try url(tab.pinnedURL)
                }
            }
            func visitFolders(_ folders: [FolderState], depth: Int) throws {
                guard folders.isEmpty || depth <= 16 else { throw Failure.invalid }
                for folder in folders {
                    try id(folder.id)
                    guard folder.name.utf8.count <= 1024, (folder.icon?.utf8.count ?? 0) <= 256 else { throw Failure.invalid }
                    try tabs(folder.tabs); try visitFolders(folder.folders, depth: depth + 1)
                }
            }
            try tabs(space.essentials); try tabs(space.pinned); try tabs(space.tabs)
            try visitFolders(space.folders, depth: 1)
            if let selected = space.selectedTabID, !tabIDs.contains(selected) { throw Failure.invalid }
            guard ids.count <= 100_000 else { throw Failure.invalid }
        }
        var accounts = Set<String>()
        for credential in package.credentials {
            if let otp = credential.otp, TOTP(otp) == nil { throw Failure.invalid }
            guard !credential.host.isEmpty, credential.host.utf8.count <= 1024,
                  credential.host == credential.host.lowercased(), !credential.host.contains(where: { $0.isWhitespace }),
                  let parsed = URL(string: "https://" + credential.host), parsed.host == credential.host,
                  parsed.path.isEmpty, parsed.user == nil, parsed.port == nil,
                  credential.username.utf8.count <= 65_536, credential.password.utf8.count <= 65_536,
                  (credential.otp?.utf8.count ?? 0) <= 65_536,
                  accounts.insert(credential.host + "\n" + credential.username).inserted else { throw Failure.invalid }
        }
    }

    static func adding(_ package: Package, to session: SessionSnapshot, receipts: Set<UUID>) throws -> SessionSnapshot {
        try validate(package)
        guard !receipts.contains(package.id) else { throw Failure.repeated }
        var session = session
        session.spaces += remap(package.spaces)
        return session
    }

    static func remap(_ spaces: [SpaceState]) -> [SpaceState] {
        spaces.map { space in
            var space = space
            var mapping: [UUID: UUID] = [:]
            func tabs(_ values: [TabState]) -> [TabState] {
                values.map { value in
                    var value = value
                    let new = UUID(); mapping[value.id] = new; value.id = new
                    return value
                }
            }
            func folder(_ value: FolderState) -> FolderState {
                var value = value
                value.id = UUID(); value.tabs = tabs(value.tabs); value.folders = value.folders.map(folder)
                return value
            }
            space.id = UUID()
            space.essentials = tabs(space.essentials); space.pinned = tabs(space.pinned); space.tabs = tabs(space.tabs)
            space.folders = space.folders.map(folder)
            space.selectedTabID = space.selectedTabID.flatMap { mapping[$0] }
            return space
        }
    }

    static func merge(_ incoming: [Credential], into existing: [Credential]) -> (credentials: [Credential], conflicts: Int) {
        var keys = Set(existing.map { $0.host.lowercased() + "\n" + $0.username })
        var result = existing, conflicts = 0
        for var credential in incoming {
            if keys.insert(credential.host.lowercased() + "\n" + credential.username).inserted {
                credential.id = UUID(); result.append(credential)
            } else { conflicts += 1 }
        }
        return (result, conflicts)
    }
}
