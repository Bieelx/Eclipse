import Foundation

@main
struct PasswordsCheck {
    static func main() {
        // RFC 6238 test vectors (SHA-1, 8 digits, secret "12345678901234567890").
        let rfc = TOTP(secret: Data("12345678901234567890".utf8), digits: 8)
        assert(rfc.code(at: Date(timeIntervalSince1970: 59)) == "94287082")
        assert(rfc.code(at: Date(timeIntervalSince1970: 1_111_111_109)) == "07081804")
        assert(rfc.code(at: Date(timeIntervalSince1970: 20_000_000_000)) == "65353130")
        // otpauth URL as exported by Apple Passwords; base32 "GEZDGNBVGY3TQOJQ" = "1234567890".
        let uri = TOTP("otpauth://totp/Example:me?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Example")!
        assert(uri.secret == Data("12345678901234567890".utf8))
        assert(uri.code(at: Date(timeIntervalSince1970: 59)) == "287082")
        assert(TOTP("https://example.com") == nil)
        for parameter in ["digits=0", "digits=-1", "digits=100", "digits=no", "period=0", "period=-1", "period=nan", "period=inf", "period=1e-300", "period=1e100", "algorithm=MD5"] {
            assert(TOTP("otpauth://totp/Test?secret=JBSWY3DPEHPK3PXP&" + parameter) == nil, "Unsafe TOTP accepted: \(parameter)")
        }
        // CSV: quotes, commas and newlines inside fields, doubled quotes.
        let rows = CSV.parse("Title,URL,Username,Password,OTPAuth\r\nA,https://a.com/login,\"me, too\",\"p\"\"w\nx\",\n")
        assert(rows.count == 2 && rows[1] == ["A", "https://a.com/login", "me, too", "p\"w\nx", ""])
        // Logins only cross between a host and its subdomains.
        assert(LoginHost.matches("example.com", "accounts.example.com"))
        assert(LoginHost.matches("accounts.example.com", "example.com"))
        assert(!LoginHost.matches("a.co.uk", "b.co.uk"))
        assert(!LoginHost.matches("example.com", "evilexample.com"))
        print("Password checks passed: TOTP (RFC 6238), otpauth, CSV, host matching.")
    }
}
