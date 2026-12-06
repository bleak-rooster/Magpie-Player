import Foundation
import MagpieCore
import Playback
import TVCore

/// Round 32 T4 (owner, 2026-12-06): the TV player's scrobbler (PD17; D478, D479): the `Scrobbler` the player calls,
/// handing each play to TVCore's `TVPlays`, which sends it through Navidrome's scrobble call on the TV's own server only,
/// never a find, nothing until the Finds library is known when there are several, at most 200 waiting.
///
/// It replaces T1's `TVNoScrobbles` through T3's `scrobbler:` parameter on `TVNowPlayingModel` (the one line in
/// `TVModel` that builds `nowPlaying`).
final class TVScrobbling: Scrobbler {
    let plays: TVPlays

    init(plays: TVPlays) {
        self.plays = plays
    }

    func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {
        await plays.record(song, submission: submission, at: at)
    }
}
