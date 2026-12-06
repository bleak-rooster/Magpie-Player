import CommonCrypto
import Foundation

/// Round 32 C1 (owner, 2026-12-06): which account a snapshot's "for your account" choices belong to (plan §7.2, PD20,
/// D431). The app's account scope (itself a hash of the first address, the username and the library source) stretched
/// with PBKDF2-HMAC-SHA256, `iterations` rounds, under a random 16-byte salt kept beside it in the record (fix round 1,
/// security M2: a plain hash of a home address and a common username could be guessed by trying them all). The receiver
/// derives with the record's salt to compare. Neither the address nor the username is ever in the snapshot.
///
/// Deriving takes a noticeable moment by design: the app does it off the main actor, once per account for publishing and
/// once per copy for comparing.
public struct SnapshotAccountKey: Hashable, Sendable {
    public static let iterations = 200_000
    public static let saltBytes = 16
    public static let hashBytes = 16

    /// The derived key, 32 lowercase hex digits.
    public let hash: String
    /// The salt, 32 lowercase hex digits.
    public let salt: String

    /// Read back from the cloud: both exactly 32 lowercase hex digits, else none.
    public init?(hash: String, salt: String) {
        guard Self.isHex(hash, bytes: Self.hashBytes), Self.isHex(salt, bytes: Self.saltBytes) else { return nil }
        self.hash = hash
        self.salt = salt
    }

    /// The key for the signed-in account (`AppModel.navidromeScope`) under `salt` (32 hex digits; a new random one when
    /// nil or malformed).
    public init(accountScope: String, salt: String? = nil) {
        let salt = salt.flatMap { Self.isHex($0, bytes: Self.saltBytes) ? $0 : nil } ?? Self.randomSalt()
        self.salt = salt
        self.hash = Self.derive(accountScope, salt: salt)
    }

    /// Whether `accountScope` is this key's account (derived again with this key's salt).
    public func matches(accountScope: String) -> Bool {
        let derived = Self.derive(accountScope, salt: salt)
        return derived.utf8.count == hash.utf8.count
            && zip(derived.utf8, hash.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func randomSalt() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<saltBytes).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }

    static func derive(_ scope: String, salt: String) -> String {
        let password = Array("magpie.settings.account.v1|\(scope)".utf8)
        let saltData = Self.bytes(hex: salt)
        var out = [UInt8](repeating: 0, count: hashBytes)
        let status = password.withUnsafeBufferPointer { pw in
            saltData.withUnsafeBufferPointer { s in
                pw.withMemoryRebound(to: Int8.self) { pwChars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pwChars.baseAddress, pw.count, s.baseAddress, s.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &out, out.count)
                }
            }
        }
        // A failure (never seen) gives a key that matches nothing.
        guard status == kCCSuccess else { return String(repeating: "0", count: hashBytes * 2) + "!" }
        return out.map { String(format: "%02x", $0) }.joined()
    }

    static func isHex(_ text: String, bytes: Int) -> Bool {
        text.utf8.count == bytes * 2 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func bytes(hex: String) -> [UInt8] {
        let digits = Array(hex.utf8)
        func value(_ c: UInt8) -> UInt8 { c >= 97 ? c - 87 : c - 48 }
        return stride(from: 0, to: digits.count - 1, by: 2).map { value(digits[$0]) << 4 | value(digits[$0 + 1]) }
    }
}
