import Foundation
import Testing
import MagpieCore
@testable import Playback

/// Round 42 (owner, 2026-12-17; D630-D634): Shuffle and Repeat are remembered; a Shuffle button shuffles one play only.
@MainActor
@Suite struct RememberedModesTests {
    typealias Fuzz = PlayerChaosFuzzTests

    /// Counts the lists the player hands the engine, so "one load per start" can be asserted.
    @MainActor final class CountingEngine: PlaybackEngine {
        let events = AsyncStream<EngineEvent> { $0.finish() }
        private(set) var sends: [[UUID]] = []
        func setItems(_ urls: [(UUID, URL)], startAt: Int) { sends.append(urls.map(\.0)) }
        func play() {}
        func pause() {}
        func seek(to t: TimeInterval) {}
        func next() {}
        func setVolumes(_ volumes: [UUID: Float]) {}
        func setVolume(_ volume: Float) {}
        func enqueuedURL(for id: UUID) -> URL? { nil }
    }

    static func songs(_ n: Int) -> [Song] {
        (0..<n).map { Song(id: "s\($0)", title: "s\($0)", artist: "A", album: "B", duration: 200) }
    }
    static let ids = (0..<12).map { "s\($0)" }

    func make(_ initial: PlaybackModes = .init(), store: PlaybackModeStore? = nil) -> (Player, CountingEngine, PlaybackModeStore) {
        let store = store ?? .memory(initial)
        let engine = CountingEngine()
        return (Player(engine: engine, scrobbler: Fuzz.CountingScrobbler(), urls: Fuzz.ChaosURLs(), modes: store), engine, store)
    }

    func order(_ p: Player) -> [String] { p.queue.main.map(\.song.id) }

    @Test func rememberedShuffleKeepsTheTappedSongFirst() {
        let (p, engine, _) = make(.init(shuffle: true))
        #expect(p.isShuffled)
        p.play(Self.songs(12), startAt: 5)
        #expect(p.queue.current?.song.id == "s5")
        #expect(order(p).first == "s5")
        #expect(order(p) != Self.ids && Set(order(p)) == Set(Self.ids))
        #expect(p.isShuffled)
        #expect(engine.sends.count == 1, "one load per start")
    }

    @Test func rememberedShuffleOnAPlayButtonStartsAtARandomSong() {
        let (p, _, _) = make(.init(shuffle: true))
        var firsts = Set<String>()
        for _ in 0..<40 { p.play(Self.songs(12), startAt: nil); firsts.insert(p.queue.current?.song.id ?? "") }
        #expect(firsts.count > 1)
        #expect(p.isShuffled)
    }

    @Test func playWithShuffleOffStartsInOrder() {
        let (p, _, _) = make()
        p.play(Self.songs(12), startAt: nil)
        #expect(order(p) == Self.ids && p.queue.current?.song.id == "s0" && !p.isShuffled)
        p.play(Self.songs(12), startAt: 4)
        #expect(order(p) == Self.ids && p.queue.current?.song.id == "s4")
    }

    @Test func aOneOffShuffleIsNotRememberedAndTheNextPlayReturnsToOff() {
        let (p, engine, store) = make()
        p.play(Self.songs(12), startAt: nil, shuffle: .once)
        #expect(p.isShuffled && order(p) != Self.ids)
        #expect(store.load() == PlaybackModes())
        #expect(engine.sends.count == 1)
        p.play(Self.songs(12), startAt: 2)
        #expect(!p.isShuffled && order(p) == Self.ids)
    }

    @Test func aOneOffShuffleIsNotRememberedAndTheNextPlayReturnsToOn() {
        let (p, _, store) = make(.init(shuffle: true))
        p.play(Self.songs(12), startAt: 3, shuffle: .once)
        #expect(p.isShuffled && store.load().shuffle)
        p.play(Self.songs(12), startAt: 7)
        #expect(p.isShuffled && p.queue.current?.song.id == "s7" && order(p) != Self.ids)
    }

    @Test func turningShuffleOffDuringAOneOffRestoresTheOrderAndIsRemembered() {
        let (p, _, store) = make(.init(shuffle: true))
        p.play(Self.songs(12), startAt: 3, shuffle: .once)
        p.setShuffled(false)
        #expect(!p.isShuffled && order(p) == Self.ids)
        #expect(!store.load().shuffle)
        p.play(Self.songs(12), startAt: 1)
        #expect(!p.isShuffled && order(p) == Self.ids)
    }

    @Test func turningShuffleOnIsRemembered() {
        let (p, _, store) = make()
        p.setShuffled(true)
        #expect(store.load().shuffle)
        p.play(Self.songs(12), startAt: 2)
        #expect(p.isShuffled)
    }

    @Test func repeatSurvivesANewPlayAndARelaunch() {
        let (p, _, store) = make()
        p.repeatMode = .all
        p.play(Self.songs(3), startAt: 0, shuffle: .once)
        #expect(p.repeatMode == .all, "a Shuffle button leaves Repeat alone")
        p.play(Self.songs(3), startAt: 1)
        #expect(p.repeatMode == .all)
        p.repeatMode = .one
        let (relaunched, _, _) = make(store: store)
        #expect(relaunched.repeatMode == .one)
    }

    @Test func shuffleSurvivesARelaunch() {
        let (p, _, store) = make()
        p.setShuffled(true)
        let (relaunched, _, _) = make(store: store)
        #expect(relaunched.isShuffled)
    }

    @Test func aDamagedValueReadsAsOff() throws {
        let defaults = try #require(UserDefaults(suiteName: "r42-damaged-\(UUID())"))
        defaults.set("sideways", forKey: PlaybackModeStore.repeatKey)
        defaults.set("yes please", forKey: PlaybackModeStore.shuffleKey)
        #expect(PlaybackModeStore.defaults(defaults).load() == PlaybackModes())
        let (p, _, _) = make(store: .defaults(defaults))
        #expect(p.repeatMode == .off && !p.isShuffled)
        p.repeatMode = .all
        #expect(PlaybackModeStore.defaults(defaults).load().repeatMode == .all)
    }

    @Test func clearingAndSigningOutChangeNothingRemembered() {
        let (p, _, store) = make(.init(shuffle: true, repeatMode: .all))
        p.play(Self.songs(5), startAt: 0)
        p.play([], startAt: 0)
        #expect(store.load() == PlaybackModes(shuffle: true, repeatMode: .all))
        #expect(p.repeatMode == .all && p.isShuffled)
        let (q, _, store2) = make()
        q.play(Self.songs(5), startAt: 0, shuffle: .once)
        q.play([], startAt: 0)
        #expect(store2.load() == PlaybackModes() && !q.isShuffled)
    }

    @Test func systemCommandsObeyAndSave() {
        let (p, _, store) = make()
        p.setShuffled(true)          // what applyShuffle(.items) calls
        p.repeatMode = .one          // what applyRepeat(.one) sets
        #expect(store.load() == PlaybackModes(shuffle: true, repeatMode: .one))
    }

    @Test func addingToTheQueueNeverTouchesTheModes() {
        let (p, _, store) = make()
        p.play(Self.songs(3), startAt: 0)
        p.playNext(Self.songs(2))
        p.addToEnd(Self.songs(2))
        #expect(store.load() == PlaybackModes() && !p.isShuffled)
    }
}
