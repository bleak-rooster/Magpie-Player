import Foundation
import MagpieCore
import NavidromeKit
import Observation
import Playback
import TVCore
#if os(tvOS)
import MediaPlayer
import os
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
    /// Round 33 N1 (D510): the Lyrics view's words, read from the session's client and kept in memory only.
    let lyrics = TVLyricsLoader()

    /// Fix round 1 (M5): one cover size for the screen, its background and Control Center (one cached image).
    static let coverSize = 640

    /// Fix round 1 (I1): a system Play/Pause command this soon after the remote's press is the same press arriving a
    /// second way, and is ignored (so a device that sends both never toggles twice).
    static let doublePressWindow: Duration = .milliseconds(300)
    /// When the remote's Play/Pause last toggled; nil: never.
    @ObservationIgnored private(set) var lastRemoteToggle: ContinuousClock.Instant?
    /// Round 32 TV security fix round (L2): when a system play or pause command last acted; nil: never.
    @ObservationIgnored private(set) var lastSystemToggle: ContinuousClock.Instant?
    /// Round 32 TV security fix round (H1): where every cover the TV shows or publishes comes from. The session goes to
    /// it with every sign-in, restore and sign-out (`sessionChanged`).
    @ObservationIgnored let artwork = TVArtworkLoader.shared
    /// The clock the window is measured on (tests move it by hand).
    @ObservationIgnored var now: @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }

#if os(tvOS)
    @ObservationIgnored private var bridge: NowPlayingBridge?
    @ObservationIgnored private var windowObserver: NSObjectProtocol?
    @ObservationIgnored private var commandTargets: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var heldWatch: Task<Void, Never>?
    @ObservationIgnored private var recognisers: [WeakRecogniser] = []
