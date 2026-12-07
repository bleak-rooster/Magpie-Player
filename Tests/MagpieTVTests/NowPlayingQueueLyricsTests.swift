import Foundation
import MagpieCore
import Playback
import Testing
import TVCore
@testable import Magpie

/// Round 33 N1 (owner, 2026-12-08; R5): Now Playing's Queue and Lyrics on the TV (D509–D512). A quiet engine stands in
/// for AVFoundation and an in-memory source for the server's lyrics: nothing is streamed or read from a network.

@MainActor
private final class QuietEngine: PlaybackEngine {
    let events: AsyncStream<EngineEvent>
    init() { (events, _) = AsyncStream<EngineEvent>.makeStream() }
    func setItems(_ urls: [(UUID, URL)], startAt: Int) {}
    func play() {}
    func pause() {}
    func seek(to t: TimeInterval) {}
    func next() {}
}

/// Lyrics by song id, counting reads; a song listed in `held` waits until it is let go.
@MainActor
private final class FakeLyrics {
    var bySong: [String: Lyrics] = [:]
    var failing: Set<String> = []
    private(set) var reads: [String] = []
    private var held: [String: CheckedContinuation<Void, Never>] = [:]
    var holding: Set<String> = []

    struct Unreachable: Error {}

    func fetch(_ id: String) async throws -> Lyrics? {
        reads.append(id)
        let answer = bySong[id]   // what the server says now (a held read answers with it later)
        let fails = failing.contains(id)
        if holding.contains(id) { await withCheckedContinuation { held[id] = $0 } }
        if fails { throw Unreachable() }
        return answer
    }

    func release(_ id: String) {
        holding.remove(id)
        held.removeValue(forKey: id)?.resume()
    }

    var isHolding: Bool { !held.isEmpty }
}

@MainActor
@Suite struct TVNowPlayingQueueLyricsTests {
    private func song(_ id: String) -> Song {
        Song(id: id, title: "Song \(id)", artist: "Kestrel", album: "Rooks", duration: 200, libraryId: 1)
    }

    private func model(_ lyrics: FakeLyrics) -> TVNowPlayingModel {
        let np = TVNowPlayingModel(quality: .original, engine: QuietEngine(), publishesToSystem: false)
        np.lyrics.fetch = { try await lyrics.fetch($0) }
        return np
    }

    private let synced = Lyrics(synced: true, lines: [LyricLine(start: 0, text: "One"), LyricLine(start: 4, text: "Two")])

    /// D509: the queue shows the current song first, then what comes next; Select on a coming song plays it (the order
    /// stays), and Select on the current song changes nothing.
    @Test func queueShowsCurrentThenNextAndSelectPlaysOne() throws {
        let np = model(FakeLyrics())
        #expect(np.queueRows.isEmpty)
        np.player.play([song("a"), song("b"), song("c")], startAt: 0)
        #expect(np.queueRows.map(\.entry.song.id) == ["a", "b", "c"])
        #expect(np.queueRows.map(\.isCurrent) == [true, false, false])

        let current = try #require(np.player.queue.current)
        np.playFromQueue(current.id)
        #expect(np.player.queue.current?.id == current.id)
        #expect(np.player.queue.upcoming.map(\.song.id) == ["b", "c"])

        let c = try #require(np.queueRows.first { $0.entry.song.id == "c" })
        np.playFromQueue(c.entry.id)
        #expect(np.player.queue.current?.song.id == "c")
        #expect(np.queueRows.map(\.entry.song.id) == ["c"])
        #expect(np.queueRows.map(\.isCurrent) == [true])
    }

    /// D510: the current song's lyrics are read once and kept in memory; synced lyrics are synced, a song with none says
    /// so, and the answer for an earlier song (a quick skip) never lands on the next one.
    @Test func lyricsReadOnceAndAStaleAnswerNeverLands() async {
        let source = FakeLyrics()
        source.bySong = ["a": synced]
        let np = model(source)

        await np.lyrics.load(songId: "a")
        #expect(np.lyrics.state == .loaded(TVLyricsContent(synced)))
        await np.lyrics.load(songId: "a")
        #expect(source.reads == ["a"])   // kept in memory, not read again

        await np.lyrics.load(songId: "b")   // the server has none
        #expect(np.lyrics.state == .loaded(.none))

        // "c" is slow; the song moves on to "a" before it answers: "c"'s answer is dropped.
        source.bySong["c"] = Lyrics(synced: false, lines: [LyricLine(text: "Late words")])
        source.holding = ["c"]
        let slow = Task { await np.lyrics.load(songId: "c") }
        let deadline = ContinuousClock.now + .seconds(5)
        while !source.isHolding, ContinuousClock.now < deadline { await Task.yield() }
        #expect(np.lyrics.state == .loading)
        await np.lyrics.load(songId: "a")
        source.release("c")
        await slow.value
        #expect(np.lyrics.songId == "a")
        #expect(np.lyrics.state == .loaded(TVLyricsContent(synced)))
    }

    /// D510: a failed read says so and isn't kept; Try Again reads again. Signing out forgets every song's lyrics.
    @Test func failureIsShownAndSignOutForgets() async {
        let source = FakeLyrics()
        source.bySong = ["a": synced]
        source.failing = ["a"]
        let np = model(source)
        await np.lyrics.load(songId: "a")
        #expect(np.lyrics.state == .failed)
        source.failing = []
        await np.lyrics.load(songId: "a", fresh: true)
        #expect(np.lyrics.state == .loaded(TVLyricsContent(synced)))
        #expect(source.reads == ["a", "a"])

        np.sessionChanged(client: nil)
        #expect(np.lyrics.songId == nil)
        await np.lyrics.load(songId: "a")
        #expect(source.reads == ["a", "a", "a"])   // read again: nothing of the old account was kept
    }

    /// Fix round 1 (M2): a read still waiting across a sign-out and back in (the same song id) never lands or is kept:
    /// the old account's words never show on, or stay with, the new one.
    @Test func aReadFromBeforeASignOutNeverLands() async {
        let source = FakeLyrics()
        let old = Lyrics(synced: false, lines: [LyricLine(text: "Old account's words")])
        source.bySong = ["a": old]
        source.holding = ["a"]
        let np = model(source)
        let stale = Task { await np.lyrics.load(songId: "a", fresh: true) }   // Try Again, slow to answer
        let deadline = ContinuousClock.now + .seconds(5)
        while !source.isHolding, ContinuousClock.now < deadline { await Task.yield() }

        np.sessionChanged(client: nil)   // signed out, then in again
        source.holding = []
        source.bySong["a"] = synced
        await np.lyrics.load(songId: "a")
        #expect(np.lyrics.state == .loaded(TVLyricsContent(synced)))

        source.release("a")   // the old read answers now
        await stale.value
        #expect(np.lyrics.state == .loaded(TVLyricsContent(synced)))
        await np.lyrics.load(songId: "a")   // from memory: the new account's words were kept, not the old
        #expect(np.lyrics.state == .loaded(TVLyricsContent(synced)))
        #expect(source.reads == ["a", "a"])
    }

    /// D510: with nothing playing there is nothing to read, and the view says there are no lyrics.
    @Test func noSongNoRead() async {
        let source = FakeLyrics()
        let np = model(source)
        await np.lyrics.load(songId: nil)
        #expect(np.lyrics.state == .loaded(.none))
        #expect(source.reads.isEmpty)
    }
}
