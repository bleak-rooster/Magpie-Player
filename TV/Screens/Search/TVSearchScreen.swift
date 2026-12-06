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
    /// The query `result` answers (fix round 1, M4): "Nothing in your library for …" names what was searched, not
    /// what is being typed.
    @State private var resultQuery = ""

    var body: some View {
        TVTabStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 48) {
                    switch result {
                    case nil: EmptyView()
                    case .loading: TVLoadingView()
                    case .failed: TVUnreachableView { await run(resultQuery) }
                    case .loaded(let found):
                        if found.songs.isEmpty && found.albums.isEmpty && found.artists.isEmpty {
                            TVEmptyView(title: TVBrowseCopy.nothingFound(resultQuery),
                                        line: nil, symbol: "magnifyingglass")
                        }
                        if !found.artists.isEmpty {
                            TVShelf(title: TVBrowseCopy.artists) { ForEach(found.artists.uniqued(by: \.id), id: \.id) { TVArtistCard(artist: $0) } }
                        }
                        if !found.albums.isEmpty {
                            TVShelf(title: TVBrowseCopy.albums) { ForEach(found.albums.uniqued(by: \.id), id: \.id) { TVAlbumCard(album: $0) } }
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
        }
        .accessibilityIdentifier("tv-search")
    }

    private func run(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { result = nil; return }
        result = .loading
        resultQuery = trimmed
        do {
            let found = try await model.library.search(text)
            if text == query { result = found.map { .loaded($0) } }
        } catch {
            if text == query { result = .failed }
        }
    }
}
