import MagpieCore
import Playback
import SwiftUI
import TVCore

/// Round 33 N1 (owner, 2026-12-08; R5, D508): the backdrop Now Playing, Queue and Lyrics share: the cover's colours
/// blurred across the whole screen, darkened towards the bottom so white words stay readable on any cover. Covers come
/// through `TVArtworkLoader` only (memory, no URL cache or cookies: TV security H1, PD12).
struct TVNowPlayingBackdrop: View {
    let coverId: String?

    var body: some View {
        ZStack {
            Color.black
            TVCover(coverId: coverId, pixelSize: TVNowPlayingModel.coverSize) { image in
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().blur(radius: 90).opacity(0.6)
                } else {
                    Color.clear
                }
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Round 33 N1 (D508): a song's cover at `side` points square, or a note on a soft square when there is none.
struct TVNowPlayingCover: View {
    let coverId: String?
    let side: CGFloat

    var body: some View {
        TVCover(coverId: coverId, pixelSize: TVNowPlayingModel.coverSize) { image in
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.white.opacity(0.12))
                    Image(systemName: "music.note").font(.system(size: side * 0.25)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.03, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: side * 0.06, y: side * 0.03)
        .accessibilityHidden(true)
    }
}

/// Round 33 N1 (D509, D511): the left of the Queue and Lyrics views: the cover, the song, and how far into it the music
/// is (the time gone and the time left), so the list or the words have the rest of the screen.
struct TVNowPlayingSideColumn: View {
    @Environment(TVModel.self) private var model
    let side: CGFloat

    var body: some View {
        let player = model.nowPlaying.player
        let song = player.queue.current?.song
        let duration = player.duration ?? song.flatMap { $0.duration > 0 ? $0.duration : nil }
        let position = player.position
        let fraction = duration.map { $0 > 0 && position.isFinite ? min(max(position / $0, 0), 1) : 0 } ?? 0
        VStack(alignment: .leading, spacing: 20) {
            TVNowPlayingCover(coverId: song?.coverArtId, side: side)
            VStack(alignment: .leading, spacing: 8) {
                Text(song?.title ?? TVNowPlayingCopy.nothingPlaying)
                    .font(.headline).lineLimit(2)
                if let song {
                    Text(TVNowPlayingCopy.subtitle(artist: song.artist, album: song.album))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            VStack(spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule().fill(.white).frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 6)
                HStack {
                    Text(TVNowPlayingCopy.elapsed(position)).monospacedDigit()
                    Spacer()
                    Text(TVNowPlayingCopy.remaining(position: position, duration: duration)).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Song position")
            .accessibilityValue(duration.map { "\(TVNowPlayingCopy.elapsed(position)) of \(TVNowPlayingCopy.elapsed($0))" }
                                ?? TVNowPlayingCopy.elapsed(position))
        }
        .frame(width: side)
    }
}
