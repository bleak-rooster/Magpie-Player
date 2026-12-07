import MagpieCore
import Playback
import SwiftUI
import TVCore

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, PD15, D472): Magpie's own Now Playing in the standard tvOS music layout:
/// the cover's colours blurred behind everything, the cover on the left, title, "Artist — Album" and (only for a find)
/// "Find · not counted" beside it, then the transport row and the scrubber with the time gone and the time left.
/// Focus starts on Play/Pause.
/// Round 33 N1 (owner, 2026-12-08; R5, D508): laid out from the space it is given (the screen less its safe area,
/// `TVNowPlayingLayout`), never fixed sizes that run off a television: the cover and the words beside it, then the
/// scrubber, then the transport row: Shuffle and Repeat (their state in words) on the left, Previous, Play/Pause and
/// Next in the middle, Queue and Lyrics on the right (D509–D511), each opening full screen over this one; Menu brings
/// it back. How this screen itself is shown, and Menu on it, belong to whoever presents it (no TabView assumed).
struct TVNowPlayingScreen: View {
    @Environment(TVModel.self) private var model
    @FocusState private var focus: Control?
    @State private var showsQueue = false
    @State private var showsLyrics = false
    @State private var scrubFocused = false

    enum Control: Hashable { case shuffle, previous, playPause, next, repeatMode, queue, lyrics, scrubber }

    var body: some View {
        let np = model.nowPlaying
        let player = np.player
        GeometryReader { geo in
            let layout = TVNowPlayingLayout(width: geo.size.width, height: geo.size.height)
            VStack(spacing: layout.sectionGap) {
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: layout.columnGap) {
                    TVNowPlayingCover(coverId: player.queue.current?.song.coverArtId, side: layout.coverSide)
                    details(np, player)
                }
                .frame(height: layout.coverSide)
                scrubber(np, player)
                transport(np, player)
                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { TVNowPlayingBackdrop(coverId: player.queue.current?.song.coverArtId) }
        .environment(\.colorScheme, .dark)
        .defaultFocus($focus, .playPause)
        .onChange(of: player.queue.current?.id) { _, _ in np.scrub.cancel() }
        .fullScreenCover(isPresented: $showsQueue) { TVQueueView().environment(model) }
        .fullScreenCover(isPresented: $showsLyrics) { TVLyricsView().environment(model) }
    }

    // MARK: - Parts

    private func details(_ np: TVNowPlayingModel, _ player: Player) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if let song = player.queue.current?.song {
                Text(song.title).font(.title.weight(.bold)).lineLimit(3).minimumScaleFactor(0.6)
                Text(TVNowPlayingCopy.subtitle(artist: song.artist, album: song.album))
                    .font(.title3).foregroundStyle(.secondary).lineLimit(2)
            } else {
                Text(TVNowPlayingCopy.nothingPlaying).font(.title2.weight(.semibold)).foregroundStyle(.secondary)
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

    /// Shuffle and Repeat on the left, the transport in the middle, Queue and Lyrics on the right. The side groups take
    /// equal widths so Play/Pause sits in the middle of the screen.
    private func transport(_ np: TVNowPlayingModel, _ player: Player) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 24) {
                stateButton(.shuffle, symbol: "shuffle", label: "Shuffle",
                            state: TVNowPlayingCopy.shuffleState(player.isShuffled), id: "tv-now-playing-shuffle") {
                    player.setShuffled(!player.isShuffled)
                }
                stateButton(.repeatMode, symbol: player.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat",
                            state: Self.repeatState(player.repeatMode), id: "tv-now-playing-repeat") {
                    player.repeatMode = player.repeatMode.next
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 32) {
                roundButton(.previous, symbol: "backward.fill", label: "Previous", size: 92) { player.previous() }
                roundButton(.playPause, symbol: player.isPlaying ? "pause.fill" : "play.fill",
                            label: player.isPlaying ? "Pause" : "Play", size: 116) { np.playPausePressed() }
                    .accessibilityIdentifier("tv-now-playing-play-pause")
                roundButton(.next, symbol: "forward.fill", label: "Next", size: 92) { player.next() }
            }

            HStack(spacing: 24) {
                // D509, D511: always offered while something plays (each view says what there is).
                pillButton(.queue, title: TVNowPlayingCopy.queue, symbol: "list.bullet", id: "tv-now-playing-queue") {
                    showsQueue = true
                }
                pillButton(.lyrics, title: TVNowPlayingCopy.lyrics, symbol: "quote.bubble", id: "tv-now-playing-lyrics") {
                    showsLyrics = true
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .disabled(player.queue.current == nil)
    }

    private static func repeatState(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }

    /// Previous, Play/Pause and Next: a symbol in a round platter.
    private func roundButton(_ which: Control, symbol: String, label: String, size: CGFloat,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.36, weight: .semibold))
                .frame(width: size, height: size)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .focused($focus, equals: which)
        .accessibilityLabel(label)
    }

    /// Shuffle and Repeat: the symbol and the state as a word beside it ("Off", "On", "All", "One"), never shape alone.
    private func stateButton(_ which: Control, symbol: String, label: String, state: String, id: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(state).font(.callout.weight(.semibold))
            }
            .frame(minWidth: 120, minHeight: 64)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .focused($focus, equals: which)
        .accessibilityLabel(label)
        .accessibilityValue(state)
        .accessibilityIdentifier(id)
    }

    /// Queue and Lyrics: a symbol and its name.
    private func pillButton(_ which: Control, title: String, symbol: String, id: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.semibold))
                .frame(minHeight: 64)
                .padding(.horizontal, 8)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .focused($focus, equals: which)
        .accessibilityIdentifier(id)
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
                        Capsule().fill(.white.opacity(scrubFocused ? 0.35 : 0.22)).frame(height: scrubFocused ? 14 : 8)
                        Capsule().fill(.white).frame(width: geo.size.width * fraction, height: scrubFocused ? 14 : 8)
                        if np.scrub.marker != nil {
                            Circle().fill(.white).frame(width: 28, height: 28)
                                .offset(x: geo.size.width * fraction - 14)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .animation(.easeOut(duration: 0.15), value: scrubFocused)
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
