import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): the TV's tiles (plan §5.2: tiles lift on focus; §5.4–§5.6; D465–D469). Each one
/// opens its page on Select; albums and playlists offer Play, Shuffle, Play Next and Play Later on a long-press.
struct TVAlbumCard: View {
    let album: Album
    var size: CGFloat = 300
    @State private var life = TVStartLife()   // Round 33 A1 fix round 1 (P1 review M1)

    var body: some View {
        NavigationLink(value: TVRoute.album(album)) {
            TVTileLabel(coverId: album.coverArtId, size: size, title: album.name, line: album.artist, symbol: "square.stack")
        }
        .buttonStyle(.borderless)
        .contextMenu { TVPlayMenu(item: .album(album), life: life) }
        .onAppear { life.appear() }
        .onDisappear { life.disappear() }
        .accessibilityLabel("\(album.name), \(album.artist)")
        .accessibilityIdentifier("tv-album-\(album.id)")
    }
}

struct TVPlaylistCard: View {
    let playlist: Playlist
    var size: CGFloat = 260
    @State private var life = TVStartLife()   // Round 33 A1 fix round 1 (P1 review M1)

    var body: some View {
        NavigationLink(value: TVRoute.playlist(playlist)) {
            TVTileLabel(coverId: playlist.coverArtId, size: size, title: playlist.name,
                        line: TVBrowseCopy.playlistLine(playlist), symbol: "music.note.list")
        }
        .buttonStyle(.borderless)
        .contextMenu { TVPlayMenu(item: .playlist(playlist), life: life) }
        .onAppear { life.appear() }
        .onDisappear { life.disappear() }
        .accessibilityLabel("\(playlist.name), \(TVBrowseCopy.playlistLine(playlist))")
        .accessibilityIdentifier("tv-playlist-\(playlist.id)")
    }
}

struct TVArtistCard: View {
    let artist: Artist
    var size: CGFloat = 220

    var body: some View {
        NavigationLink(value: TVRoute.artist(artist)) {
            TVTileLabel(coverId: artist.coverArtId, size: size, title: artist.name, line: nil, symbol: "music.mic", round: true)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(artist.name)
        .accessibilityIdentifier("tv-artist-\(artist.id)")
    }
}

struct TVTileLabel: View {
    let coverId: String?
    let size: CGFloat
    let title: String
    let line: String?
    var symbol = "music.note"
    var round = false
    /// A find's state under its tile (text plus a symbol, D470).
    var status: TVFindStatus?

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: 8) {
            TVArtwork(coverId: coverId, size: size, symbol: symbol, round: round)
            Text(title).font(.callout).lineLimit(1)
            if let line { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if let status { Label(status.text, systemImage: status.symbol).font(.caption).lineLimit(1) }
        }
        .frame(width: size)
    }
}

/// A song row (66 pt, plan §5.5): number, title, artist, time (or a find's status). Select plays from this song; a
/// long-press offers Play Next, Play Later, Go to Album and Go to Artist (D471).
struct TVSongRow: View {
    @Environment(TVModel.self) private var model
    @Environment(TVNavigator.self) private var navigator: TVNavigator?
    let songs: [Song]
    let index: Int
    var number: Int?
    var status: TVFindStatus?

    var body: some View {
        let song = songs[index]
        Button { TVPlay(model: model).play(songs, at: index) } label: {
            HStack(spacing: 24) {
                if let number {
                    Text("\(number)").monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                }
                Text(song.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(song.artist).foregroundStyle(.secondary).lineLimit(1).frame(width: 420, alignment: .leading)
                if let status {
                    Label(status.text, systemImage: status.symbol).frame(width: 300, alignment: .leading)
                } else {
                    Text(TVBrowseCopy.time(song.duration)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .frame(minHeight: 66)
        }
        .contextMenu {
            Button(TVBrowseCopy.playNext, systemImage: "text.line.first.and.arrowtriangle.forward") {
                TVPlay(model: model).playNext([song])
            }
            Button(TVBrowseCopy.playLater, systemImage: "text.line.last.and.arrowtriangle.forward") {
                TVPlay(model: model).playLater([song])
            }
            // Fix round 1 (I4): Buttons that push onto the tab's own path (no NavigationLink inside a menu).
            if let navigator, let album = TVRoute.album(of: song) {
                Button(TVBrowseCopy.goToAlbum, systemImage: "square.stack") { navigator.open(album) }
            }
            if let navigator, let artist = TVRoute.artist(of: song) {
                Button(TVBrowseCopy.goToArtist, systemImage: "music.mic") { navigator.open(artist) }
            }
        }
        .accessibilityIdentifier("tv-song-\(song.id)")
    }
}

/// A shelf: a heading and a row of tiles that scrolls sideways.
struct TVShelf<Content: View>: View {
    let title: String
    var detail: (text: String, symbol: String)?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if let detail { Label(detail.text, systemImage: detail.symbol).font(.callout).foregroundStyle(.secondary) }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) { content }
                    .padding(.vertical, 20)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}
