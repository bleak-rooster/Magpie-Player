import Foundation
import Testing
import MagpieCore
@testable import Playback

/// Round 41 A4 (owner, 2026-12-16; D616, D617): what keep playing needs of the queue: its songs behind the user's, out
/// again when repeat comes on, and whether the queue ran out by itself.
@MainActor
@Suite struct QueueKeepLastTests {
    typealias Modes = RememberedModesTests

    func make(_ modes: PlaybackModes = .init()) -> (Player, Modes.CountingEngine, PlaybackModeStore) {
        let store = PlaybackModeStore.memory(modes), engine = Modes.CountingEngine()
        return (Player(engine: engine, scrobbler: Modes.Fuzz.CountingScrobbler(), urls: Modes.Fuzz.ChaosURLs(), modes: store), engine, store)
    }

    func songs(_ ids: String...) -> [Song] { ids.map { Song(id: $0, title: $0, artist: "A", album: "B", duration: 200) } }
    func order(_ p: Player) -> [String] { p.queue.main.map(\.song.id) }
    func ids(_ p: Player, _ songs: String...) -> Set<UUID> {
        Set((p.queue.main + p.queue.upNext).filter { songs.contains($0.song.id) }.map(\.id))
    }

    @Test func userSongsComeFirst() {
        let (p, engine, _) = make()
        p.play(songs("a", "b"), startAt: 0)
        p.addToEnd(songs("k1", "k2"))
        p.addToEnd(songs("mine"))
        let sends = engine.sends.count
        p.keepLast(ids(p, "k1", "k2"))
        #expect(order(p) == ["a", "b", "mine", "k1", "k2"])
        #expect(engine.sends.count == sends + 1, "the engine's list goes out once")
        p.keepLast(ids(p, "k1", "k2"))
        #expect(order(p) == ["a", "b", "mine", "k1", "k2"])
        #expect(engine.sends.count == sends + 1, "nothing moved, nothing sent")
    }

    @Test func currentAndPlayNextStay() {
        let (p, _, _) = make()
        p.play(songs("a", "k0", "k1", "b"), startAt: 1)
        p.playNext(songs("next"))
        p.keepLast(ids(p, "a", "k0", "k1", "next"))
        #expect(order(p) == ["a", "k0", "b", "k1"] && p.queue.current?.song.id == "k0")
        #expect(p.queue.upNext.map(\.song.id) == ["next"])
        p.removeUpcoming(ids(p, "a", "k0", "k1", "next"))
        #expect(order(p) == ["a", "k0", "b"] && p.queue.current?.song.id == "k0", "played, playing and Play next stay")
        #expect(p.queue.upNext.map(\.song.id) == ["next"])
    }

    @Test func removingSendsOnceAndSavesNoMode() {
        let (p, engine, store) = make()
        p.play(songs("a", "b"), startAt: 0)
        p.addToEnd(songs("k1", "k2"))
        p.repeatMode = .all
        let sends = engine.sends.count
        p.removeUpcoming(ids(p, "k1", "k2"))
        #expect(order(p) == ["a", "b"] && engine.sends.count == sends + 1)
        p.removeUpcoming([UUID()])
        #expect(engine.sends.count == sends + 1)
        #expect(store.load() == PlaybackModes(repeatMode: .all))
    }

    /// Lined-up songs join a shuffled queue at its end; a song the user adds goes before them, also once Shuffle is off.
    @Test func shuffleOffKeepsThemLast() {
        let (p, _, store) = make(.init(shuffle: true))
        p.play(songs("a", "b", "c", "d"), startAt: 0, seed: 3)
        p.addToEnd(songs("k1", "k2"))
        #expect(order(p).suffix(2) == ["k1", "k2"])
        p.addToEnd(songs("mine"))
        p.keepLast(ids(p, "k1", "k2"))
        #expect(order(p).suffix(3) == ["mine", "k1", "k2"])
        p.setShuffled(false)
        #expect(order(p) == ["a", "b", "c", "d", "mine", "k1", "k2"])
        // Shuffled again with them in it (they are part of the order now), another of the user's still comes first.
        p.setShuffled(true, seed: 5)
        p.addToEnd(songs("more"))
        p.keepLast(ids(p, "k1", "k2"))
        p.setShuffled(false)
        #expect(order(p) == ["a", "b", "c", "d", "mine", "more", "k1", "k2"])
        #expect(store.load() == PlaybackModes())
    }

    @Test func aMovedSongIsKnown() {
        let (p, _, _) = make()
        p.play(songs("a", "b", "c"), startAt: 0)
        let c = p.queue.main[2].id
        p.move(id: c, to: 0)
        #expect(p.movedByHand == [c])
        p.play(songs("z"), startAt: 0)
        #expect(p.movedByHand.isEmpty)
    }

    /// "End of song" lets the song end: it was heard, not skipped.
    @Test func stopAfterCurrentIsNoSkip() {
        let (p, _, _) = make()
        p.play(songs("a", "b"), startAt: 0)
        let a = p.queue.current!.id
        p.stopsAfterCurrent = true
        p.handle(.ended(a))
        #expect(p.queue.current?.song.id == "b" && !p.isPlaying && p.leftNaturally == [a])
    }

    /// Only a queue that ran out by itself may carry on: not one "end of song" stopped, nor one a call came in on.
    @Test func ranOutOnlyByItself() {
        let (p, _, _) = make()
        p.play(songs("a"), startAt: 0)
        #expect(!p.ranOut)
        p.handle(.ended(p.queue.current!.id))
        #expect(p.ranOut && p.hasEnded)
        p.handle(.playing(false))
        #expect(!p.ranOut && p.hasEnded, "a call, or the headphones gone")
        p.toggle()
        #expect(!p.ranOut && !p.hasEnded)
        p.stopsAfterCurrent = true
        p.handle(.ended(p.queue.current!.id))
        #expect(p.hasEnded && !p.ranOut, "the end of song stopped it")
        p.toggle()
        p.handle(.ended(p.queue.current!.id))
        #expect(p.ranOut)
        p.stayStopped()
        #expect(!p.ranOut && p.hasEnded, "Pause, pressed after the end")
        p.addToEnd(songs("b"))
        p.next()
        #expect(p.isPlaying && p.queue.current?.song.id == "b" && !p.ranOut)
    }
}
