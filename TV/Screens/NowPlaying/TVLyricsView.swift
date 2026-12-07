import MagpieCore
import Playback
import SwiftUI
import TVCore

/// Round 33 N1 (owner, 2026-12-08; R5, D510, D511): the current song's words, full screen over Now Playing: the cover,
/// the song and its time on the left, the words on the right. Synced lyrics follow the song: the line being sung is
/// full-strength, larger, marked by a bar beside it (fix round 1, M3) and kept in the middle (and "selected" to
/// VoiceOver); the rest are dimmed. Unsynced lyrics
/// are plain text, scrolled line by line with the remote. "No lyrics for this song" when the server has none, "Finding
/// the words…" while it is asked, and a failed read says so with Try Again. A new song reads its own words. Menu goes
/// back (the system's dismissal of the full-screen cover).
struct TVLyricsView: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let np = model.nowPlaying
        let song = np.player.queue.current?.song
        GeometryReader { geo in
            let layout = TVNowPlayingLayout(width: geo.size.width, height: geo.size.height)
            HStack(alignment: .center, spacing: layout.columnGap) {
                TVNowPlayingSideColumn(side: layout.sideCoverSide)
                content(np, songId: song?.id, height: geo.size.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { TVNowPlayingBackdrop(coverId: song?.coverArtId) }
        .environment(\.colorScheme, .dark)
        .task(id: song?.id) { await np.lyrics.load(songId: song?.id) }
    }

    @ViewBuilder
    private func content(_ np: TVNowPlayingModel, songId: String?, height: CGFloat) -> some View {
        // Until this song's read has begun, the last song's words are never shown.
        let state = np.lyrics.songId == songId ? np.lyrics.state : .loading
        switch state {
        case .loading:
            VStack(spacing: 24) {
                ProgressView()
                Text(TVNowPlayingCopy.loadingLyrics).font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tv-lyrics-loading")
        case .failed:
            VStack(spacing: 24) {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 72)).accessibilityHidden(true)
                Text(TVNowPlayingCopy.lyricsFailed).font(.title3.weight(.semibold))
                Text(TVNowPlayingCopy.lyricsFailedLine).foregroundStyle(.secondary)
                Button(TVNowPlayingCopy.tryAgain) { Task { await np.lyrics.load(songId: songId, fresh: true) } }
                    .accessibilityIdentifier("tv-lyrics-try-again")
            }
            .multilineTextAlignment(.center)
        case .loaded(.none):
            VStack(spacing: 24) {
                Image(systemName: TVNowPlayingCopy.noLyricsSymbol).font(.system(size: 72)).accessibilityHidden(true)
                Text(TVNowPlayingCopy.noLyrics).font(.title3.weight(.semibold))
                Text(TVNowPlayingCopy.noLyricsLine).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tv-lyrics-none")
        case .loaded(.synced(let lines)):
            TVSyncedLyrics(lines: lines, current: TVLyricsContent.synced(lines).currentLine(at: np.player.position),
                           height: height)
        case .loaded(.plain(let lines)):
            TVPlainLyrics(lines: lines)
        }
    }
}

/// Round 33 N1 (D511): synced words that follow the song, the line being sung kept in the middle.
private struct TVSyncedLyrics: View {
    let lines: [TVLyricsContent.Line]
    let current: Int?
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 34) {
                    ForEach(lines.indices, id: \.self) { index in
                        let isCurrent = index == current
                        HStack(alignment: .center, spacing: 22) {
                            // Fix round 1 (M3): a bar beside the sung line, so it isn't marked by brightness alone.
                            Capsule().fill(.white).frame(width: 8, height: 46)
                                .opacity(isCurrent ? 1 : 0)
                                .accessibilityHidden(true)
                            Text(lines[index].text)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                                .opacity(isCurrent ? 1 : 0.38)
                                .scaleEffect(isCurrent ? 1 : 0.94, anchor: .leading)
                                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                                .accessibilityIdentifier(isCurrent ? "tv-lyrics-current" : "tv-lyrics-line-\(index)")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(index)
                    }
                }
                .padding(.vertical, height * 0.42)   // the first and last lines can reach the middle
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: current)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(true)
            .onChange(of: current, initial: true) { _, new in
                let target = new ?? 0
                if reduceMotion { proxy.scrollTo(target, anchor: .center) }
                else { withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(target, anchor: .center) } }
            }
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                   .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tv-lyrics-synced")
    }
}

/// Round 33 N1 (D511): unsynced words as plain text. Each line takes focus in turn, so the remote scrolls through them.
private struct TVPlainLyrics: View {
    let lines: [String]
    @FocusState private var focused: Int?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(lines.indices, id: \.self) { index in
                    let text = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty {
                        Color.clear.frame(height: 24).accessibilityHidden(true)
                    } else {
                        Text(text)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .opacity(focused == nil || focused == index ? 1 : 0.6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .focusable()
                            .focused($focused, equals: index)
                            .accessibilityIdentifier("tv-lyrics-plain-line-\(index)")
                    }
                }
            }
            .padding(.vertical, 60)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tv-lyrics-plain")
    }
}
