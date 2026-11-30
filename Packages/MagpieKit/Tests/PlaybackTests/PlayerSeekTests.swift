import Foundation
import MagpieCore
import Testing
@testable import Playback

/// Round 30 A (owner item 1, 2026-11-30): a seek always lands, in the app and the car, whether the song streams, plays
/// from a download or from the cache. A stale tick from before the seek no longer puts the old place back (D396), a seek
/// made while nothing is loaded is where the song starts when it plays (D398), and Previous still starts at 0 (D235).
@MainActor
@Suite struct PlayerSeekTests {
    // MARK: - Fakes

    /// Records what the player asks of its engine, in order.
    @MainActor final class SeekEngine: PlaybackEngine {
        enum Call: Equatable { case setItems(Int), seek(TimeInterval), play, pause }
        let events: AsyncStream<EngineEvent>
        private(set) var calls: [Call] = []
        init() { events = AsyncStream { $0.finish() } }
        func setItems(_ urls: [(UUID, URL)], startAt: Int) { calls.append(.setItems(urls.count)) }
        func play() { calls.append(.play) }
        func pause() { calls.append(.pause) }
        func seek(to t: TimeInterval) { calls.append(.seek(t)) }
        func next() {}
        var seeks: [TimeInterval] { calls.compactMap { if case .seek(let t) = $0 { t } else { nil } } }
        /// The seeks sent after the last `setItems` that loaded something.
        var seeksSinceLastLoad: [TimeInterval] {
            let start = calls.lastIndex { if case .setItems(let n) = $0 { n > 0 } else { false } } ?? -1
            return calls[(start + 1)...].compactMap { if case .seek(let t) = $0 { t } else { nil } }
        }
    }

    /// Streams by default (an original, so seeks go to the engine); `files` play from the phone.
    @MainActor final class URLs: StreamURLProvider {
        var files: Set<String> = []
        func streamURL(for song: Song) -> URL {
            if files.contains(song.id) { return URL(filePath: "/tmp/magpie-r30/\(song.id).flac") }
            return URL(string: "https://music.example/rest/stream?id=\(song.id)&format=raw&estimateContentLength=true")!
        }
        func originalURL(for song: Song) -> URL? { nil }
        func isOriginal(_ url: URL) -> Bool { true }
    }

    /// A clock the test moves.
    final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        func advance(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
    }

    struct Nothing: Scrobbler { func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {} }

    static func song(_ id: String) -> Song { Song(id: id, title: id, artist: "A", album: "B", duration: 300) }

    @MainActor struct Rig {
        let player: Player
        let engine: SeekEngine
        let urls: URLs
        let clock: Clock
        var id: UUID { player.queue.current!.id }
    }

    func rig(_ songs: [String] = ["1", "2"]) -> Rig {
        let engine = SeekEngine(), urls = URLs(), clock = Clock()
        let player = Player(engine: engine, scrobbler: Nothing(), urls: urls, now: { clock.now })
        player.play(songs.map(Self.song), startAt: 0)
        return Rig(player: player, engine: engine, urls: urls, clock: clock)
    }

    /// The engine plays on from `a` to `b`, a tick every half second of the test's clock.
    func play(_ r: Rig, from a: TimeInterval, to b: TimeInterval) {
        var t = a + 0.5
        while t <= b + 0.001 {
            r.clock.advance(0.5)
            r.player.handle(.time(r.id, t, duration: nil))
            t += 0.5
        }
    }

    // MARK: - D396: a seek holds its place until the song gets there

