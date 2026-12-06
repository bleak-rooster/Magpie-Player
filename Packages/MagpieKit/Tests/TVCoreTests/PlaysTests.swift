import Foundation
import MagpieCore
import os
import Testing
@testable import TVCore

/// Round 32 T4 (owner, 2026-12-06): the TV counts plays on its own server through Navidrome's scrobble call only
/// (PD17; D478, D479). Every test runs against a recording sender; nothing leaves the process.

/// Records every scrobble; fails while `failing` is set.
final class RecordingPlaySender: TVPlaySending, @unchecked Sendable {
    struct Sent: Equatable { var songId: String; var submission: Bool; var at: Date? }
    private let lock = OSAllocatedUnfairLock<(sent: [Sent], failing: Bool)>(initialState: ([], false))
    var sent: [Sent] { lock.withLock { $0.sent } }
    var submissions: [Sent] { sent.filter(\.submission) }
    func setFailing(_ failing: Bool) { lock.withLock { $0.failing = failing } }
    func scrobble(songId: String, submission: Bool, at: Date?) async throws {
        let failing = lock.withLock { s -> Bool in
            if !s.failing { s.sent.append(Sent(songId: songId, submission: submission, at: at)) }
            return s.failing
        }
        if failing { throw URLError(.notConnectedToInternet) }
    }
}

private func song(_ id: String, library: Int? = nil) -> Song {
    Song(id: id, title: "Song \(id)", artist: "Artist", album: "Album", duration: 200, libraryId: library)
}

