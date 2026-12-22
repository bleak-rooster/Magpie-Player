import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import Playback

/// R45 RP (D716): found by the Android port's chaos fuzz (seed 943). Repeat one, offline, the song not on the phone:
/// a late `.itemChanged` re-loads the current song, which is held (nothing loaded). The player must not then claim to
/// be playing, nor ask the engine to play.
@MainActor
@Suite struct RepeatOneOfflineTests {
    typealias Skip = RemoteSkipTests

    @Test func lateItemChangedUnderRepeatOneOffline_holdsInsteadOfClaimingToPlay() {
        let (player, engine) = Skip().player(["a", "b", "c"])
        player.repeatMode = .one
        let laterId = player.queue.upcoming[0].id
        // Offline: nothing is on the phone.
        player.isPlayable = { _ in false }
        engine.stopWanting()
        player.handle(.itemChanged(laterId))
        #expect(player.isPlaying == false)
        #expect(engine.wantsToPlay == false)
        #expect(player.isHeldUnplayable)
        #expect(engine.items.isEmpty)
        #expect(player.queue.current?.song.id == "a")
    }
}
