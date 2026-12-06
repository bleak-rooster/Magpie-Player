import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Library (plan §5.6; D466): at most six tiles, Artists, Albums, Songs, Genres,
/// Favourites and Finds (only with a Finds library, never in Aurral only), in the phone's Library order once
/// transferred. Playlists has its own tab; nothing for downloads, requests or discovery (PD12, PD14).
struct TVLibraryScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    Text("Library").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 40) {
                        ForEach(model.library.libraryRows, id: \.self) { row in
                            NavigationLink(value: TVRoute.row(row)) {
                                VStack(spacing: 16) {
                                    Image(systemName: row.symbol).font(.system(size: 60)).accessibilityHidden(true)
                                    Text(row.title).font(.callout)
                                }
                                .frame(width: 240, height: 200)
                            }
                            .buttonStyle(.card)
                            .accessibilityIdentifier("tv-library-\(row.rawValue)")
                        }
                    }
                    .focusSection()
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
            .tvRoutes()
        }
        .accessibilityIdentifier("tv-library")
    }
}

/// What a Library tile opens.
struct TVLibraryRowScreen: View {
    let row: LibraryRow

    var body: some View {
        switch row {
        case .artists: TVArtistsScreen()
        case .albums: TVAlbumsScreen()
        case .songs: TVSongsScreen()
        case .genres: TVGenresScreen()
        case .favourites: TVFavouritesScreen()
        case .finds: TVFindsScreen()
        default: TVEmptyView(title: row.title, line: nil, symbol: row.symbol)   // never offered (D466)
        }
    }
}
