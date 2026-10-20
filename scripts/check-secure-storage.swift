import CryptoKit
import Foundation

@main
struct SecureStorageCheck {
    static func main() {
        let key = SymmetricKey(size: .bits256)
        let plain = Data("{\"spaces\":[]}".utf8)
        let sealed = SecureStorage.seal(plain, with: key)!
        assert(SecureStorage.isSealed(sealed) && sealed != plain, "not encrypted")
        assert(!sealed.contains(plain), "plaintext leaked")
        assert(SecureStorage.open(sealed, with: key) == plain, "roundtrip failed")
        assert(SecureStorage.open(sealed, with: SymmetricKey(size: .bits256)) == nil, "wrong key opened data")
        assert(SecureStorage.open(sealed, with: nil) == nil, "opened without a key")
        var tampered = sealed
        tampered[tampered.count - 1] ^= 1
        assert(SecureStorage.open(tampered, with: key) == nil, "tampering not detected")
        assert(SecureStorage.open(plain, with: key) == plain, "legacy plaintext must pass through once")
        assert(SecureStorage.seal(plain, with: nil) == nil, "sealed without a key")
        print("Secure storage checks passed: AES-GCM roundtrip, wrong key, tampering, legacy plaintext.")
    }
}
