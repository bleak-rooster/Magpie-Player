import Foundation
import MagpieCore
import MediaPlayer
@testable import Playback
import Testing
@testable import Magpie

/// Round 30 A (owner item 1, 2026-11-30): the car's and the lock screen's scrubber move the song, and what they show
/// stays at the target while the engine gets there (D396).
@MainActor @Suite(.serialized) struct SeekAppTests {
    static func song(_ id: String) -> Song { Song(id: id, title: "T\(id)", artist: "A", album: "B", duration: 300) }

    func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    @Test func carSeekCommandMovesTheSong() {
        let engine = FakeEngine()
        let player = Player(engine: engine, scrobbler: FakeScrobbler(), urls: FakeURLs())
        player.play([Self.song("1")], startAt: 0)
        let id = player.queue.current!.id
        player.listen(id, from: 0, to: 10)
        let status = NowPlayingBridge.dispatch(.position(120), player: player,
                                               action: NowPlayingBridge.positionCommandAction(preview: nil))
        #expect(status == .success)
        #expect(player.position == 120)
        #expect(engine.seeks.last == 120)
        player.handle(.time(id, 10.5, duration: nil))   // the engine's tick from before the seek
        #expect(player.position == 120, "the car's scrubber doesn't jump back")
    }

    @Test func lockScreenElapsedFollowsTheTarget() async {
        let engine = FakeEngine()
        let player = Player(engine: engine, scrobbler: FakeScrobbler(), urls: FakeURLs())
        let bridge = NowPlayingBridge(player: player, artworkURL: { _ in nil }, onLike: { _ in })
        defer { bridge.invalidate() }
        func elapsed() -> Double? {
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double
        }
        player.play([Self.song("1")], startAt: 0)
        let id = player.queue.current!.id
        player.listen(id, from: 0, to: 10)
        #expect(await eventually { (elapsed() ?? 0) >= 9.9 })
        player.seek(150)
        #expect(await eventually { elapsed() == 150 })
        player.handle(.time(id, 10.5, duration: nil))   // ticks from before the seek
        player.handle(.time(id, 11.5, duration: nil))
        #expect(player.position == 150)
        player.handle(.time(id, 150.5, duration: nil))   // landed
        player.handle(.time(id, 151.5, duration: nil))
        #expect(await eventually { elapsed() == 151.5 })
        #expect(player.position == 151.5)
    }
}
