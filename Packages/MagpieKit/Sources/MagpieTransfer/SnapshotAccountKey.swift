import CryptoKit
import Foundation

/// Round 32 C1 (owner, 2026-12-06): which account a snapshot's "for your account" choices belong to (plan §7.2, PD20,
/// D431). A domain-separated SHA-256 of the app's account scope (itself a hash of the first address, the username and
/// the library source), cut to 128 bits: the same account gives the same key on every device, and neither the address
/// nor the username is ever in the snapshot, nor the app's own per-account defaults key.
public struct SnapshotAccountKey: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    /// Only 32 lowercase hex digits make a key (read back from the cloud, bounded).
    public init?(rawValue: String) {
        guard rawValue.utf8.count == 32,
              rawValue.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.rawValue = rawValue
    }

    /// The key for the signed-in account (`AppModel.navidromeScope`).
    public init(accountScope: String) {
        let digest = SHA256.hash(data: Data("magpie.settings.account.v1|\(accountScope)".utf8))
        rawValue = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
