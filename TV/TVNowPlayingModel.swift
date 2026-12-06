import Foundation
import MagpieCore
import NavidromeKit
import Observation
import Playback

/// Round 32 T1 (owner, 2026-12-06): the TV's player (D462). Magpie's own `Player` on `AVQueueEngine` (PD15), streaming
/// only (PD12: no download or cache stores, so `NavidromeStreamURLs` never has a local file), at the TV's one
/// "Streaming quality", Original by default (PD13). A stub beyond that; Round 32 T3 owns this file (Now Playing, the
/// remote, `NowPlayingBridge`; D472–D477).
@MainActor @Observable
final class TVNowPlayingModel {
    let player: Player
    /// The session's client, read on every stream URL (replaced on sign-in and sign-out).
    let clients = ClientBox()
    let quality: QualityBox

    init(quality: StreamQuality, engine: (any PlaybackEngine)? = nil) {
        let qualityBox = QualityBox(quality)
        self.quality = qualityBox
        player = Player(engine: engine ?? AVQueueEngine(),
                        // Round 32 T4 hook: counting plays through Navidrome (PD17). Until then nothing is counted.
                        scrobbler: TVNoScrobbles(),
                        urls: NavidromeStreamURLs(box: clients, quality: qualityBox))
        // Round 32 T3 hook: NowPlayingBridge (Control Center, the Apple TV Remote app), the remote's commands.
    }

    /// The Now Playing tab shows only while something is queued (plan §5.2).
    var hasQueue: Bool { player.queue.current != nil || !player.queue.upNext.isEmpty }

    func sessionChanged(client: NavidromeClient?) {
        if client == nil { player.play([], startAt: 0) }   // signing out stops the music
        clients.set(client)
    }

    func qualityChanged(_ quality: StreamQuality) {
        self.quality.set(quality)
    }
}

/// Round 32 T1 (D462): nothing is counted until T4 brings Count plays (PD17: Navidrome only, finds never); when in
/// doubt, don't count.
struct TVNoScrobbles: Scrobbler {
    func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {}
}
