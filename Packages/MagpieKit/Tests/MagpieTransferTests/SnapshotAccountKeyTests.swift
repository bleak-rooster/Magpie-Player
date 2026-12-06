import Foundation
import MagpieCore
import Testing
@testable import MagpieTransfer

/// Round 32 C1 (owner, 2026-12-06): the choices for your account apply only where the receiving device is signed in to
/// the same account, known by a hash, never the address or username in clear (plan §7.2, PD20) (D431).
@Suite struct SnapshotAccountKeyTests {
    @Test func accountChoicesOnlyOnSameAccount() {
        let jordan = SnapshotAccountKey(accountScope: "scope-jordan")
        let sam = SnapshotAccountKey(accountScope: "scope-sam")
        var snapshot = SettingsSnapshotTests.full()
        snapshot.account?.key = jordan
        #expect(snapshot.accountChoices(for: jordan) == snapshot.account)
        #expect(snapshot.accountChoices(for: sam) == nil, "another account's choices never apply")
        #expect(snapshot.accountChoices(for: nil) == nil, "signed out: nothing for an account applies")
        snapshot.account = nil
        #expect(snapshot.accountChoices(for: jordan) == nil)
    }

    @Test func keyIsAStableHashNeverTheScope() throws {
        let scope = "https://music.example|jordan"
        let key = SnapshotAccountKey(accountScope: scope)
        #expect(key == SnapshotAccountKey(accountScope: scope), "the same account gives the same key on every device")
        #expect(key.rawValue.count == 32)
        #expect(key.rawValue.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        #expect(!key.rawValue.contains("jordan") && !key.rawValue.contains("music"))
        #expect(key != SnapshotAccountKey(accountScope: scope + " "))
        // Read back: only 32 lowercase hex digits make a key.
        #expect(SnapshotAccountKey(rawValue: key.rawValue) == key)
        #expect(SnapshotAccountKey(rawValue: "jordan@music.example") == nil)
        #expect(SnapshotAccountKey(rawValue: String(repeating: "A", count: 32)) == nil)
        #expect(SnapshotAccountKey(rawValue: String(repeating: "a", count: 33)) == nil)
    }

    /// A record whose account key isn't a key reads without the account part (never applied to anyone).
    @Test func badAccountKeyDropsTheAccountPart() throws {
        let record = SnapshotRecord(at: Date(), device: .iPhone, body: SettingsSnapshotTests.full())
        var top = try SettingsSnapshotTests.object(record.encoded())
        var body = try #require(top["body"] as? [String: Any])
        var account = try #require(body["account"] as? [String: Any])
        account["key"] = "jordan"
        body["account"] = account
        top["body"] = body
        let back = try #require(SnapshotRecord.read(try JSONSerialization.data(withJSONObject: top)).record)
        #expect(back.body.account == nil)
        #expect(back.body.layout == record.body.layout)
    }
}
