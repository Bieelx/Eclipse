import CryptoKit
import Foundation

/// The byte formats of a WebAuthn platform authenticator (W3C WebAuthn Level 3): client data,
/// authenticator data, COSE keys and the "none" attestation object. No WebKit or keychain here, so
/// scripts/check-passkeys.sh can test it on its own.
nonisolated enum WebAuthn {
    // Authenticator data flags.
    static let userPresent: UInt8 = 0x01
    static let userVerified: UInt8 = 0x04
    static let backupEligible: UInt8 = 0x08
    static let backedUp: UInt8 = 0x10
    static let attestedData: UInt8 = 0x40

    /// UP, UV, BE, BS: what sites expect from a passkey. 0x1D; plus AT on registration, 0x5D.
    static let assertionFlags = userPresent | userVerified | backupEligible | backedUp
    static let registrationFlags = assertionFlags | attestedData

    /// Shown to sites as this authenticator's model; all zero means "unspecified", as with "none" attestation.
    static let aaguid = Data(count: 16)

    /// The page's origin as WebAuthn serializes it: scheme://host, plus the port when it isn't the default.
    static func origin(scheme: String, host: String, port: Int) -> String {
        let standard = scheme == "https" ? 443 : 80
        return "\(scheme)://\(host)" + (port == 0 || port == standard ? "" : ":\(port)")
    }

    /// Secure origins only: https, or http on localhost (the one insecure origin WebAuthn allows).
    static func isSecure(scheme: String, host: String) -> Bool {
        scheme == "https" || (scheme == "http" && (host == "localhost" || host.hasSuffix(".localhost")))
    }

    /// The RP ID must be the page's host or a parent domain of it, and a domain name, never an IP.
    static func isValid(rpId: String, for host: String) -> Bool {
        let rp = rpId.lowercased(), host = host.lowercased()
        guard !rp.isEmpty, !host.contains(":"), host.contains(where: \.isLetter) else { return false }
        if rp == host { return true }
        // ponytail: no public suffix list, so only bare TLDs are refused as a parent; a.co.uk could still
        // claim "co.uk". Bundle the PSL if that matters.
        return host.hasSuffix("." + rp) && rp.contains(".")
    }

    /// clientDataJSON with the members in the order the spec serializes them, so sites that check
    /// the prefix byte by byte accept it. `challenge` is echoed exactly as the page's base64url.
    static func clientData(type: String, challenge: String, origin: String, topOrigin: String?) -> Data {
        func quoted(_ s: String) -> String {
            let data = try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        }
        var json = "{\"type\":\(quoted(type)),\"challenge\":\(quoted(challenge)),\"origin\":\(quoted(origin))"
        if let topOrigin {
            json += ",\"crossOrigin\":true,\"topOrigin\":\(quoted(topOrigin))}"
        } else {
            json += ",\"crossOrigin\":false}"
        }
        return Data(json.utf8)
    }

    /// The public key as a COSE_Key (EC2, ES256, P-256), in canonical key order.
    static func coseKey(_ key: P256.Signing.PublicKey) -> Data {
        let point = key.x963Representation  // 0x04 || x (32) || y (32)
        return CBOR.map([(.int(1), .int(2)),
                         (.int(3), .int(-7)),
                         (.int(-1), .int(1)),
                         (.int(-2), .bytes(point[1..<33])),
                         (.int(-3), .bytes(point[33..<65]))]).encoded
    }

    /// rpIdHash || flags || signCount, then attested credential data when registering.
    static func authenticatorData(rpId: String, flags: UInt8, signCount: UInt32,
                                  credential: (id: Data, publicKey: P256.Signing.PublicKey)? = nil) -> Data {
        var data = Data(SHA256.hash(data: Data(rpId.utf8)))
        data.append(flags)
        data.append(contentsOf: withUnsafeBytes(of: signCount.bigEndian, Array.init))
        if let credential {
            data.append(aaguid)
            data.append(contentsOf: withUnsafeBytes(of: UInt16(credential.id.count).bigEndian, Array.init))
            data.append(credential.id)
            data.append(coseKey(credential.publicKey))
        }
        return data
    }

    static func attestationObject(authenticatorData: Data) -> Data {
        CBOR.map([(.text("fmt"), .text("none")),
                  (.text("attStmt"), .map([])),
                  (.text("authData"), .bytes(authenticatorData))]).encoded
    }

    /// ES256 over authenticatorData || SHA-256(clientDataJSON), DER-encoded as WebAuthn requires.
    static func signature(authenticatorData: Data, clientData: Data, key: P256.Signing.PrivateKey) throws -> Data {
        try key.signature(for: authenticatorData + Data(SHA256.hash(data: clientData))).derRepresentation
    }
}

/// Just enough CBOR (RFC 8949) for WebAuthn: integers, byte and text strings, maps.
nonisolated indirect enum CBOR {
    case int(Int)
    case bytes(Data)
    case text(String)
    case map([(CBOR, CBOR)])

    var encoded: Data {
        switch self {
        case .int(let n) where n >= 0: Self.head(0, UInt64(n))
        case .int(let n): Self.head(1, UInt64(-1 - n))
        case .bytes(let d): Self.head(2, UInt64(d.count)) + d
        case .text(let s): Self.head(3, UInt64(s.utf8.count)) + Data(s.utf8)
        case .map(let pairs): pairs.reduce(Self.head(5, UInt64(pairs.count))) { $0 + $1.0.encoded + $1.1.encoded }
        }
    }

    private static func head(_ major: UInt8, _ value: UInt64) -> Data {
        let type = major << 5
        switch value {
        case ..<24: return Data([type | UInt8(value)])
        case ..<0x100: return Data([type | 24, UInt8(value)])
        case ..<0x10000: return Data([type | 25]) + withUnsafeBytes(of: UInt16(value).bigEndian) { Data($0) }
        case ..<0x1_0000_0000: return Data([type | 26]) + withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
        default: return Data([type | 27]) + withUnsafeBytes(of: value.bigEndian) { Data($0) }
        }
    }
}

nonisolated extension Data {
    init?(base64URL: String) {
        var s = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        self.init(base64Encoded: s)
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
