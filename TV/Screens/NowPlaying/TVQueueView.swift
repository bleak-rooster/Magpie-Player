import MagpieCore
import Playback
import SwiftUI
import TVCore

/// Round 33 N1 (owner, 2026-12-08; R5, D509): the queue, full screen over Now Playing: the cover and the song on the
/// left, the list on the right: the current song first, marked "Now Playing" in words with a speaker (never the
/// highlight alone), then what comes next (up to 100). Focus starts on the current song. Select on a coming song plays
/// it (the songs before it count as played, the order stays, D477) and goes back to Now Playing; Select on the current
/// song just goes back. Menu goes back (the system's dismissal of the full-screen cover).
struct TVQueueView: View {
    @Environment(TVModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: UUID?

    var body: some View {
        let np = model.nowPlaying
        let rows = np.queueRows
        GeometryReader { geo in
            let layout = TVNowPlayingLayout(width: geo.size.width, height: geo.size.height)
            HStack(alignment: .center, spacing: layout.columnGap) {
                TVNowPlayingSideColumn(side: layout.sideCoverSide)
                VStack(alignment: .leading, spacing: 16) {
                    Text(TVNowPlayingCopy.queue).font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, 30)   // in line with the rows
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(rows) { row in
                                Button {
                                    np.playFromQueue(row.id)
                                    dismiss()
                                } label: {
                                    TVQueueRowLabel(row: row, isFind: np.isFind(row.entry.song))
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.roundedRectangle(radius: 18))
                                .focused($focus, equals: row.id)
                                .accessibilityIdentifier("tv-queue-row-\(row.entry.song.id)")
                            }
                            if rows.count == 1 {
                                // Fix round 1 (M1): the music stops at the end only when nothing repeats.
                                Label(TVNowPlayingCopy.nothingNext(repeats: np.player.repeatMode != .off),
                                      systemImage: "music.note.list")
                                    .font(.callout).foregroundStyle(.secondary)
                                    .padding(.top, 12)
                            }
                        }
                        .padding(.vertical, 24)
                        .padding(.horizontal, 30)   // room for a focused row's lift
                    }
                    .scrollClipDisabled()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { TVNowPlayingBackdrop(coverId: np.player.queue.current?.song.coverArtId) }
        .environment(\.colorScheme, .dark)
        .defaultFocus($focus, rows.first?.id)
    }
}

/// One queue row: a small cover, the title, "Artist — Album", a find's line, and on the current song "Now Playing".
private struct TVQueueRowLabel: View {
    let row: TVQueueRow
    let isFind: Bool

    var body: some View {
        let song = row.entry.song
        HStack(spacing: 24) {
            TVCover(coverId: song.coverArtId, pixelSize: 160) { image in
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Rectangle().fill(.white.opacity(0.12))
                        Image(systemName: "music.note").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 80, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title).font(.headline).lineLimit(1)
                Text(TVNowPlayingCopy.subtitle(artist: song.artist, album: song.album))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if isFind {
                    Label(TVNowPlayingCopy.findLine, systemImage: TVNowPlayingCopy.findSymbol)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 16)
            if row.isCurrent {
                Label(TVNowPlayingCopy.nowPlaying, systemImage: TVNowPlayingCopy.nowPlayingSymbol)
                    .font(.callout.weight(.semibold))
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
