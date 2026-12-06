import MagpieCore
import SwiftUI

/// Round 32 T2 (owner, 2026-12-06): where Select goes on the TV (plan §5.4–§5.7; D465–D470). Every tab keeps its own
/// navigation stack, so Menu walks back through it and, at the tab's root, reaches the tab bar (the system's way).
enum TVRoute: Hashable {
    case album(Album)
    case playlist(Playlist)
    case artist(Artist)
    case genre(String)
    case row(LibraryRow)
}

extension TVRoute {
    /// A song's album page (Go to Album), when the server named its album.
    static func album(of song: Song) -> TVRoute? {
        song.albumId.map { .album(Album(id: $0, name: song.album, artist: song.artist, artistId: song.artistId,
                                        songCount: 0, duration: 0, coverArtId: song.coverArtId)) }
    }

    /// A song's artist page (Go to Artist), when the server named its artist.
    static func artist(of song: Song) -> TVRoute? {
        song.artistId.map { .artist(Artist(id: $0, name: song.artist, albumCount: 0)) }
    }
}

extension Sequence {
    /// Fix round 1 (M5): the first of each id, so a server that repeats an id can't confuse a `ForEach`.
    func uniqued<ID: Hashable>(by id: (Element) -> ID) -> [Element] {
        var seen = Set<ID>()
        return filter { seen.insert(id($0)).inserted }
    }
}

extension View {
    /// The pages any tab can open.
    func tvRoutes() -> some View {
        navigationDestination(for: TVRoute.self) { route in
            switch route {
            case .album(let album): TVAlbumPage(album: album)
            case .playlist(let playlist): TVPlaylistPage(playlist: playlist)
            case .artist(let artist): TVArtistPage(artist: artist)
            case .genre(let name): TVGenrePage(genre: name)
            case .row(let row): TVLibraryRowScreen(row: row)
            }
        }
    }
}
