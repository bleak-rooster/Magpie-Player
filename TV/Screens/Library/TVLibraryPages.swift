import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): an album's page (plan §5.5; D469): as a playlist's, with disc headings.
struct TVAlbumPage: View {
    @Environment(TVModel.self) private var model
    let album: Album

    var body: some View {
        TVLoaded(load: { try await model.library.album(id: album.id) }) { full in
            let songs = full.songs ?? []
            TVSongsPage(coverId: full.coverArtId, title: full.name,
                        line: TVBrowseCopy.pageLine(kind: "Album", songs: songs.count, duration: songs.reduce(0) { $0 + $1.duration }),
                        songs: songs, symbol: "square.stack", discs: true)
        }
    }
}

/// Round 32 T2 (D469): an artist's page: picture, name, Play and Shuffle (every song of their albums here), Top songs
/// from your library (shown only when the server has them), Albums, then Singles & EPs.
struct TVArtistPage: View {
    @Environment(TVModel.self) private var model
    let artist: Artist
    /// The Play or Shuffle being gathered (fix round 1, M1): a second press cancels the first.
    @State private var gathering: Task<Void, Never>?
    /// Round 33 A1 fix round 1 (P1 review M1): the page's life; a gather finishing after it has gone starts nothing.
    @State private var life = TVStartLife()

    /// Fix round 1 (M1): Play and Shuffle gather at most this many releases' songs.
    static let maxReleases = 30

    struct Loaded {
        var artist: Artist
        var releases: TVArtistReleases
        var top: [Song]
    }

    var body: some View {
        TVLoaded(load: {
            let (full, albums) = try await model.library.artist(id: artist.id)
            return Loaded(artist: full, releases: TVArtistReleases(albums), top: await model.library.topSongs(artist: full.name))
        }) { loaded in
            ScrollView {
                VStack(alignment: .leading, spacing: 48) {
                    HStack(spacing: 48) {
                        TVArtwork(coverId: loaded.artist.coverArtId, size: 300, symbol: "music.mic", round: true)
                        VStack(alignment: .leading, spacing: 24) {
                            Text(loaded.artist.name).font(.title.weight(.semibold)).lineLimit(2)
                                .accessibilityAddTraits(.isHeader)
                            // Fix round 1 (I5): no releases and no top songs, no Play (no dead buttons); top songs alone
                            // play those.
                            // Round 33 P1 (R3, D506): the shared Play and Shuffle, each its own focus target.
                            if !loaded.releases.albums.isEmpty || !loaded.releases.singlesAndEPs.isEmpty || !loaded.top.isEmpty {
                                TVPlayShuffleButtons(play: { gather(loaded) { $0.play($1) } },
                                                     shuffle: { gather(loaded) { $0.shuffle($1) } })
                            }
                        }
                    }
                    .focusSection()
                    if !loaded.top.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(TVBrowseCopy.topSongs).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            let top = Array(loaded.top.prefix(10))
                            ForEach(top.indices, id: \.self) { TVSongRow(songs: top, index: $0, number: $0 + 1) }
                        }
                        .focusSection()
                    }
                    if !loaded.releases.albums.isEmpty {
                        TVShelf(title: TVBrowseCopy.albums) { ForEach(loaded.releases.albums.uniqued(by: \.id), id: \.id) { TVAlbumCard(album: $0) } }
                    }
                    if !loaded.releases.singlesAndEPs.isEmpty {
                        TVShelf(title: TVBrowseCopy.singlesAndEPs) {
                            ForEach(loaded.releases.singlesAndEPs.uniqued(by: \.id), id: \.id) { TVAlbumCard(album: $0) }
                        }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
        }
        .accessibilityIdentifier("tv-artist-page")
        // Round 33 A1 fix round 1 (P1 review M1): leaving the page stops a Play or Shuffle still gathering its songs.
        .onAppear { life.appear() }
        .onDisappear {
            life.disappear()
            gathering?.cancel()
            gathering = nil
        }
    }

    private func gather(_ loaded: Loaded, _ action: @escaping @MainActor (TVPlay, [Song]) -> Void) {
        gathering?.cancel()
        let play = TVPlay(model: model), life = life, library = model.library
        gathering = Task {
            let songs = await allSongs(loaded)
            guard !Task.isCancelled else { return }
            TVStartLife.finish(songs, startsMusic: true, alive: life.isAlive,
                               notice: { library.notice = TVBrowseCopy.couldNotPlay }, action: { action(play, $0) })
        }
    }

    /// Every song of the artist's releases, in page order, at most `maxReleases` of them (a release that can't be read
    /// is left out); the top songs when there are no releases.
    private func allSongs(_ loaded: Loaded) async -> [Song] {
        let releases = loaded.releases.albums + loaded.releases.singlesAndEPs
        guard !releases.isEmpty else { return loaded.top }
        var songs: [Song] = []
        for album in releases.prefix(Self.maxReleases) {
            if Task.isCancelled { return [] }
            songs += (try? await model.library.album(id: album.id).songs) ?? []
        }
        return songs
    }
}

/// Round 32 T2 (D469): Genres: the phone's genre groups (transferred; else its built-in grouping), each with its
/// genres; a genre opens its albums.
struct TVGenresScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        TVLoaded(load: { try await model.library.genres() }) { genres in
            let groups = GenreGroups.grouped(genres, preferences: model.library.layout.genres ?? .defaultValue)
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    if groups.isEmpty { TVEmptyView(title: TVBrowseCopy.nothingHere, line: nil, symbol: "guitars") }
                    ForEach(groups, id: \.group.id) { section in
                        TVShelf(title: section.group.name) {
                            ForEach(section.genres.uniqued(by: \.name), id: \.name) { genre in
                                NavigationLink(value: TVRoute.genre(genre.name)) {
                                    Label(genre.name, systemImage: "guitars").lineLimit(2).frame(width: 300, height: 120)
                                }
                                .buttonStyle(.card)
                            }
                        }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
        }
        .navigationTitle("Genres")
        .accessibilityIdentifier("tv-genres")
    }
}

