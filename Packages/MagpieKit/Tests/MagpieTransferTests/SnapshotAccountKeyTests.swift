import Foundation
import MagpieCore
import Testing
@testable import MagpieTransfer

/// Round 32 C1 (owner, 2026-12-06): the choices for your account apply only where the receiving device is signed in to
/// the same account, known by a salted, stretched hash, never the address or username in clear (plan §7.2, PD20) (D431).
/// Fix round 1 (security M2): PBKDF2-HMAC-SHA256 under a random salt kept in the record.
@Suite struct SnapshotAccountKeyTests {
    @Test func accountChoicesOnlyOnSameAccount() {
        var snapshot = SettingsSnapshotTests.full()
        snapshot.account?.key = SnapshotAccountKey(accountScope: "scope-jordan")
        #expect(snapshot.accountChoices(forScope: "scope-jordan") == snapshot.account)
        #expect(snapshot.accountChoices(forScope: "scope-sam") == nil, "another account's choices never apply")
        #expect(snapshot.accountChoices(forScope: nil) == nil, "signed out: nothing for an account applies")
        snapshot.account = nil
        #expect(snapshot.accountChoices(forScope: "scope-jordan") == nil)
    }

    /// Fix round 1 (security M2): stretched under a per-record salt.
    @Test func saltedStretchedKey() throws {
        let scope = "0123456789abcdef01234567"
        #expect(SnapshotAccountKey.iterations == 200_000)
        let a = SnapshotAccountKey(accountScope: scope)
        let b = SnapshotAccountKey(accountScope: scope)
        #expect(a.salt != b.salt, "a new random salt each time")
        #expect(a.hash != b.hash, "the same account under different salts gives different keys")
        let again = SnapshotAccountKey(accountScope: scope, salt: a.salt)
        #expect(again == a, "the same account and salt give the same key")
        #expect(a.matches(accountScope: scope) && b.matches(accountScope: scope))
        #expect(!a.matches(accountScope: scope + "0"), "another account doesn't match")
        #expect(a.hash.utf8.count == 32 && a.salt.utf8.count == 32)
        #expect(!a.hash.contains("0123456789abcdef01234567"))
        // Read back: only 32 lowercase hex digits each.
        #expect(SnapshotAccountKey(hash: a.hash, salt: a.salt) == a)
        #expect(SnapshotAccountKey(hash: "jordan@music.example", salt: a.salt) == nil)
        #expect(SnapshotAccountKey(hash: a.hash, salt: String(repeating: "A", count: 32)) == nil)
        #expect(SnapshotAccountKey(hash: a.hash, salt: String(repeating: "a", count: 33)) == nil)
        #expect(SnapshotAccountKey(hash: a.hash, salt: "") == nil)
    }

    /// A record whose account key or salt isn't well formed reads without the account part (never applied to anyone).
    @Test func badAccountKeyDropsTheAccountPart() throws {
        let record = SnapshotRecord(at: Date(), device: .iPhone, body: SettingsSnapshotTests.full())
        for (field, bad) in [("key", "jordan"), ("salt", "zz"), ("salt", String(repeating: "f", count: 5_000))] {
            var top = try SettingsSnapshotTests.object(record.encoded())
            var body = try #require(top["body"] as? [String: Any])
            var account = try #require(body["account"] as? [String: Any])
            account[field] = bad
            body["account"] = account
            top["body"] = body
            let back = try #require(SnapshotRecord.read(try JSONSerialization.data(withJSONObject: top)).record)
            #expect(back.body.account == nil, "\(field) = \(bad.prefix(10))…")
            #expect(back.body.layout == record.body.layout)
        }
    }
}
