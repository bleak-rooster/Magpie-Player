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
        TVTabStack {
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
        }
        .accessibilityIdentifier("tv-home")
        // Fix round 1 (I2): read again when the session, the layout or the Finds library changes.
        .task(id: HomeKey(client: library.client.map(ObjectIdentifier.init), layout: library.layout,
                          finds: library.findsLibraryId)) { await library.loadHome() }
        .task(id: model.aurral.generation) { await model.discover.refresh() }   // Round 33 A1 fix round 1 (I2)
    }
}

private struct HomeKey: Hashable {
    var client: ObjectIdentifier?
    var layout: TVBrowseLayout
    var finds: Int?
}

/// One shelf of Home.
private struct TVHomeShelfView: View {
    @Environment(TVModel.self) private var model
    let shelf: TVHomeShelf

    var body: some View {
        let library = model.library
        switch shelf {
        case .newFinds:
            // Fix round 1 (M9): every find, newest first, with how many are new (plan §5.4).
            if case .loaded(let rows) = library.finds {
                let new = TVFindsList.newCount(rows)
                TVShelf(title: shelf.title, detail: new > 0 ? (TVFindsList.newLine(new), "sparkle") : nil) {
                    let songs = rows.map(\.song)
                    ForEach(rows.indices, id: \.self) { i in TVFindTile(songs: songs, index: i, status: rows[i].status) }
                }
            }
        case .playlists:
            TVShelf(title: shelf.title) {
                switch library.homePlaylists {
                case .loading: TVLoadingView()
                case .failed: Label(TVBrowseCopy.unreachableTitle, systemImage: "wifi.exclamationmark")
                // Round 33 A1 fix round 1 (I2; D516): without the playlists Discover shows while Aurral is signed in.
                case .loaded(let lists):
                    ForEach(model.discover.playlistsShown(lists).prefix(20).uniqued(by: \.id), id: \.id) { TVPlaylistCard(playlist: $0) }
                }
            }
        case .genres:
            TVShelf(title: shelf.title) {
                switch library.homeGenres {
                case .loading: TVLoadingView()
                case .failed: Label(TVBrowseCopy.unreachableTitle, systemImage: "wifi.exclamationmark")
                case .loaded(let genres):
                    ForEach(genres.prefix(20).uniqued(by: \.name), id: \.name) { genre in
                        NavigationLink(value: TVRoute.genre(genre.name)) {
                            Label(genre.name, systemImage: "guitars").lineLimit(2).frame(width: 300, height: 120)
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
                    ForEach(albums.uniqued(by: \.id), id: \.id) { TVAlbumCard(album: $0) }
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
    let status: TVFindStatus

    var body: some View {
        let song = songs[index]
        Button { TVPlay(model: model).play(songs, at: index) } label: {
            TVTileLabel(coverId: song.coverArtId, size: 300, title: song.title, line: song.artist, symbol: "record.circle",
                        status: status)
        }
        .buttonStyle(.borderless)
        .contextMenu { TVPlayMenu(item: .songs([song])) }
        .accessibilityLabel("\(song.title), \(song.artist), \(status.text)")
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
