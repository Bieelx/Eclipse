import CryptoKit
import Foundation

nonisolated enum LoginHost {
    /// Same host, or one is a subdomain of the other (accounts.example.com ↔ example.com). Never by
    /// shared suffix alone, so a.co.uk can't see b.co.uk's logins.
    static func matches(_ saved: String, _ page: String) -> Bool {
        saved == page || page.hasSuffix("." + saved) || saved.hasSuffix("." + page)
    }
}

// MARK: - TOTP

/// RFC 6238 codes from an otpauth://totp URL (SHA-1/256/512, any digits and period).
nonisolated struct TOTP {
    let secret: Data
    var digits = 6
    var period = 30.0
    var algorithm = "SHA1"

    init?(_ uri: String) {
        guard let components = URLComponents(string: uri.trimmingCharacters(in: .whitespaces)),
              components.scheme == "otpauth", components.host == "totp",
              let raw = components.queryItems?.first(where: { $0.name.lowercased() == "secret" })?.value,
              let secret = Self.base32(raw) else { return nil }
        self.secret = secret
        for item in components.queryItems ?? [] {
            switch item.name.lowercased() {
            case "digits": digits = Int(item.value ?? "") ?? 6
            case "period": period = Double(item.value ?? "") ?? 30
            case "algorithm": algorithm = item.value?.uppercased() ?? "SHA1"
            default: break
            }
        }
    }

    init(secret: Data, digits: Int = 6, algorithm: String = "SHA1") {
        self.secret = secret
        self.digits = digits
        self.algorithm = algorithm
    }

    func code(at date: Date = Date()) -> String {
        var counter = UInt64(date.timeIntervalSince1970 / period).bigEndian
        let message = Data(bytes: &counter, count: 8)
        let key = SymmetricKey(data: secret)
        let mac: [UInt8] = switch algorithm {
        case "SHA256": Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case "SHA512": Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        default: Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let value = (UInt32(mac[offset] & 0x7f) << 24 | UInt32(mac[offset + 1]) << 16
                     | UInt32(mac[offset + 2]) << 8 | UInt32(mac[offset + 3]))
        let modulo = (0..<digits).reduce(UInt32(1)) { r, _ in r &* 10 }
        let code = String(value % modulo)
        return String(repeating: "0", count: max(0, digits - code.count)) + code
    }

    /// Seconds left in the current period.
    func remaining(at date: Date = Date()) -> Int { Int(period - date.timeIntervalSince1970.truncatingRemainder(dividingBy: period)) }

    static func base32(_ text: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, value = 0
        var out = Data()
        for char in text.uppercased() where char != "=" && char != " " && char != "-" {
            guard let index = alphabet.firstIndex(of: char) else { return nil }
            value = value << 5 | index
            bits += 5
            if bits >= 8 {
                out.append(UInt8((value >> (bits - 8)) & 0xff))
                bits -= 8
            }
        }
        return out.isEmpty ? nil : out
    }
}

// MARK: - CSV

nonisolated enum CSV {
    /// RFC 4180: quoted fields, doubled quotes, commas and newlines inside quotes.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false
        var chars = text.makeIterator()
        var pending: Character?
        while let char = pending ?? chars.next() {
            pending = nil
            if quoted {
                if char == "\"" {
                    let next = chars.next()
                    if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                } else { field.append(char) }
            } else {
                switch char {
                case "\"": quoted = true
                case ",": row.append(field); field = ""
                case "\n", "\r\n", "\r":
                    row.append(field); field = ""
                    if row != [""] { rows.append(row) }
                    row = []
                default: field.append(char)
                }
            }
        }
        row.append(field)
        if row != [""] { rows.append(row) }
        return rows
    }
}
