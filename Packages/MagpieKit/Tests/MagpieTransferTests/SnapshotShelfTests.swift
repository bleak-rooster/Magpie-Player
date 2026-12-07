import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import MagpieTransfer

/// Round 32 C1 (owner, 2026-12-06): one key per publishing install, `v1.settings.<install id>`; the newest is offered
/// and several are listed by device and time (plan §7.1) (D430).
@Suite struct SnapshotShelfTests {
    static let me = "11111111-1111-4111-8111-111111111111"
    static let phone = "22222222-2222-4222-8222-222222222222"
    static let pad = "33333333-3333-4333-8333-333333333333"

    static func record(_ seconds: TimeInterval, _ device: SnapshotDevice) -> SnapshotRecord {
        SnapshotRecord(at: Date(timeIntervalSince1970: seconds), device: device, body: SettingsSnapshotTests.full())
    }

    @Test func publishWritesOneKeyPerInstall() throws {
        let cloud = FakeSettingsCloud()
        let shelf = SnapshotShelf(cloud: cloud)
        #expect(shelf.publish(Self.record(10, .iPhone), installId: Self.me))
        #expect(shelf.publish(Self.record(20, .iPhone), installId: Self.me))
        #expect(cloud.keys() == ["v1.settings.\(Self.me)"])
        #expect(cloud.writes.map(\.key) == ["v1.settings.\(Self.me)", "v1.settings.\(Self.me)"])
        #expect(shelf.ownRecord(installId: Self.me)?.at == Date(timeIntervalSince1970: 20))
        // A made-up install id is never a key.
        #expect(!shelf.publish(Self.record(30, .iPhone), installId: "../../etc"))
        #expect(SnapshotShelf.key(installId: "has space") == nil)
        #expect(cloud.keys().count == 1)
    }

    @Test func entriesExcludeThisInstallAndListNewestFirst() throws {
        let cloud = FakeSettingsCloud()
        cloud.put(Self.record(100, .iPhone), installId: Self.phone)
        cloud.put(Self.record(300, .iPad), installId: Self.pad)
        cloud.put(Self.record(999, .iPhone), installId: Self.me)
        let shelf = SnapshotShelf(cloud: cloud)
        let entries = shelf.entries(excluding: Self.me)
        #expect(entries.map(\.device) == [.iPad, .iPhone])
        #expect(entries.map(\.at) == [Date(timeIntervalSince1970: 300), Date(timeIntervalSince1970: 100)])
        #expect(entries.allSatisfy { $0.record != nil })
        #expect(shelf.newest(excluding: Self.me)?.device == .iPad)
    }