struct TVGenrePage: View {
    @Environment(TVModel.self) private var model
    let genre: String

    var body: some View {
        TVLoaded(load: { try await model.library.albums(genre: genre) }) { albums in
            ScrollView {
                if albums.isEmpty { TVEmptyView(title: TVBrowseCopy.nothingHere, line: nil, symbol: "square.stack") }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(240), spacing: 40), count: 6),
                          alignment: .leading, spacing: 48) {
                    ForEach(albums.uniqued(by: \.id), id: \.id) { TVAlbumCard(album: $0, size: 240) }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
        }
        .navigationTitle(genre)
    }
}

/// Round 32 T2 (D469): Favourites: your starred songs, albums and artists, browse only (no Favourite button, PD14).
struct TVFavouritesScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        TVLoaded(load: { try await model.library.starred() }) { starred in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 48) {
                    if starred.songs.isEmpty && starred.albums.isEmpty && starred.artists.isEmpty {
                        TVEmptyView(title: TVBrowseCopy.nothingHere, line: nil, symbol: "heart")
                    }
                    if !starred.songs.isEmpty {
                        LazyVStack(alignment: .leading, spacing: 12) {   // fix round 1 (M2): many favourites
                            Text(TVBrowseCopy.songs).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            ForEach(starred.songs.indices, id: \.self) { TVSongRow(songs: starred.songs, index: $0) }
                        }
                        .focusSection()
                    }
                    if !starred.albums.isEmpty {
                        TVShelf(title: TVBrowseCopy.albums) { ForEach(starred.albums.uniqued(by: \.id), id: \.id) { TVAlbumCard(album: $0) } }
                    }
                    if !starred.artists.isEmpty {
                        TVShelf(title: TVBrowseCopy.artists) { ForEach(starred.artists.uniqued(by: \.id), id: \.id) { TVArtistCard(artist: $0) } }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
        }
        .navigationTitle("Favourites")
        .accessibilityIdentifier("tv-favourites")
    }
}
