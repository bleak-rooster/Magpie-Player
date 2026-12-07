import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Playlists (plan §5.5; D467). Every playlist this account sees, flows included as
/// the server names them (Q5), six across; All / Yours, starting on the phone's choice once transferred.
/// Round 33 A1 (owner, 2026-12-08, R4; D516): while Aurral is signed in, without Aurral's flows and playlists (they're
/// in Discover: the phone's rule, D185, D189); unchanged otherwise.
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
                                                username: model.session?.credentials.username ?? "")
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
struct TVSongsPage: View {
    @Environment(TVModel.self) private var model
    let coverId: String?
    let title: String
    let line: String
    let songs: [Song]
    var symbol = "music.note"
    var discs = false

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 48) {
                    TVArtwork(coverId: coverId, size: 480, symbol: symbol)
                    VStack(alignment: .leading, spacing: 20) {
                        Text(title).font(.title2.weight(.semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                        Text(line).foregroundStyle(.secondary)
                        if !songs.isEmpty {   // no dead buttons: nothing to play, no Play
                            HStack(spacing: 32) {
                                Button(TVBrowseCopy.play, systemImage: "play.fill") { TVPlay(model: model).play(songs) }
                                    .accessibilityIdentifier("tv-page-play")
                                Button(TVBrowseCopy.shuffle, systemImage: "shuffle") { TVPlay(model: model).shuffle(songs) }
                                    .accessibilityIdentifier("tv-page-shuffle")
                            }
                        }
                    }
                }
                .focusSection()
            }
            if discs, Set(songs.compactMap(\.disc)).count > 1 {
                let groups = Dictionary(grouping: songs.indices) { songs[$0].disc ?? 1 }
                ForEach(groups.keys.sorted(), id: \.self) { disc in
                    Section("Disc \(disc)") {
                        ForEach(groups[disc] ?? [], id: \.self) { i in
                            TVSongRow(songs: songs, index: i, number: songs[i].track)
                        }
                    }
                }
            } else {
                Section {
                    ForEach(songs.indices, id: \.self) { i in
                        TVSongRow(songs: songs, index: i, number: discs ? songs[i].track ?? i + 1 : i + 1)
                    }
                }
            }
        }
        .padding(.horizontal, 80)
    }
}