private func freshDefaults() -> UserDefaults {
    let name = "tv-plays-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Suite struct TVPlaysTests {
    /// D29 on the TV: a song of the Finds library is never sent, neither as now playing nor as a play, whether the
    /// song carries its library id or is known from the Finds library's songs; and while the Finds library's songs
    /// aren't known yet, a song without a library id isn't sent either (fail closed).
    @Test func findsNeverCounted() async {
        let sender = RecordingPlaySender()
        let plays = TVPlays(pending: TVPendingPlays(defaults: freshDefaults()))
        plays.setSender(sender, account: "acct")
        plays.update(TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: 7, findsSongIds: nil))

        await plays.record(song("f1", library: 7), submission: false, at: nil)
        await plays.record(song("f1", library: 7), submission: true, at: .now)
        await plays.record(song("nolib"), submission: true, at: .now)   // finds' songs not known yet
        #expect(sender.sent.isEmpty)

        plays.update(TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: 7, findsSongIds: ["f2"]))
        await plays.record(song("f2"), submission: true, at: .now)        // a find by the Finds library's songs
        await plays.record(song("m1", library: 1), submission: true, at: .now)
        await plays.record(song("m2"), submission: true, at: .now)
        #expect(sender.submissions.map(\.songId) == ["m1", "m2"])
        #expect(plays.pendingCount == 0)
    }

    /// PD17: with more than one library and the Finds library not known (no transfer, not chosen), nothing is
    /// counted, and nothing is queued to go later either. One library: counted. Libraries not read yet: nothing.
    @Test func nothingCountedUntilFindsLibraryKnownWithSeveralLibraries() async {
        let sender = RecordingPlaySender()
        let plays = TVPlays(pending: TVPendingPlays(defaults: freshDefaults()))
        plays.setSender(sender, account: "acct")

        plays.update(TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: nil, findsSongIds: nil))
        #expect(plays.rule.blocked == .findsLibraryUnknown)
        await plays.record(song("m1", library: 1), submission: false, at: nil)
        await plays.record(song("m1", library: 1), submission: true, at: .now)
        #expect(sender.sent.isEmpty)
        #expect(plays.pendingCount == 0)

        plays.update(TVPlaysRule(countPlays: true, libraryCount: nil, findsLibrary: nil, findsSongIds: nil))
        #expect(plays.rule.blocked == .librariesUnknown)
        await plays.record(song("m1"), submission: true, at: .now)
        #expect(sender.sent.isEmpty)

        plays.update(TVPlaysRule(countPlays: true, libraryCount: 1, findsLibrary: nil, findsSongIds: nil))
        #expect(plays.rule.blocked == nil)
        await plays.record(song("m1"), submission: true, at: .now)
        #expect(sender.submissions.map(\.songId) == ["m1"])

        plays.update(TVPlaysRule(countPlays: false, libraryCount: 1, findsLibrary: nil, findsSongIds: nil))
        #expect(plays.rule.blocked == .off)
        await plays.record(song("m2"), submission: true, at: .now)
        #expect(sender.submissions.map(\.songId) == ["m1"])
    }

    /// Plays that couldn't go wait in the TV's UserDefaults, at most 200 (the oldest go first), and go oldest first
    /// once the server answers; a find among them is still never sent, and a different account's are never sent.
    @Test func queueCappedAt200() async {
        let defaults = freshDefaults()
        let sender = RecordingPlaySender()
        let plays = TVPlays(pending: TVPendingPlays(defaults: defaults))
        plays.setSender(sender, account: "acct")
        plays.update(TVPlaysRule(countPlays: true, libraryCount: 1, findsLibrary: nil, findsSongIds: nil))
        sender.setFailing(true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<230 {
            await plays.record(song("s\(i)"), submission: true, at: start.addingTimeInterval(Double(i)))
        }
        #expect(plays.pendingCount == TVPendingPlays.limit)
        #expect(TVPendingPlays.limit == 200)
        // Kept across launches, in the TV's own UserDefaults.
        let reread = TVPendingPlays(defaults: defaults)
        #expect(reread.all.count == 200)
        #expect(reread.all.first?.songId == "s30")
        #expect(reread.all.last?.songId == "s229")

        sender.setFailing(false)
        await plays.drain()
        #expect(sender.submissions.count == 200)
        #expect(sender.submissions.first?.songId == "s30")
        #expect(sender.submissions.first?.at == start.addingTimeInterval(30))
        #expect(plays.pendingCount == 0)

        // Another account signs in: what the first one left is forgotten, never sent on the new one.
        sender.setFailing(true)
        await plays.record(song("x"), submission: true, at: start)
        #expect(plays.pendingCount == 1)
        sender.setFailing(false)
        plays.setSender(sender, account: "other")
        await plays.drain()
        #expect(!sender.submissions.contains { $0.songId == "x" })
        #expect(plays.pendingCount == 0)
    }

    /// A damaged or oversized saved list reads as empty, never a trap.
    @Test func damagedSavedListReadsAsEmpty() {
        let defaults = freshDefaults()
        defaults.set(Data("not json".utf8), forKey: TVPendingPlays.key)
        #expect(TVPendingPlays(defaults: defaults).all.isEmpty)
        defaults.set(Data(repeating: 0x20, count: TVPendingPlays.maxBytes + 1), forKey: TVPendingPlays.key)
        #expect(TVPendingPlays(defaults: defaults).all.isEmpty)
    }

    /// Fix round 1 (M1): a waiting play without a library id, while the Finds library's songs aren't known, keeps
    /// waiting (it may or may not be a find); once they are known it goes, or is dropped if it is a find.
    @Test func waitingPlayOfUnknownLibraryKeepsWaiting() async {
        let sender = RecordingPlaySender()
        let plays = TVPlays(pending: TVPendingPlays(defaults: freshDefaults()))
        plays.setSender(sender, account: "acct")
        plays.update(TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: 7, findsSongIds: []))
        sender.setFailing(true)
        await plays.record(song("m1"), submission: true, at: .now)
        await plays.record(song("f1"), submission: true, at: .now)
        #expect(plays.pendingCount == 2)

        sender.setFailing(false)
        plays.update(TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: 7, findsSongIds: nil))
        await plays.drain()
        #expect(sender.sent.isEmpty)
        #expect(plays.pendingCount == 2)   // not dropped: not known yet

        plays.update(TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: 7, findsSongIds: ["f1"]))
        await plays.drain()
        #expect(sender.submissions.map(\.songId) == ["m1"])
        #expect(plays.pendingCount == 0)   // the find was dropped
    }
}
