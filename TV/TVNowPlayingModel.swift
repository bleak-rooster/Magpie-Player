import Foundation
import MagpieCore
import NavidromeKit
import Observation
import Playback
import TVCore
#if os(tvOS)
import MediaPlayer
import UIKit
#endif

/// Round 32 T1 (owner, 2026-12-06): the TV's player (D462). Magpie's own `Player` on `AVQueueEngine` (PD15), streaming
/// only (PD12: no download or cache stores, so `NavidromeStreamURLs` never has a local file), at the TV's one
/// "Streaming quality", Original by default (PD13).
/// Round 32 T3 (D472–D476): Now Playing and the remote. The system's surfaces (Control Center's Now Playing, the
/// iPhone's Apple TV Remote) through `NowPlayingBridge`; the remote's Play/Pause taken by the window so it only ever
/// toggles what is playing (`TVPlayPauseRemote`); the scrub (`TVScrub`); Up Next; which songs are finds.
@MainActor @Observable
final class TVNowPlayingModel {
    let player: Player
    /// The session's client, read on every stream URL (replaced on sign-in and sign-out).
    let clients = ClientBox()
    let quality: QualityBox
    /// Round 32 T3 (D473): the remote's scrub on the screen's scrubber.
    let scrub = TVScrub()
    /// Round 32 T3 (D474): the library chosen as Finds (T4 sets it from Settings › Libraries or the iPhone's
    /// settings). Nil: not known, and nothing is marked as a find.
    var findsLibraryId: Int?

    @ObservationIgnored private var bridge: AnyObject?
    @ObservationIgnored private var windowObserver: NSObjectProtocol?

    /// `scrobbler`: T4's counting (PD17) goes in here from `TVModel`; until then nothing is counted. `publishesToSystem`:
    /// false in tests, so no system surface or window is touched.
    init(quality: StreamQuality, engine: (any PlaybackEngine)? = nil, scrobbler: any Scrobbler = TVNoScrobbles(),
         publishesToSystem: Bool = true) {
        let qualityBox = QualityBox(quality)
        self.quality = qualityBox
        player = Player(engine: engine ?? AVQueueEngine(),
                        scrobbler: scrobbler,
                        urls: NavidromeStreamURLs(box: clients, quality: qualityBox))
        if publishesToSystem { publish() }
    }

    /// The Now Playing tab shows only while something is queued (plan §5.2).
    var hasQueue: Bool { player.queue.current != nil || !player.queue.upNext.isEmpty }

    func sessionChanged(client: NavidromeClient?) {
        if client == nil { player.play([], startAt: 0) }   // signing out stops the music
        clients.set(client)
        #if DEBUG
        if client != nil { seedUITestQueue() }   // Round 32 T3 (D476): UI tests only
        #endif
    }

    func qualityChanged(_ quality: StreamQuality) {
        self.quality.set(quality)
    }

    // MARK: - Round 32 T3: the remote and the screen

    /// Plan §5.9: the remote's Play/Pause, from anywhere: toggles what is playing; with nothing queued, nothing. It
    /// never starts the focused item (the window takes the press before any tile or row sees it).
    func playPausePressed() {
        guard player.queue.current != nil else { return }
        player.toggle()
    }

    /// Plan §5.9: the songs to come (Up Next), as many as the list shows.
    static let upNextShown = 100
    var upNext: [QueueEntry] { player.queue.upcoming(limit: Self.upNextShown) }

    /// Plan §5.9: Select on a song in Up Next plays it; the order stays (the songs before it count as played).
    func playFromUpNext(_ id: UUID) {
        scrub.cancel()
        player.jump(to: id)
    }

    /// The scrub's commit (or an edge click): one seek, which the player holds until the song gets there (D396).
    func seek(_ t: TimeInterval) {
        player.seek(t)
    }

    /// D474: whether a song is a find (from the Finds library). T4's counting reads the same rule (`TVFinds`).
    func isFind(_ song: Song) -> Bool { TVFinds.isFind(song, findsLibraryId: findsLibraryId) }

    var currentIsFind: Bool { player.queue.current.map { isFind($0.song) } ?? false }

    /// Plan §5.9: "✦ Find · not counted" under the title, only for a find.
    var findLine: String? { currentIsFind ? TVNowPlayingCopy.findLine : nil }

    /// The current song's cover through the session's client (memory and the purgeable Caches only: PD12).
    func coverURL(for song: Song, size: Int) -> URL? {
        guard let id = song.coverArtId else { return nil }
        return clients.client?.coverArtURL(id: id, size: size)
    }

    private func publish() {
#if os(tvOS)
        // Control Center's Now Playing and the iPhone's Apple TV Remote (plan §5.9 "TV button"). The TV keeps no
        // favourites, so the like command is switched off rather than left doing nothing (no dead buttons).
        bridge = NowPlayingBridge(player: player, artworkURL: { [clients] song in
            song.coverArtId.flatMap { clients.client?.coverArtURL(id: $0, size: 600) }
        }, onLike: { _ in }, isLiked: { _ in false }, artworkImage: { [weak self] song in
            // The cover for Control Center, through the session's client (URLSession's memory and Caches only: PD12).
            guard let url = self?.coverURL(for: song, size: 600),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return UIImage(data: data)
        })
        MPRemoteCommandCenter.shared().likeCommand.isEnabled = false
        // The remote's Play/Pause, taken by each window as it becomes key (the app's, and any it opens later).
        windowObserver = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil,
                                                                queue: .main) { [weak self] note in
            let window = note.object as? UIWindow
            MainActor.assumeIsolated {
                guard let window else { return }
                TVPlayPauseRemote.install(on: window) { self?.playPausePressed() }
            }
        }
#endif
    }
}

/// Round 32 T1 (D462): nothing is counted until T4 brings Count plays (PD17: Navidrome only, finds never); when in
/// doubt, don't count. Round 32 T3: still the default of `TVNowPlayingModel.init(scrobbler:)`.
struct TVNoScrobbles: Scrobbler {
    func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {}
}
