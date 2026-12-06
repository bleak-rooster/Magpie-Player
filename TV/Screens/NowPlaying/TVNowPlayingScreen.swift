import MagpieCore
import Playback
import SwiftUI
import TVCore

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, PD15, D472): Magpie's own Now Playing in the standard tvOS music layout:
/// the cover's colours blurred behind everything, the cover on the left, title, "Artist — Album" and (only for a find)
/// "Find · not counted" beside it, then the transport row and the scrubber with the time gone and the time left.
/// Focus starts on Play/Pause. Up Next lists the coming songs; Select on one plays it (no reordering).
struct TVNowPlayingScreen: View {
    @Environment(TVModel.self) private var model
    @FocusState private var focus: Control?
    @State private var showsUpNext = false
    @State private var scrubFocused = false

    enum Control: Hashable { case shuffle, previous, playPause, next, repeatMode, upNext, scrubber }

    var body: some View {
        let np = model.nowPlaying
        let player = np.player
        ZStack {
            background(np, player.queue.current?.song)
            VStack(alignment: .leading, spacing: 48) {
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 64) {
                    cover(np, player.queue.current?.song)
                    details(np, player)
                }
                transport(np, player)
                scrubber(np, player)
            }
            .padding(.horizontal, 96)
            .padding(.bottom, 60)
        }
        .defaultFocus($focus, .playPause)
        .onChange(of: player.queue.current?.id) { _, _ in np.scrub.cancel() }
        .sheet(isPresented: $showsUpNext) { TVUpNextList(isPresented: $showsUpNext) }
    }

    // MARK: - Parts

    private func background(_ np: TVNowPlayingModel, _ song: Song?) -> some View {
        // Round 32 TV security fix round (H1): covers through `TVArtworkLoader` only (memory, no URL cache or cookies).
        TVCover(coverId: song?.coverArtId, pixelSize: TVNowPlayingModel.coverSize) { image in
            if let image {
                Image(uiImage: image).resizable().scaledToFill().blur(radius: 80).opacity(0.55)
            } else {
                Color.clear
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func cover(_ np: TVNowPlayingModel, _ song: Song?) -> some View {
        TVCover(coverId: song?.coverArtId, pixelSize: TVNowPlayingModel.coverSize) { image in
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                    Image(systemName: "music.note").font(.system(size: 120)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 640, height: 640)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }

    private func details(_ np: TVNowPlayingModel, _ player: Player) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let song = player.queue.current?.song {
                Text(song.title).font(.title2.weight(.semibold)).lineLimit(2)
                Text(TVNowPlayingCopy.subtitle(artist: song.artist, album: song.album))
                    .font(.headline).foregroundStyle(.secondary).lineLimit(2)
            }
            if let line = np.findLine {
                Label(line, systemImage: TVNowPlayingCopy.findSymbol)
                    .font(.callout).foregroundStyle(.secondary)
            }
            if player.lastError != nil {
                Label(TVNowPlayingCopy.didntPlay, systemImage: TVNowPlayingCopy.didntPlaySymbol)
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tv-now-playing")
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func transport(_ np: TVNowPlayingModel, _ player: Player) -> some View {
        HStack(spacing: 40) {
            control(.shuffle, symbol: "shuffle", label: "Shuffle", state: player.isShuffled ? "On" : "Off") {
                player.setShuffled(!player.isShuffled)
            }
            control(.previous, symbol: "backward.fill", label: "Previous") { player.previous() }
            control(.playPause, symbol: player.isPlaying ? "pause.fill" : "play.fill",
                    label: player.isPlaying ? "Pause" : "Play") { np.playPausePressed() }
                .accessibilityIdentifier("tv-now-playing-play-pause")
            control(.next, symbol: "forward.fill", label: "Next") { player.next() }
            control(.repeatMode, symbol: player.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat",
                    state: Self.repeatState(player.repeatMode)) {
                player.repeatMode = player.repeatMode.next
            }
            // Fix round 1 (M4): hidden when nothing is coming (no dead buttons).
            if player.queue.upcomingCount > 0 {
                Button { showsUpNext = true } label: {
                    Label(TVNowPlayingCopy.upNext, systemImage: "list.bullet")
                }
                .focused($focus, equals: .upNext)
                .accessibilityIdentifier("tv-now-playing-up-next")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private static func repeatState(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }

    /// A transport button: its symbol, and (for shuffle and repeat) its state as words under it, never shape alone.
    private func control(_ which: Control, symbol: String, label: String, state: String? = nil,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3)
                if let state { Text(state).font(.caption2) }
            }
            .frame(minWidth: 72, minHeight: 72)
        }
        .focused($focus, equals: which)
        .accessibilityLabel(label)
        .accessibilityValue(state ?? "")
    }

    private func scrubber(_ np: TVNowPlayingModel, _ player: Player) -> some View {
        let duration = player.duration ?? (player.queue.current.map { $0.song.duration > 0 ? $0.song.duration : nil } ?? nil)
        let shown = np.scrub.marker ?? player.position
        let entry = player.queue.current?.id   // fix round 1 (M1): a marker seeks only this song
        let fraction = duration.map { $0 > 0 && shown.isFinite ? min(max(shown / $0, 0), 1) : 0 } ?? 0
        return VStack(spacing: 10) {
            ZStack {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25)).frame(height: scrubFocused ? 14 : 8)
                        Capsule().fill(.white).frame(width: geo.size.width * fraction, height: scrubFocused ? 14 : 8)
                        if np.scrub.marker != nil {
                            Circle().fill(.white).frame(width: 28, height: 28)
                                .offset(x: geo.size.width * fraction - 14)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                TVScrubSurface(
                    onSwipe: { points, across in
                        guard let duration else { return }
                        np.scrub.swipe(by: TVScrub.seconds(forSwipe: points, across: across, duration: duration),
                                       from: player.position, duration: duration, entry: entry) { np.seek($0) }
                    },
                    onSelect: { if !np.scrub.click(seek: { np.seek($0) }) { np.playPausePressed() } },
                    onEdge: { forward in
                        np.scrub.edgeClick(forward ? .forward : .back, from: player.position, duration: duration,
                                           entry: entry) {
                            np.seek($0)
                        }
                    },
                    onBack: { np.scrub.back() },
                    onFocus: { focused in
                        scrubFocused = focused
                        if !focused { np.scrub.cancel() }
                    })
                .focused($focus, equals: .scrubber)
            }
            .frame(height: 44)
            HStack {
                Text(TVNowPlayingCopy.elapsed(shown)).monospacedDigit()
                Spacer()
                Text(TVNowPlayingCopy.remaining(position: shown, duration: duration)).monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Song position")
        .accessibilityValue(duration.map { "\(TVNowPlayingCopy.elapsed(shown)) of \(TVNowPlayingCopy.elapsed($0))" }
                            ?? TVNowPlayingCopy.elapsed(shown))   // fix round 1 (M4): no "of 0:00" without a length
        .accessibilityAdjustableAction { direction in
            let edge: TVScrub.Edge = direction == .increment ? .forward : .back
            np.scrub.edgeClick(edge, from: player.position, duration: duration, entry: entry) { np.seek($0) }
        }
        .accessibilityIdentifier("tv-now-playing-scrubber")
    }
}

/// Round 32 T3 (plan §5.9): the songs to come. Select on one plays it; nothing is reordered here.
struct TVUpNextList: View {
    @Environment(TVModel.self) private var model
    @Binding var isPresented: Bool

    var body: some View {
        let np = model.nowPlaying
        NavigationStack {
            List(np.upNext) { entry in
                Button {
                    np.playFromUpNext(entry.id)
                    isPresented = false
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.song.title).font(.headline)
                        Text(TVNowPlayingCopy.subtitle(artist: entry.song.artist, album: entry.song.album))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if np.isFind(entry.song) {
                            Label(TVNowPlayingCopy.findLine, systemImage: TVNowPlayingCopy.findSymbol)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("tv-up-next-\(entry.song.id)")
            }
            .navigationTitle(TVNowPlayingCopy.upNext)
        }
    }
}
