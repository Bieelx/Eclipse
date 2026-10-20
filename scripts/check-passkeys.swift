import CryptoKit
import Foundation

@main
struct PasskeysCheck {
    static func main() {
        // CBOR (RFC 8949 appendix A vectors).
        assert(CBOR.int(10).encoded == Data([0x0a]))
        assert(CBOR.int(24).encoded == Data([0x18, 0x18]))
        assert(CBOR.int(1000).encoded == Data([0x19, 0x03, 0xe8]))
        assert(CBOR.int(1_000_000).encoded == Data([0x1a, 0x00, 0x0f, 0x42, 0x40]))
        assert(CBOR.int(-1).encoded == Data([0x20]))
        assert(CBOR.int(-7).encoded == Data([0x26]))
        assert(CBOR.int(-1000).encoded == Data([0x39, 0x03, 0xe7]))
        assert(CBOR.text("IETF").encoded == Data([0x64, 0x49, 0x45, 0x54, 0x46]))
        assert(CBOR.bytes(Data([1, 2, 3, 4])).encoded == Data([0x44, 1, 2, 3, 4]))
        assert(CBOR.map([]).encoded == Data([0xa0]))
        assert(CBOR.map([(.int(1), .int(2)), (.int(3), .int(4))]).encoded == Data([0xa2, 1, 2, 3, 4]))

        // base64url, no padding.
        assert(Data([0xfb, 0xff]).base64URL == "-_8")
        assert(Data(base64URL: "-_8") == Data([0xfb, 0xff]))

        // COSE key: map(5) {1: 2, 3: -7, -1: 1, -2: x, -3: y}.
        let key = P256.Signing.PrivateKey()
        let cose = WebAuthn.coseKey(key.publicKey)
        let point = key.publicKey.x963Representation
        assert(cose.count == 77)
        assert(cose.prefix(10) == Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20]))
        assert(cose[10..<42] == point[1..<33])
        assert(cose[42..<44] == Data([0x22, 0x58]) && cose[44] == 0x20 && cose[45..<77] == point[33..<65])

        // Authenticator data layout.
        let id = Data((0..<32).map { UInt8($0) })
        let reg = WebAuthn.authenticatorData(rpId: "example.com", flags: WebAuthn.registrationFlags, signCount: 0,
                                             credential: (id, key.publicKey))
        assert(reg.prefix(32) == Data(SHA256.hash(data: Data("example.com".utf8))))
        assert(reg[32] == 0x5D && reg[33..<37] == Data(count: 4))
        assert(reg[37..<53] == Data(count: 16) && reg[53..<55] == Data([0x00, 0x20]))
        assert(reg[55..<87] == id && reg[87...] == cose)
        let auth = WebAuthn.authenticatorData(rpId: "example.com", flags: WebAuthn.assertionFlags, signCount: 7)
        assert(auth.count == 37 && auth[32] == 0x1D && auth[33..<37] == Data([0, 0, 0, 7]))

        // Attestation object: {"fmt": "none", "attStmt": {}, "authData": h'…'}.
        let att = WebAuthn.attestationObject(authenticatorData: reg)
        assert(att.prefix(18) == Data([0xa3, 0x63, 0x66, 0x6d, 0x74, 0x64, 0x6e, 0x6f, 0x6e, 0x65,
                                       0x67, 0x61, 0x74, 0x74, 0x53, 0x74, 0x6d, 0x74]))
        assert(att[18] == 0xa0 && att[19] == 0x68 && att[20..<28] == Data("authData".utf8))
        assert(att[28..<30] == Data([0x58, UInt8(reg.count)]) && att[30...] == reg)

        // Client data keeps the spec's member order and doesn't escape slashes.
        let client = WebAuthn.clientData(type: "webauthn.get", challenge: "abc-_", origin: "https://example.com", topOrigin: nil)
        assert(String(decoding: client, as: UTF8.self)
               == #"{"type":"webauthn.get","challenge":"abc-_","origin":"https://example.com","crossOrigin":false}"#)
        let framed = WebAuthn.clientData(type: "webauthn.get", challenge: "x", origin: "https://idp.example", topOrigin: "https://shop.example")
        assert(String(decoding: framed, as: UTF8.self).hasSuffix(#""crossOrigin":true,"topOrigin":"https://shop.example"}"#))

        // Origins and RP IDs.
        assert(WebAuthn.origin(scheme: "https", host: "example.com", port: 443) == "https://example.com")
        assert(WebAuthn.origin(scheme: "http", host: "localhost", port: 8080) == "http://localhost:8080")
        assert(WebAuthn.isSecure(scheme: "https", host: "example.com"))
        assert(WebAuthn.isSecure(scheme: "http", host: "localhost"))
        assert(!WebAuthn.isSecure(scheme: "http", host: "example.com"))
        assert(WebAuthn.isValid(rpId: "example.com", for: "login.example.com"))
        assert(WebAuthn.isValid(rpId: "login.example.com", for: "login.example.com"))
        assert(!WebAuthn.isValid(rpId: "other.com", for: "login.example.com"))
        assert(!WebAuthn.isValid(rpId: "ample.com", for: "example.com"))
        assert(!WebAuthn.isValid(rpId: "com", for: "example.com"))
        assert(!WebAuthn.isValid(rpId: "login.example.com", for: "example.com"))
        assert(!WebAuthn.isValid(rpId: "0.1", for: "127.0.0.1"))
        assert(WebAuthn.isValid(rpId: "localhost", for: "localhost"))

        // The signature verifies the way a server checks it.
        let der = try! WebAuthn.signature(authenticatorData: auth, clientData: client, key: key)
        let signature = try! P256.Signing.ECDSASignature(derRepresentation: der)
        assert(key.publicKey.isValidSignature(signature, for: auth + Data(SHA256.hash(data: client))))
        print("Passkey checks passed: CBOR, base64url, COSE, authenticator data, attestation, client data, RP ID, ES256.")
    }
}
