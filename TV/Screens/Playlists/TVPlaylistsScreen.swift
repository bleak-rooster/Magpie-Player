import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Playlists (plan §5.5; D467). Every playlist this account sees, flows included as
/// the server names them (Q5), six across; All / Yours, starting on the phone's choice once transferred.
/// Round 33 A1 (owner, 2026-12-08, R4; D516): while Aurral is signed in, without Aurral's flows and playlists (they're
/// in Discover: the phone's rule, D185, D189); unchanged otherwise.
/// Round 34 D1 (owner, 2026-12-08; proposed D529): every playlist named as any Aurral item leaves, the user's or
/// another's, claimed or not, old copies too (Discover under All reaches each name); the picker's choice is Discover's
/// too (one stored value).
struct TVPlaylistsScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let library = model.library
        let show = library.layout.playlistShow
        TVTabStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    Picker("Show", selection: Binding(get: { show }, set: { library.setPlaylistShow($0) })) {
                        ForEach(TVPlaylistShow.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 600)
                    .accessibilityIdentifier("tv-playlists-show")
                    switch library.playlists {
                    case .loading: TVLoadingView()
                    case .failed: TVUnreachableView { await library.loadPlaylists() }
                    case .loaded(let all):
                        let lists = show.filter(model.discover.playlistsShown(all),   // Round 33 A1 (D516)
                                                username: model.playlistOwnerName)   // Round 44 T1 (D708)
                        if lists.isEmpty {
                            TVEmptyView(title: show == .all ? TVBrowseCopy.noPlaylistsTitle : TVBrowseCopy.noYourPlaylistsTitle,
                                        line: TVBrowseCopy.noPlaylistsLine, symbol: "music.note.list")
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(260), spacing: 40), count: 6),
                                      alignment: .leading, spacing: 48) {
                                ForEach(lists.uniqued(by: \.id), id: \.id) { TVPlaylistCard(playlist: $0) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
        }
        .accessibilityIdentifier("tv-playlists")
        .task(id: library.client.map(ObjectIdentifier.init)) { await library.loadPlaylists() }
        .task(id: model.aurral.generation) { await model.discover.refresh() }   // Round 33 A1 (D516)
    }
}

/// Round 32 T2 (D467, D471): a playlist's page: cover, name, "Playlist · N songs · length", Play and Shuffle, then its
/// songs (Select plays from that song).
struct TVPlaylistPage: View {
    @Environment(TVModel.self) private var model
    let playlist: Playlist

    var body: some View {
        TVLoaded(load: { try await model.library.playlist(id: playlist.id) }) { loaded in
            let (list, songs) = loaded
            TVSongsPage(coverId: list.coverArtId, title: list.name,
                        line: TVBrowseCopy.pageLine(kind: "Playlist", songs: songs.count, duration: songs.reduce(0) { $0 + $1.duration }),
                        songs: songs, symbol: "music.note.list")
        }
    }
}

/// Round 32 T2: the page an album or playlist shares (plan §5.5): a 480 pt cover beside its title, line, Play and
/// Shuffle; the songs below, with disc headings when an album has more than one disc.
/// Round 33 P1 (owner, 2026-12-08; R3, D506): a scrolling stack instead of a `List`, so the header's Play and Shuffle
/// (`TVPageHeader`) are two buttons the remote reaches one at a time, not one list row. Round 33 A1's Discover pages
/// use this page too.
struct TVSongsPage: View {
    @Environment(TVModel.self) private var model
    let coverId: String?
    let title: String
    let line: String
    let songs: [Song]
    var symbol = "music.note"
    var discs = false

    var body: some View {
        let play = TVPlay(model: model), songs = songs
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                TVPageHeader(coverId: coverId, title: title, line: line, symbol: symbol,
                             actions: songs.isEmpty ? nil : (play: { play.play(songs) }, shuffle: { play.shuffle(songs) }))
                    .padding(.bottom, 36)
                if discs, Set(songs.compactMap(\.disc)).count > 1 {
                    let groups = Dictionary(grouping: songs.indices) { songs[$0].disc ?? 1 }
                    ForEach(groups.keys.sorted(), id: \.self) { disc in
                        Text("Disc \(disc)").font(.headline).foregroundStyle(.secondary)
                            .padding(.top, 24)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(groups[disc] ?? [], id: \.self) { i in
                            TVSongRow(songs: songs, index: i, number: songs[i].track)
                        }
                    }
                } else {
                    ForEach(songs.indices, id: \.self) { i in
                        TVSongRow(songs: songs, index: i, number: discs ? songs[i].track ?? i + 1 : i + 1)
                    }
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 60)
        }
    }
}
