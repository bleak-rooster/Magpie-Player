import Foundation
import MagpieCore
import Playback

/// Round 30 A (owner item 10, 2026-11-30; D401): an album or playlist joins Home's Quick access only once a song its
/// page queued has played long enough to count (the scrobble rule, the same moment a scrobble is sent), not on the tap.
/// A page's Play or Shuffle arms it for the songs it queued; the first counted play of one of them notes it; any other
/// queue disarms it. Count plays off still counts here (Q3 ruled), a find never does (D29: the player never reports one).
/// Round 47 C2 (owner item 4, 2026-12-29; D737, D738): the car's plays are armed the same way (`noteCarPlayContext`),
/// and every counted song of the queue a noted play started adds its album to the entry (`PlayedLatelyQueue`).
struct QuickAccessArm {
    var play: RecentPlay
    /// The songs the page queued; nil for a car play (its songs aren't known when the car tells it): any song of the
    /// queue it starts.
    var songIds: Set<String>?
    /// `Player.queueGeneration` of the queue they were put in (a car play: the next one, its play not started yet).
    var generation: Int
    /// Round 47 C2: armed by the car (a phone page's play replaces it).
    var fromCar = false
}

/// Round 47 C2 (D738): the played lately entry whose queue is playing: each counted song of it adds its album and moves
/// its last heard. Any other queue ends it.
struct PlayedLatelyQueue {
    var entryId: String
    var songIds: Set<String>?
    var generation: Int
}

extension AppModel {
    /// The page's tap, until the queue it starts is known (`play` consumes it, whatever happens to the songs).
    /// Round 47 C2: a phone play also calls off a car play still waiting to start.
    func takeQuickAccessPlay() -> RecentPlay? {
        defer { pendingQuickAccessPlay = nil }
        if quickAccessArm?.fromCar == true { quickAccessArm = nil }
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
        hearPlayedLately(song)   // Round 47 C2 (D738): the entry already noted for this queue
        guard let arm = quickAccessArm else { return }
        // Round 47 C2: a car play told before its queue starts (its album may still be reading) waits for it.
        if arm.fromCar, player.queueGeneration < arm.generation { return }
        guard arm.generation == player.queueGeneration else {
            quickAccessArm = nil
            return
        }
        if let ids = arm.songIds, !ids.contains(song.id) { return }
        var play = Self.filled(arm.play, from: song, playlist: playlistInHand(id: arm.play.itemId))
        play.playedAt = nil   // now
        play.lastHeardAt = Date()
        // What an earlier play of it heard stays heard (its albums stay left out after it); this song's album joins.
        let earlier = homeFeed.recentPlays.first { $0.id == play.id }?.heardAlbumIds ?? []
        play.heardAlbumIds = song.albumId.map { PlayedLately.hearing($0, in: earlier) } ?? earlier
        quickAccessArm = nil   // fix round 1 (review M4): noted once, on the first counted play
        homeFeed.notePlayed(play)
        playedLatelyQueue = PlayedLatelyQueue(entryId: play.id, songIds: arm.songIds, generation: arm.generation)
        homeFeedSlot?.readAgainWhenShown(.jumpBackIn)   // Round 47 C2: Jump back in reads with it next time Home shows
    }

    /// Round 47 C2 (D738): a later counted song of the queue a noted play started: its album joins the entry's heard
    /// albums and the entry's last heard moves to now. The entry keeps its place (D401: noted once).
    private func hearPlayedLately(_ song: Song) {
        guard let queue = playedLatelyQueue else { return }
        guard queue.generation == player.queueGeneration,
              let entry = homeFeed.recentPlays.first(where: { $0.id == queue.entryId }) else {
            playedLatelyQueue = nil
            return
        }
        if let ids = queue.songIds, !ids.contains(song.id) { return }
        var heard = entry
        heard.lastHeardAt = Date()
        if let albumId = song.albumId { heard.heardAlbumIds = PlayedLately.hearing(albumId, in: entry.heardAlbumIds ?? []) }
        homeFeed.notePlayed(heard)
    }
}