    /// H1: the engine's periodic tick from before the seek (AVFoundation reports the old time until the seek is done)
    /// put the scrubber and the car's elapsed time back where they were, and "it continues normal playback".
    @Test func seekThenStaleTickKeepsTheTarget() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.seek(200)
        r.clock.advance(0.5)
        r.player.handle(.time(r.id, 10.5, duration: nil))   // stale: from before the seek
        #expect(r.player.position == 200)
        r.clock.advance(0.5)
        r.player.handle(.time(r.id, 200.4, duration: nil))   // landed
        #expect(r.player.position == 200.4)
        play(r, from: 200.4, to: 205)
        #expect(r.player.position > 204.5, "after it lands, the song is followed")
    }

    @Test func secondSeekWhilePendingWins() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.seek(200)
        r.player.seek(50)
        r.clock.advance(0.5)
        r.player.handle(.time(r.id, 200.5, duration: nil))   // the first seek landing late
        #expect(r.player.position == 50)
        r.player.handle(.time(r.id, 10.5, duration: nil))
        #expect(r.player.position == 50)
        r.player.handle(.time(r.id, 50.5, duration: nil))
        #expect(r.player.position == 50.5)
        #expect(r.engine.seeks == [200, 50])
    }

    @Test func seekResentOnceThenFollowsTheEngine() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.seek(200)
        play(r, from: 10, to: 13.5)   // 3.5 s of the old place
        #expect(r.player.position == 200)
        #expect(r.engine.seeks == [200])
        play(r, from: 13.5, to: 14)   // 4 s: sent once more
        #expect(r.engine.seeks == [200, 200])
        #expect(r.player.position == 200)
        play(r, from: 14, to: 17.5)   // within 4 s of the re-send: still held
        #expect(r.player.position == 200)
        play(r, from: 17.5, to: 18)   // 4 s after the re-send, a second miss: follow the engine
        #expect(r.engine.seeks == [200, 200], "only one re-send")
        #expect(r.player.position == 18)
        play(r, from: 18, to: 21)
        #expect(r.player.position == 21)
    }

    @Test func relativeSeekStartsFromThePendingTarget() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.seek(200)
        r.clock.advance(0.5)
        r.player.handle(.time(r.id, 10.5, duration: nil))
        r.player.seek(r.player.position + 15)   // VoiceOver's adjust
        #expect(r.engine.seeks.last == 215)
    }

    /// A tick that comes late (ticks come less often in the background) after the song has played on past the target
    /// counts as landed: the seek isn't sent again (which would jump back).
    @Test func lateTickPastTheTargetLands() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.seek(200)
        r.clock.advance(6)
        r.player.handle(.time(r.id, 205.5, duration: nil))
        #expect(r.player.position == 205.5)
        #expect(r.engine.seeks == [200])
    }

    /// Fix round 1 (review M1): the landing window grows only by time spent playing. Paused at 100, a seek to 90 that
    /// hasn't landed, a minute's pause, then Play: the engine's stale 100.5 is not "the song played on past the target".
    @Test func pausedSeekWindowGrowsOnlyWhilePlaying() {
        let r = rig()
        play(r, from: 0, to: 100)
        r.player.toggle()   // pause
        r.player.seek(90)
        r.clock.advance(60)
        r.player.toggle()   // play
        r.clock.advance(0.5)
        r.player.handle(.time(r.id, 100.5, duration: nil))
        #expect(r.player.position == 90, "the target is kept")
        play(r, from: 100.5, to: 104.5)   // still the old place after 4 s of playing: sent once more
        #expect(r.engine.seeks == [90, 90])
    }

    /// A new song: nothing of the last song's seek applies.
    @Test func aNewSongForgetsThePendingSeek() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.seek(200)
        r.player.next()
        r.clock.advance(0.5)
        r.player.handle(.time(r.id, 0.5, duration: nil))
        #expect(r.player.position == 0.5)
    }

    // MARK: - D398: a seek while stopped is kept

    /// H3: with nothing loaded (the song failed) a seek moved the scrubber, but Play loaded the song from the start.
    @Test func seekWhileStoppedPlaysFromThere() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.handle(.failed(r.id, "The network connection was lost."))
        #expect(r.player.isPlaying == false)
        r.player.seek(90)
        r.player.toggle()
        #expect(r.player.isPlaying)
        #expect(r.engine.seeksSinceLastLoad == [90], "\(r.engine.calls)")
        #expect(r.player.position == 90)
    }

    /// Stop after current paused on the next song with nothing loaded: a seek there is where it starts.
    @Test func seekAfterTheQueueEndedPlaysFromThere() {
        let r = rig(["1"])
        play(r, from: 0, to: 10)
        r.player.handle(.ended(r.id))
        r.player.seek(42)
        r.player.toggle()
        #expect(r.engine.seeksSinceLastLoad == [42], "\(r.engine.calls)")
        #expect(r.player.position == 42)
    }

    /// D235: Previous past 3 s still starts the song again at 0, even after a seek made while stopped.
    @Test func previousStillRestartsAtZero() {
        let r = rig()
        play(r, from: 0, to: 10)
        r.player.handle(.failed(r.id, "The network connection was lost."))
        r.player.seek(90)
        r.player.previous()
        #expect(r.engine.seeksSinceLastLoad.allSatisfy { $0 == 0 }, "\(r.engine.calls)")
        #expect(r.player.position == 0)
    }

    // MARK: - Contract with B (D404): a stream chosen over a lower cached copy stays

    /// Offline-preference (D349) moves the current song to the phone's file only when the URL provider answers one: a
    /// provider that streams over a lower cached copy (B, D404) keeps the stream.
    @Test func preferPhoneFileKeepsAHigherStream() {
        let r = rig()
        var online = true
        r.player.canReachServer = { online }
        play(r, from: 0, to: 10)
        let loads = r.engine.calls.filter { if case .setItems = $0 { true } else { false } }.count
        online = false
        r.player.stopUnplayableCurrent(message: "You're offline")   // the song is "playable" (cached) but streams
        #expect(r.engine.calls.filter { if case .setItems = $0 { true } else { false } }.count == loads)
        #expect(r.player.currentURL?.isFileURL == false)
    }
}
