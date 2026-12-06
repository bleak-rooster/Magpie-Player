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
                            Text(loaded.artist.name).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            HStack(spacing: 32) {
                                Button(TVBrowseCopy.play, systemImage: "play.fill") { Task { TVPlay(model: model).play(await allSongs(loaded)) } }
                                Button(TVBrowseCopy.shuffle, systemImage: "shuffle") { Task { TVPlay(model: model).shuffle(await allSongs(loaded)) } }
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
                        TVShelf(title: TVBrowseCopy.albums) { ForEach(loaded.releases.albums, id: \.id) { TVAlbumCard(album: $0) } }
                    }
                    if !loaded.releases.singlesAndEPs.isEmpty {
                        TVShelf(title: TVBrowseCopy.singlesAndEPs) {
                            ForEach(loaded.releases.singlesAndEPs, id: \.id) { TVAlbumCard(album: $0) }
                        }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
        }
        .accessibilityIdentifier("tv-artist-page")
    }

    /// Every song of the artist's albums, in page order (a release that can't be read is left out).
    private func allSongs(_ loaded: Loaded) async -> [Song] {
        var songs: [Song] = []
        for album in loaded.releases.albums + loaded.releases.singlesAndEPs {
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
                            ForEach(section.genres, id: \.name) { genre in
                                NavigationLink(value: TVRoute.genre(genre.name)) {
                                    Label(genre.name, systemImage: "guitars").frame(width: 300, height: 120)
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
                    ForEach(albums, id: \.id) { TVAlbumCard(album: $0, size: 240) }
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
                VStack(alignment: .leading, spacing: 48) {
                    if starred.songs.isEmpty && starred.albums.isEmpty && starred.artists.isEmpty {
                        TVEmptyView(title: TVBrowseCopy.nothingHere, line: nil, symbol: "heart")
                    }
                    if !starred.songs.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(TVBrowseCopy.songs).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            ForEach(starred.songs.indices, id: \.self) { TVSongRow(songs: starred.songs, index: $0) }
                        }
                        .focusSection()
                    }
                    if !starred.albums.isEmpty {
                        TVShelf(title: TVBrowseCopy.albums) { ForEach(starred.albums, id: \.id) { TVAlbumCard(album: $0) } }
                    }
                    if !starred.artists.isEmpty {
                        TVShelf(title: TVBrowseCopy.artists) { ForEach(starred.artists, id: \.id) { TVArtistCard(artist: $0) } }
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
