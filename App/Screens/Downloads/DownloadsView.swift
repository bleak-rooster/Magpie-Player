import DesignSystem
import MagpieCore
import Playback
import Search
import SwiftUI

/// Library › Downloads (spec §6, Task 14): what's on the phone, by Albums, Artists, Playlists or Songs, from the
/// snapshots kept with the files, so it works with no server. Songs play from the phone. Genres (Task 19) groups the
/// downloads' genres like Library › Genres.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var catalog: OfflineCatalog?
    @State private var kind = Kind.albums
    @State private var removing: Song?
    /// Round 30 C (D412): "Only complete albums", read from this phone's setting when the screen opens.
    @State private var completeOnly = false
    /// Round 44 L1 (owner, 2026-12-21; D696): the letter the shown list is filtered to; nil is the whole list. Genres
    /// (grouped in its own order) keeps the scroll jump.
    @State private var letter: String?
    private let themed = Themed()

    enum Kind: String, CaseIterable, Identifiable {
        case albums = "Albums", artists = "Artists", playlists = "Playlists", songs = "Songs", genres = "Genres"
        var id: String { rawValue }
    }

    var body: some View {
        // Fix round 1 (M3): the albums shown, filtered once per update (the index and the grid share them).
        let albums = kind == .albums ? catalog.map { model.downloadedAlbums(in: $0, completeOnly: completeOnly) } : nil
        let index = index(albums: albums)   // once per update (the catalog lists are rebuilt and folded)
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
                OfflineNoticeRow()   // round 28 O3 fix round 1 (design H5): at accessibility sizes, it scrolls away
                if model.downloadsUnavailable {   // Round 30 C fix round 2 (R1, D408)
                    DownloadsUnavailableLine().padding(.horizontal, Tokens.Spacing.largeTitleMargin)
                }
                DownloadingNowLink().padding(.horizontal, Tokens.Spacing.largeTitleMargin)   // P1, while anything downloads
                Picker("Show", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Tokens.Spacing.largeTitleMargin)
                .accessibilityIdentifier("downloads-kind")
                if let catalog {
                    content(catalog, albums: albums ?? [], sections: index.sections)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(.vertical, Tokens.Spacing.l)
            .id("downloads-top")
        }
        // Round 44 L1 (D696): a filter, and Show all, start at the top.
        .onChange(of: letter) { proxy.scrollTo("downloads-top", anchor: .top) }
        .onChange(of: kind) { letter = nil }
        // P2: offline too, the index runs over what's on the phone.
        .letterIndex(available: Set(index.sections.map(\.key)), hidden: index.sections.isEmpty,
                     selected: kind == .genres ? nil : letter,
                     filter: kind == .genres ? nil : LetterFilterConfig(noun: filterNoun, count: { shownCount }, clear: { letter = nil })) { picked in
            if kind != .genres { letter = picked; return }
            let letter = picked
            guard let target = LetterIndex.target(letter, in: index.sections),
                  index.ids.indices.contains(target.range.lowerBound) else { return }
            // Round 24 (D225): onto the letter's header (Genres, grouped in its own order, has none).
            let headed = kind == .genres ? [] : index.sections
            proxy.scrollToLetter(index: target.range.lowerBound, sections: headed, itemCount: index.ids.count) {
                index.ids[$0]
            }
        }
        }
        // Round 28 O3 (O1's design M4, D329): the offline notice above the scroll view, never a row in it; pull to refresh
        // offline tries the library again (D326), online reads the phone again.
        .safeAreaInset(edge: .top, spacing: 0) { OfflineNoticeInset() }
        .refreshable {
            // Fix round 1 (review M5): in its own task, so a pull cut short never shows an error (Z2).
            await RefreshSafety.run {
                // Fix round 2 (m3): in Offline mode, read the phone again and say Offline mode is on; offline by itself,
                // try the library; then (as before) read the phone again.
                _ = await OfflineRefresh.run(model, reread: { catalog = await model.offlineCatalog })
                catalog = await model.offlineCatalog
            }
        }
        .navigationTitle("Downloads")
        .magpieScreen()
        .songRemovalDialog($removing)
        // Again whenever a song lands on or leaves the phone.
        .task(id: model.downloads?.localFiles.count) { catalog = await model.offlineCatalog }
        .onAppear { completeOnly = model.downloadsCompleteAlbumsOnly }
        .onChange(of: completeOnly) { _, on in model.downloadsCompleteAlbumsOnly = on }
    }

    /// `sections`: the shown kind's letter runs (the index's), for the letter headers past 25 (round 24, D225).
    @ViewBuilder private func content(_ catalog: OfflineCatalog, albums: [Album],
                                      sections: [LetterIndex.Section]) -> some View {
        switch kind {
        case .albums:
            if catalog.albums().isEmpty {
                empty
            } else {
                completeOnlyToggle
                if albums.isEmpty { noneComplete } else {
                    let shown = LetterFilteredList.shown(albums, letter: letter, sections: sections)
                    filteredEmpty(shown.isEmpty)
                    AlbumLetterGrid(albums: shown, sections: letter == nil ? sections : [])
                }
            }
        case .artists:
            let artists = catalog.artists()
            if artists.isEmpty { empty } else {
                let shown = LetterFilteredList.shown(artists, letter: letter, sections: sections)
                filteredEmpty(shown.isEmpty)
                rows(shown, id: \.id, sections: letter == nil ? sections : []) { artistRow($0) }
            }
        case .playlists:
            let playlists = catalog.playlists()
            if playlists.isEmpty { empty } else {
                let shown = LetterFilteredList.shown(playlists, letter: letter, sections: sections)
                filteredEmpty(shown.isEmpty)
                rows(shown, id: \.id, sections: letter == nil ? sections : []) { playlistRow($0) }
            }
        case .songs:
            let songs = catalog.songs()
            if songs.isEmpty {
                empty
            } else {
                // The songs keep their place in the whole list: a row plays the list from that song.
                let shown = LetterFilteredList.shown(Array(songs.enumerated()), letter: letter, sections: sections)
                filteredEmpty(shown.isEmpty)
                rows(shown, id: \.element.id, sections: letter == nil ? sections : []) { index, song in
                    songRow(song, index: index, in: songs)
                }
            }
        case .genres:
            let sections = GenreGroups.grouped(catalog.genres(), preferences: model.preferences.genres)
            if sections.isEmpty { empty } else { GenreGroupRows(sections: sections) }
        }
    }

    /// The noun for the shown kind's filter ("albums") and how many of it the letter shows (D696).
    private var filterNoun: String { kind.rawValue.lowercased() }
    private var shownCount: Int? {
        guard let catalog, let letter else { return nil }
        let sections = index(albums: kind == .albums ? model.downloadedAlbums(in: catalog, completeOnly: completeOnly) : nil).sections
        return sections.filter { $0.key == letter }.reduce(0) { $0 + $1.range.count }
    }

    /// A letter with nothing under it says so, with Show all (D696).
    @ViewBuilder private func filteredEmpty(_ none: Bool) -> some View {
        if let letter, none {
            LetterFilterPlaceholder(kind: .empty, letter: letter, noun: filterNoun) { self.letter = nil }
        }
    }

    /// The shown kind's names in list order, and their rows' ids, for the letter index.
    private func index(albums: [Album]?) -> (sections: [LetterIndex.Section], ids: [String]) {
        guard let catalog else { return ([], []) }
        let rows: [(name: String, id: String)] = switch kind {
        case .albums: (albums ?? []).map { ($0.name, $0.id) }
        case .artists: catalog.artists().map { ($0.name, $0.id) }
        case .playlists: catalog.playlists().map { ($0.name, $0.id) }
        case .songs: catalog.songs().map { ($0.title, $0.id) }
        case .genres: GenreGroups.grouped(catalog.genres(), preferences: model.preferences.genres).map { ($0.group.name, $0.group.id) }
        }
        return (LetterIndex.sections(rows) { $0.name }, rows.map(\.id))
    }

    private var empty: some View {
        ContentUnavailableView("Nothing downloaded yet", systemImage: "arrow.down.circle",
                               description: Text("Albums and playlists you download play here without a connection."))
            .accessibilityIdentifier("downloads-empty")
    }

    /// Round 30 C (D412): Downloads › Albums' switch (copy: plan §5.5).
    private var completeOnlyToggle: some View {
        Toggle(DownloadsFilterCopy.completeOnly, isOn: $completeOnly)
            .font(.body)
            .frame(minHeight: 44)
            .padding(.horizontal, Tokens.Spacing.largeTitleMargin)
            .accessibilityHint(DownloadsFilterCopy.completeOnlyHint)
            .accessibilityIdentifier("downloads-complete-only")
    }

    /// Round 30 C (D412): the switch is on and no album is complete yet.
    private var noneComplete: some View {
        ContentUnavailableView(DownloadsFilterCopy.noneComplete, systemImage: "square.stack",
                               description: Text(DownloadsFilterCopy.noneCompleteDetail))
            .accessibilityIdentifier("downloads-none-complete")
    }

    private func rows<Item, ID: Hashable, Row: View>(_ items: [Item], id: KeyPath<Item, ID>,
                                                     sections: [LetterIndex.Section],
                                                     @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            LetterSectionedRows(items: items, sections: sections, id: id, pinned: true) { item in
                row(item).id(item[keyPath: id])
                Divider().overlay(themed.palette.sepColor).padding(.leading, 76)
            }
        }
    }

    private func artistRow(_ artist: Artist) -> some View {
        NavigationLink(value: Route.artist(id: artist.id)) {
            HStack(spacing: Tokens.Spacing.m) {
                Circle().fill(themed.palette.surfaceColor).frame(width: 48, height: 48)
                    .overlay { Image(systemName: "person.fill").foregroundStyle(themed.palette.ink2Color) }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(artist.name).font(.body)
                    HStack(spacing: 4) {
                        Text(artist.albumCount == 1 ? "1 album" : "\(artist.albumCount) albums")
                            .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                        DownloadMarkView(model.downloadIndex.listMark(artist: artist))   // P1
                    }
                }
                Spacer()
            }
            .padding(.horizontal, Tokens.Spacing.margin)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .foregroundStyle(themed.palette.inkColor)
        .collectionMenu(.downloadedArtist(artist.id), coverArtId: nil)   // R12
        .collectionSwipeActions(.downloadedArtist(artist.id), in: .stack)   // R12
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        NavigationLink(value: Route.downloadedPlaylist(id: playlist.id)) {
            HStack(spacing: Tokens.Spacing.m) {
                Artwork(playlist.coverArtId, side: 48) { SleeveArt(image: $0, side: 48) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name).font(.body).lineLimit(2)
                    HStack(spacing: 4) {
                        Text(playlist.songCount == 1 ? "1 song" : "\(playlist.songCount) songs")
                            .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                        DownloadMarkView(model.downloadIndex.mark(playlistId: playlist.id))   // P1
                    }
                }
                Spacer()
            }
            .padding(.horizontal, Tokens.Spacing.margin)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .foregroundStyle(themed.palette.inkColor)
        .collectionMenu(.downloadedPlaylist(playlist.id), coverArtId: playlist.coverArtId)   // R12, P4
        .collectionSwipeActions(.downloadedPlaylist(playlist.id), in: .stack)   // R12
    }

    private func songRow(_ song: Song, index: Int, in songs: [Song]) -> some View {
        Button { model.play(songs, startAt: index) } label: {
            Artwork(song.coverArtId, side: 48) { SongRow(song: song, state: .library, artwork: $0) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("downloads-song-\(index)")
        .contextMenu {
            SongQueueMenuItems(song: song)
            SongDownloadMenuItem(song: song, removing: $removing)
        }
        // R12: Remove download keeps its trailing place, never on a full swipe; it asks first.
        .songSwipeActions(song, in: .stack,
                          destructive: RowDestructiveAction(title: "Remove download", symbol: "trash") { removing = song })
    }
}