    @Test func newerAndUnreadableEntries() throws {
        let cloud = FakeSettingsCloud()
        var top = try SettingsSnapshotTests.object(Self.record(500, .iPhone).encoded())
        top["v"] = 3
        cloud.setData(try JSONSerialization.data(withJSONObject: top), forKey: "v1.settings.\(Self.phone)")
        cloud.setData(Data("garbage".utf8), forKey: "v1.settings.\(Self.pad)")
        cloud.setData(Data("{}".utf8), forKey: "someone.else")   // not ours: never read
        cloud.put(Self.record(100, .iPad), installId: "44444444-4444-4444-8444-444444444444")
        let shelf = SnapshotShelf(cloud: cloud)
        let entries = shelf.entries(excluding: Self.me)
        #expect(entries.count == 2, "the unreadable one isn't listed")
        #expect(entries.first?.isNewer == true && entries.first?.device == .iPhone)
        // The newest offered is the newest that can be used.
        #expect(shelf.newest(excluding: Self.me)?.at == Date(timeIntervalSince1970: 100))
        // A key from a later scheme (v2.settings.…) is listed as newer, never read as v1.
        cloud.setData(try #require(Self.record(900, .iPad).encoded()), forKey: "v2.settings.\(Self.pad)")
        #expect(shelf.entries(excluding: Self.me).first?.isNewer == true)
        #expect(shelf.newest(excluding: Self.me)?.at == Date(timeIntervalSince1970: 100))
    }

    @Test func withdrawRemovesOnlyThisInstall() {
        let cloud = FakeSettingsCloud()
        cloud.put(Self.record(100, .iPhone), installId: Self.phone)
        let shelf = SnapshotShelf(cloud: cloud)
        _ = shelf.publish(Self.record(200, .iPad), installId: Self.me)
        shelf.withdraw(installId: Self.me)
        #expect(cloud.keys() == ["v1.settings.\(Self.phone)"])
    }

    /// Fix round 2 (N1): a crowded store is bounded: every key's time is peeked from the record's first bytes (written
    /// with sorted keys, so `"at"` comes first), only the newest `4 × maxEntries` are decoded, at most `maxEntries` are
    /// listed, newest first, and the newest is never missed (keys stored in an order unrelated to time).
    @Test func manyKeysAreBounded() {
        let cloud = FakeSettingsCloud()
        for i in 0..<100 {
            // Ids in reverse of time, so key order can't stand in for the newest.
            cloud.put(Self.record(TimeInterval(i), .iPhone), installId: String(format: "00000000-0000-4000-8000-%012d", 999 - i))
        }
        let (entries, decoded) = SnapshotShelf(cloud: cloud).listing(excluding: Self.me)
        #expect(decoded == SnapshotShelf.maxDecoded && SnapshotShelf.maxDecoded == 4 * SnapshotShelf.maxEntries)
        #expect(entries.count == SnapshotShelf.maxEntries)
        let times = entries.compactMap(\.at)
        #expect(times == (84...99).reversed().map { Date(timeIntervalSince1970: TimeInterval($0)) }, "the newest, newest first")
    }

    /// Fix round 2 (N1): the time a record was written, read from its first bytes without decoding it; nil when the
    /// record doesn't start that way (then it is decoded only if there's room).
    @Test func peekedTimes() throws {
        let data = try #require(Self.record(1_765_000_123.456, .iPad).encoded())
        #expect(SnapshotRecord.peekAt(data) == Date(timeIntervalSince1970: 1_765_000_123.456))
        #expect(SnapshotRecord.peekAt(Data(#"{"body":{},"at":5}"#.utf8)) == nil)
        #expect(SnapshotRecord.peekAt(Data(#"{"at":-5,"#.utf8)) == nil)
        #expect(SnapshotRecord.peekAt(Data(#"{"at":99999999999999999999999,"#.utf8)) == nil)
        #expect(SnapshotRecord.peekAt(Data("garbage".utf8)) == nil)
        // A record that can't be peeked still lists when there is room.
        let cloud = FakeSettingsCloud()
        cloud.setData(Data(#"{"device":"iPad","v":1,"at":7000,"body":{}}"#.utf8), forKey: "v1.settings.\(Self.pad)")
        #expect(SnapshotShelf(cloud: cloud).entries(excluding: Self.me).first?.device == .iPad)
    }

    /// Round 33 S1 (owner, 2026-12-08, R1): "Replace iCloud's settings with this iPhone's" leaves this install's snapshot
    /// only: every other snapshot key goes, listed or not (a newer Magpie's, an unreadable one, one past the listing's
    /// cap), and nothing that isn't a snapshot's key is touched (D501).
    @Test func removeOthersLeavesOnlyThisInstall() throws {
        let cloud = FakeSettingsCloud()
        cloud.put(Self.record(100, .iPhone), installId: Self.phone)
        cloud.setData(try #require(Self.record(900, .iPad).encoded()), forKey: "v2.settings.\(Self.pad)")
        cloud.setData(Data("garbage".utf8), forKey: "v1.settings.44444444-4444-4444-8444-444444444444")
        for i in 0..<20 {
            cloud.put(Self.record(TimeInterval(i), .iPad), installId: String(format: "00000000-0000-4000-8000-%012d", i))
        }
        cloud.setData(Data("{}".utf8), forKey: "someone.else")
        let shelf = SnapshotShelf(cloud: cloud)
        #expect(shelf.publish(Self.record(1_000, .iPhone), installId: Self.me))
        #expect(shelf.removeOthers(excluding: Self.me) == 23)
        #expect(cloud.keys() == ["someone.else", "v1.settings.\(Self.me)"])
        #expect(shelf.entries(excluding: Self.me).isEmpty)
        #expect(shelf.ownRecord(installId: Self.me)?.at == Date(timeIntervalSince1970: 1_000))
        // A bad install id removes nothing (it could never have published).
        cloud.put(Self.record(100, .iPhone), installId: Self.phone)
        #expect(shelf.removeOthers(excluding: "../../etc") == 0)
        #expect(cloud.keys().count == 3)
    }
}
