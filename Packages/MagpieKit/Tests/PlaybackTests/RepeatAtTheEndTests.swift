import Foundation
import Testing
import MagpieCore
@testable import Playback

/// Round 38 (owner, 2026-12-13; D581): repeat one and repeat all carry on past the end of a song, and Play after the
/// queue ended plays from 0. Driven with the events the real engine sends at the end of its list: `.ended(last)` (the
/// engine stops wanting to play), then ticks of the reloaded item from 0. The player's part is to send the engine the
/// entry again from 0 and play; the engine's part (let the finished item go, so it loads afresh) is pinned by
/// `AVQueueEngineTests.sameEntryAfterTheEndLoadsAfresh` and `RepeatRealEngineTests` on the simulator.
@MainActor
@Suite struct RepeatAtTheEndTests {
    typealias Fuzz = PlayerChaosFuzzTests

    static func song(_ id: String) -> Song { Song(id: id, title: id, artist: "A", album: "B", duration: 200) }

    func player(_ ids: [String], startAt: Int = 0, mode: RepeatMode) -> (Player, Fuzz.ChaosEngine, Fuzz.ChaosURLs) {
        let engine = Fuzz.ChaosEngine(), urls = Fuzz.ChaosURLs()
        let player = Player(engine: engine, scrobbler: Fuzz.CountingScrobbler(), urls: urls)
        player.repeatMode = mode
        player.play(ids.map(Self.song), startAt: startAt)
        return (player, engine, urls)
    }

    /// The song plays to its end: ticks to 199.5, then the engine's `.ended` for the last item it was sent.
    func playToTheEnd(_ player: Player, _ engine: Fuzz.ChaosEngine) throws {
        let id = try #require(player.queue.current?.id)
        for t in stride(from: 0.0, through: 199.5, by: 0.5) { player.handle(.time(id, t, duration: 200)) }
        #expect(player.position == 199.5)
        let end = EngineEvent.ended(try #require(engine.items.last?.0))
        engine.willReport(end)
        player.handle(end)
    }

    /// After the restart: the engine holds `id` first, plays, and its ticks from 0 move the position.
    func expectPlaysFromTheTop(_ player: Player, _ engine: Fuzz.ChaosEngine, songId: String) throws {
        let id = try #require(player.queue.current?.id)
        #expect(player.queue.current?.song.id == songId)
        #expect(engine.items.first?.0 == id)
        #expect(engine.wantsToPlay && player.isPlaying && !player.hasEnded)
        #expect(player.position == 0)
        for t in [0.0, 0.5, 1.0, 1.5] { player.handle(.time(id, t, duration: 200)) }
        #expect(player.position == 1.5, "ticks from the top move the position")
    }

    @Test func repeatOneRestartsAtTheEnd() throws {
        let (player, engine, _) = player(["a", "b", "c"], mode: .one)
        #expect(engine.items.count == 1, "no window under repeat one")
        let first = player.queue.current?.id
        try playToTheEnd(player, engine)
        #expect(player.queue.current?.id == first)
        try expectPlaysFromTheTop(player, engine, songId: "a")
        // And again at the next end.
        try playToTheEnd(player, engine)
        try expectPlaysFromTheTop(player, engine, songId: "a")
    }

    @Test func repeatAllWrapsFromTheLastSong() throws {
        let (player, engine, _) = player(["a", "b", "c"], startAt: 2, mode: .all)
        try playToTheEnd(player, engine)
        try expectPlaysFromTheTop(player, engine, songId: "a")
    }

    @Test func repeatAllOnOneSongPlaysItAgain() throws {
        let (player, engine, _) = player(["a"], mode: .all)
        try playToTheEnd(player, engine)
        try expectPlaysFromTheTop(player, engine, songId: "a")
        try playToTheEnd(player, engine)
        try expectPlaysFromTheTop(player, engine, songId: "a")
    }

    /// A converted stream that was started part-way (`timeOffset`) by a seek: the wrap loads it from 0, so the
    /// engine's ticks from 0 are the song's time (no offset left over from the old URL).
    @Test func repeatAllOnAConvertedStreamStartedPartWay() throws {
        let (player, engine, _) = player(["a"], mode: .all)
        player.startsConversionsPartWay = { true }
        player.seek(120)
        let offsetURL = try #require(engine.items.first?.1)
        #expect(StreamOffset.seconds(in: offsetURL) == 120)
        let id = try #require(player.queue.current?.id)
        for t in stride(from: 0.0, through: 79.5, by: 0.5) { player.handle(.time(id, t, duration: 80)) }
        #expect(player.position == 199.5)
        engine.willReport(.ended(id))
        player.handle(.ended(id))
        #expect(StreamOffset.seconds(in: engine.items.first?.1) == 0)
        try expectPlaysFromTheTop(player, engine, songId: "a")
    }

    @Test func playAfterTheQueueEndedPlaysFromTheTop() throws {
        let (player, engine, _) = player(["a"], mode: .off)
        try playToTheEnd(player, engine)
        #expect(player.hasEnded && !player.isPlaying)
        player.toggle()
        try expectPlaysFromTheTop(player, engine, songId: "a")
    }

    /// Repeat one switched on while the next song was already enqueued: the engine moves on by itself; the same song
    /// goes back on from the top.
    @Test func repeatOneAfterTheEngineMovedOn() throws {
        let (player, engine, _) = player(["a", "b"], mode: .off)
        let b = try #require(engine.items.dropFirst().first?.0)
        player.repeatMode = .one
        player.handle(.itemChanged(b))   // a late advance from before the list was cut to [a]
        #expect(player.queue.current?.song.id == "a")
        #expect(engine.wantsToPlay && player.isPlaying)
    }
}