#endif

    /// `scrobbler`: T4's counting (PD17) goes in here from `TVModel`; until then nothing is counted.
    /// `publishesToSystem`: the app's model (`TVModel` builds it with the default, true) publishes to Control Center,
    /// takes the system's play and pause commands and puts the Play/Pause recogniser on each window; all of it goes
    /// when the model is released. Hosted tests that build this model alone pass false, so nothing system-wide is
    /// touched.
    /// `scrobbleRule`: Round 32 T4 fix round 1 (I2): when a play counts, the rule copied from the iPhone (D478).
    init(quality: StreamQuality, engine: (any PlaybackEngine)? = nil, scrobbler: any Scrobbler = TVNoScrobbles(),
         scrobbleRule: @escaping () -> ScrobbleRule = { .standard }, modes: PlaybackModeStore = .memory(),
         publishesToSystem: Bool = true) {
        let qualityBox = QualityBox(quality)
        self.quality = qualityBox
        player = Player(engine: engine ?? AVQueueEngine(),
                        scrobbler: scrobbler,
                        urls: NavidromeStreamURLs(box: clients, quality: qualityBox),
                        scrobbleRule: scrobbleRule, modes: modes)
        // Fix round 1 (M1): a scrub marker seeks only the song it was placed on.
        scrub.currentEntry = { [weak player] in player?.queue.current?.id }
        // Round 33 N1 (D510): a read on the session's current client (nil signed out: no lyrics).
        lyrics.fetch = { [clients] id in try await clients.client?.lyrics(songId: id) }
        if publishesToSystem { publish() }
    }

    /// Fix round 1 (M3): the system's surfaces, the command handlers, the window observer and the recognisers go with
    /// the model.
    isolated deinit {
#if os(tvOS)
        bridge?.invalidate()
        for (command, target) in commandTargets { command.removeTarget(target) }
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
        heldWatch?.cancel()
        for weak in recognisers { if let r = weak.recogniser { r.view?.removeGestureRecognizer(r) } }
#endif
    }

    /// The Now Playing tab shows only while something is queued (plan §5.2).
    var hasQueue: Bool { player.queue.current != nil || !player.queue.upNext.isEmpty }

    func sessionChanged(client: NavidromeClient?) {
        if client == nil { player.play([], startAt: 0) }   // signing out stops the music
        clients.set(client)
        artwork.sessionChanged(client: client)   // H1: the old account's covers leave memory
        lyrics.clear()   // Round 33 N1 (D510): and its lyrics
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
    /// Fix round 1 (M2): while the player waits on a song it can't play, the press does nothing (as the bridge's
    /// Play answers that there is nothing to play).
    /// Round 32 TV security fix round (L2): a press within `doublePressWindow` of a system command is the same press
    /// arriving the other way round, and is ignored too.
    func playPausePressed() {
        guard player.queue.current != nil, !player.isHeldUnplayable else { return }
        if let last = lastSystemToggle, now() - last < Self.doublePressWindow { return }
        lastRemoteToggle = now()
        player.toggle()
    }

    /// The system's play and pause commands (Control Center, the iPhone's Apple TV Remote, and the Siri Remote should a
    /// device send its press this way too).
    enum RemoteCommand: Sendable { case toggle, play, pause }
    enum RemoteCommandResult: Sendable, Equatable { case done, ignored, nothingToPlay }

    /// Fix round 1 (I1): a command within `doublePressWindow` of the remote's press is ignored; while the player waits
    /// on a song it can't play (or nothing is queued), Play and Play/Pause answer that there is nothing to play.
    func remoteCommand(_ command: RemoteCommand) -> RemoteCommandResult {
        if let last = lastRemoteToggle, now() - last < Self.doublePressWindow { return .ignored }
        if command != .pause, player.queue.current == nil || player.isHeldUnplayable { return .nothingToPlay }
        lastSystemToggle = now()   // L2
        switch command {
        case .toggle: player.toggle()
        case .play: if !player.isPlaying { player.toggle() }
        case .pause: if player.isPlaying { player.toggle() }
        }
        return .done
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

    private func publish() {
#if os(tvOS)
        // Control Center's Now Playing and the iPhone's Apple TV Remote (plan §5.9 "TV button"). The TV keeps no
        // favourites, so the like command is switched off rather than left doing nothing (no dead buttons).
        // Round 32 TV security fix round (H1): no cover URL is handed over (the bridge doesn't fetch it, and it carries
        // the sign-in); the cover comes from `TVArtworkLoader` (memory only, no URL cache or cookies).
        bridge = NowPlayingBridge(player: player, artworkURL: { _ in nil },
                                  onLike: { _ in }, isLiked: { _ in false }, artworkImage: { [artwork] song in
            guard let id = song.coverArtId else { return nil }
            return await artwork.image(id, pixelSize: TVNowPlayingModel.coverSize)
        })
        MPRemoteCommandCenter.shared().likeCommand.isEnabled = false
        takePlayPauseCommands()
        // The remote's Play/Pause, taken by each window as it becomes key (the app's, and any it opens later).
        windowObserver = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil,
                                                                queue: .main) { [weak self] note in
            let window = note.object as? UIWindow
            MainActor.assumeIsolated {
                guard let window else { return }
                guard let self, let installed = TVPlayPauseRemote.install(on: window, owner: ObjectIdentifier(self), onPress: { [weak self] in
                    self?.playPausePressed()
                }) else { return }
                self.recognisers.append(WeakRecogniser(recogniser: installed))
            }
        }
#endif
    }

#if os(tvOS)
    /// Fix round 1 (I1): the bridge's play, pause and Play/Pause handlers are replaced by the TV's own
    /// (`remoteCommand`), so a press that arrives both through the window and as a system command toggles once. The
    /// app has one such model; its handlers are the only ones on these three commands.
    private func takePlayPauseCommands() {
        let center = MPRemoteCommandCenter.shared()
        let ref = TVNowPlayingRef(self)
        let held = OSAllocatedUnfairLock(initialState: player.isHeldUnplayable)
        let commands: [(MPRemoteCommand, RemoteCommand)] = [(center.togglePlayPauseCommand, .toggle),
                                                            (center.playCommand, .play), (center.pauseCommand, .pause)]
        for (command, kind) in commands {
            command.removeTarget(nil)
            command.isEnabled = true
            commandTargets.append((command, command.addTarget(handler: Self.commandHandler(kind, ref: ref, held: held))))
        }
        // Off the main thread the handler answers from what was last seen of the player (as the bridge does).
        heldWatch = Task { [player] in
            for await isHeld in Observations({ @MainActor in player.isHeldUnplayable }) {
                held.withLock { $0 = isHeld }
            }
        }
    }

    /// Built outside the main actor: MediaPlayer may call a handler from any thread. On the main thread it answers
    /// from the model itself; otherwise it hops.
    private nonisolated static func commandHandler(
        _ kind: RemoteCommand, ref: TVNowPlayingRef, held: OSAllocatedUnfairLock<Bool>
    ) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    switch ref.model?.remoteCommand(kind) {
                    case .done?, .ignored?: .success
                    case .nothingToPlay?: .noActionableNowPlayingItem
                    case nil: .commandFailed
                    }
                }
            }
            if kind != .pause, held.withLock({ $0 }) { return .noActionableNowPlayingItem }
            Task { @MainActor in _ = ref.model?.remoteCommand(kind) }
            return .success
        }
    }
#endif
}

#if os(tvOS)
/// The model as a command handler holds it: weakly, read only on the main actor.
private final class TVNowPlayingRef: @unchecked Sendable {
    weak var model: TVNowPlayingModel?
    @MainActor init(_ model: TVNowPlayingModel) { self.model = model }
}

/// A recogniser this model installed (removed with it).
private struct WeakRecogniser {
    weak var recogniser: TVPlayPauseRemote?
}
#endif

/// Round 32 T1 (D462): nothing is counted until T4 brings Count plays (PD17: Navidrome only, finds never); when in
/// doubt, don't count. Round 32 T3: still the default of `TVNowPlayingModel.init(scrobbler:)`.
struct TVNoScrobbles: Scrobbler {
    func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {}
}
