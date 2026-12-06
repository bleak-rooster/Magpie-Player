import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Search (plan §5.8, PD14; D468): your library only, one `search3` per query, with
/// the system's search field (keyboard grid, dictation, the iPhone keyboard). Artists, Albums and Songs; nothing
/// found says so. Never an outside search or a request.
struct TVSearchScreen: View {
    @Environment(TVModel.self) private var model
    @State private var query = ""
    @State private var result: TVLibraryModel.Load<LibrarySearchResult>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 48) {
                    switch result {
                    case nil: EmptyView()
                    case .loading: TVLoadingView()
                    case .failed: TVUnreachableView { await run(query) }
                    case .loaded(let found):
                        if found.songs.isEmpty && found.albums.isEmpty && found.artists.isEmpty {
                            TVEmptyView(title: TVBrowseCopy.nothingFound(query.trimmingCharacters(in: .whitespacesAndNewlines)),
                                        line: nil, symbol: "magnifyingglass")
                        }
                        if !found.artists.isEmpty {
                            TVShelf(title: TVBrowseCopy.artists) { ForEach(found.artists, id: \.id) { TVArtistCard(artist: $0) } }
                        }
                        if !found.albums.isEmpty {
                            TVShelf(title: TVBrowseCopy.albums) { ForEach(found.albums, id: \.id) { TVAlbumCard(album: $0) } }
                        }
                        if !found.songs.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(TVBrowseCopy.songs).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                                ForEach(found.songs.indices, id: \.self) { TVSongRow(songs: found.songs, index: $0) }
                            }
                            .focusSection()
                        }
                    }
                }
                .padding(.horizontal, 80)
            }
            .searchable(text: $query, prompt: TVBrowseCopy.searchPrompt)
            .task(id: query) {
                // A short pause between keys, so each letter typed doesn't send a search (cancelled by the next key).
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                await run(query)
            }
            .tvRoutes()
        }
        .accessibilityIdentifier("tv-search")
    }

    private func run(_ text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { result = nil; return }
        result = .loading
        do {
            let found = try await model.library.search(text)
            if text == query { result = found.map { .loaded($0) } }
        } catch {
            if text == query { result = .failed }
        }
    }
}
