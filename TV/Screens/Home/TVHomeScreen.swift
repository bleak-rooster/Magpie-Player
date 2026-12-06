import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Home (plan §5.4; D465). A greeting, then only shelves the music server fills, in
/// the phone's Home order (transferred, else its default): Recently played, Recently added, New finds (only with a
/// Finds library and at least one new find), Most played, Favourites, Random albums, Playlists, Genres. Read fresh
/// each launch; each shelf says "Loading…" until it has its tiles, and says so when it couldn't be read.
struct TVHomeScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let library = model.library
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 48) {
                    Text(TVHomeGreeting.line(Date())).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(library.homeShelves, id: \.self) { shelf in
                        TVHomeShelfView(shelf: shelf)
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
            .tvRoutes()
        }
        .accessibilityIdentifier("tv-home")
        .task(id: library.client.map(ObjectIdentifier.init)) { await library.loadHome() }
    }
}

/// One shelf of Home.
private struct TVHomeShelfView: View {
    @Environment(TVModel.self) private var model
    let shelf: TVHomeShelf

    var body: some View {
        let library = model.library
        switch shelf {
        case .newFinds:
            if case .loaded(let rows) = library.finds {
                let new = rows.filter { $0.status == .new }
                TVShelf(title: shelf.title, detail: (TVFinds.newLine(new.count), "sparkle")) {
                    let songs = new.map(\.song)
                    ForEach(songs.indices, id: \.self) { i in TVFindTile(songs: songs, index: i) }
                }
            }
        case .playlists:
            TVShelf(title: shelf.title) {
                switch library.homePlaylists {
                case .loading: TVLoadingView()
                case .failed: Label(TVBrowseCopy.unreachableTitle, systemImage: "wifi.exclamationmark")
                case .loaded(let lists): ForEach(lists.prefix(20), id: \.id) { TVPlaylistCard(playlist: $0) }
                }
            }
        case .genres:
            TVShelf(title: shelf.title) {
                switch library.homeGenres {
                case .loading: TVLoadingView()
                case .failed: Label(TVBrowseCopy.unreachableTitle, systemImage: "wifi.exclamationmark")
                case .loaded(let genres):
                    ForEach(genres.prefix(20), id: \.name) { genre in
                        NavigationLink(value: TVRoute.genre(genre.name)) {
                            Label(genre.name, systemImage: "guitars").frame(width: 300, height: 120)
                        }
                        .buttonStyle(.card)
                    }
                }
            }
        case .recentlyPlayed, .recentlyAdded, .mostPlayed, .favourites, .randomAlbums:
            TVShelf(title: shelf.title) {
                switch library.albumShelves[shelf] ?? .loading {
                case .loading: TVLoadingView()
                case .failed: Label(TVBrowseCopy.unreachableTitle, systemImage: "wifi.exclamationmark")
                case .loaded(let albums):
                    if albums.isEmpty {
                        Label(TVBrowseCopy.nothingHere, systemImage: "square.stack").foregroundStyle(.secondary)
                    }
                    ForEach(albums, id: \.id) { TVAlbumCard(album: $0) }
                }
            }
        }
    }
}

/// A find on Home's New finds shelf: Select plays the new finds from this one.
private struct TVFindTile: View {
    @Environment(TVModel.self) private var model
    let songs: [Song]
    let index: Int

    var body: some View {
        let song = songs[index]
        Button { TVPlay(model: model).play(songs, at: index) } label: {
            TVTileLabel(coverId: song.coverArtId, size: 300, title: song.title, line: song.artist, symbol: "record.circle")
        }
        .buttonStyle(.borderless)
        .contextMenu { TVPlayMenu(item: .songs([song])) }
        .accessibilityLabel("\(song.title), \(song.artist), \(TVFindStatus.new.text)")
    }
}

/// Round 32 T2: Home's greeting, by the hour.
enum TVHomeGreeting {
    static func line(_ date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }
}
