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
