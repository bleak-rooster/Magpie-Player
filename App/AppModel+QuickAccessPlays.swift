import Foundation
import MagpieCore
import Playback

/// Round 30 A (owner item 10, 2026-11-30; D401): an album or playlist joins Home's Quick access only once a song its
/// page queued has played long enough to count (the scrobble rule, the same moment a scrobble is sent), not on the tap.
/// A page's Play or Shuffle arms it for the songs it queued; the first counted play of one of them notes it; any other
/// queue disarms it. Count plays off still counts here (Q3 ruled), a find never does (D29: the player never reports one).
struct QuickAccessArm {
    var play: RecentPlay
    /// The songs the page queued.
    var songIds: Set<String>
    /// `Player.queueGeneration` of the queue they were put in.
    var generation: Int
}

extension AppModel {
    /// The page's tap, until the queue it starts is known (`play` consumes it, whatever happens to the songs).
    func takeQuickAccessPlay() -> RecentPlay? {
        defer { pendingQuickAccessPlay = nil }
        return pendingQuickAccessPlay
    }

    /// `songs` were just queued for `play`: the first of them to count puts it at the head of the grid.
    func armQuickAccess(_ play: RecentPlay?, songs: [Song]) {
        guard let play, !songs.isEmpty else { return }
        quickAccessArm = QuickAccessArm(play: play, songIds: Set(songs.map(\.id)), generation: player.queueGeneration)
    }

    /// The player counted a play of `song` (`CountedPlayTap`): the armed album or playlist enters the grid if `song` is one
    /// of its songs in the queue it started. Another queue since then disarms it.
    func noteCountedPlay(_ song: Song) {
        guard let arm = quickAccessArm else { return }
        guard arm.generation == player.queueGeneration else {
            quickAccessArm = nil
            return
        }
        guard arm.songIds.contains(song.id) else { return }
        var play = arm.play
        play.playedAt = nil   // now
        quickAccessArm = nil   // fix round 1 (review M4): noted once, on the first counted play
        homeFeed.notePlayed(play)
    }
}
