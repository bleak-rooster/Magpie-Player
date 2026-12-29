import DesignSystem
import MagpieCore
import Search
import SwiftUI

/// All artists, A–Z in Navidrome's order (its default articles dropped: "The Midnight Cartographers" under M), with
/// the A–Z bar (P2; round 11 R2: the custom bar, so the letter bubble shows here too). Round 11 R11: album artists
/// only, or every artist, from the toolbar's filter menu (the same preference as Settings › Library).
/// Round 24 (owner, 2026-11-08): a "Search artists" field at the top (D224), and a header per letter past 25 artists
/// (D225).
/// Round 28 O3 (owner, 2026-11-15; D340): offline, the artists on the phone (album artists only, or every artist, as
/// the filter says), with the A–Z bar and headers; nothing on the phone says "Nothing downloaded yet".
/// Round 47 A2 (owner, 2026-12-29; D722, D725): a letter jumps to its header in the whole list and checks it landed;
/// names in other alphabets have their own header and mark after Z. Nothing is filtered.
struct ArtistsListView: View {
    @Environment(AppModel.self) private var model
    @State private var artists: Loadable<[Artist]> = .loading
    @State private var sections: [LetterIndex.Section] = []
    /// The "Album artists only" value (round 28 O3: and the offline key) the list was read for: coming back to the list
    /// doesn't read it again (M1).
    @State private var loadedFor: String?
    /// Round 24 (D224): the list's own search, artists only.
    @State private var search: SearchModel?
    /// Round 28 O3 fix round 1 (design H3): offline, nothing at all is on the phone.
    @State private var phoneEmpty = false
    private let themed = Themed()

    var body: some View {
        let albumArtistsOnly = model.preferences.layout.albumArtistsOnly
        let list = artists.value ?? []
        List {
            LoadableView(state: artists, retry: load) { artists in
                LetterSectionedRows(items: artists, sections: sections, id: \.id) { artist in row(artist) }
            }
            .listRowSeparatorTint(themed.palette.sepColor)
        }
        .listStyle(.plain)
        .letterIndex(sections: sections) { list[$0].id }
        // Round 28 O3 (D340): offline with nothing on the phone, today's Home copy.
        // Fix round 1 (design H3): with songs on the phone, the list is empty only through "Album artists only".
        .overlay {
            if model.isOffline, artists.value?.isEmpty == true {
                let empty = OfflineLists.empty(.albumArtists, phoneEmpty: phoneEmpty)
                NothingDownloadedView(title: empty.title, detail: empty.detail)
            }
        }
        // Fix round 1 (M4): no field over an empty or failed list.
        .kindSearch(.artists, search, available: artists.value?.isEmpty == false)
        .task { if search == nil { search = model.kindSearchModel(.artists) } }
        .navigationTitle("Artists")
        .navigationBarTitleDisplayMode(.inline)   // the field sits where a large title would
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Album artists only", isOn: Binding(
                        get: { model.preferences.layout.albumArtistsOnly },
                        set: { on in model.updatePreferences { $0.layout.albumArtistsOnly = on } }))
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                }
                .accessibilityLabel("Filter")
                .accessibilityValue(albumArtistsOnly ? "Album artists only" : "All artists")
                .accessibilityIdentifier("artists-filter")
            }
        }
        .magpieScreen()
        // Again when "Album artists only" changes (here or in Settings). Round 28 O3 (D340): and offline or back online,
        // and offline when what's on the phone changes.
        .task(id: "\(albumArtistsOnly)|\(model.offlinePageKey)") {
            let key = "\(albumArtistsOnly)|\(model.offlinePageKey)"
            guard loadedFor != key || artists.value == nil else { return }
            loadedFor = key
            await load()
        }
    }

    private func row(_ artist: Artist) -> some View {
        NavigationLink(value: Route.artist(id: artist.id)) {
            HStack(spacing: Tokens.Spacing.m) {
                Artwork(artist.coverArtId, side: 44) { image in
                    SleeveArt(image: image, side: 44).clipShape(Circle())
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(artist.name).font(.body)
                    HStack(spacing: 4) {
                        Text(artist.albumCount == 1 ? "1 album" : "\(artist.albumCount) albums")
                            .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                        DownloadMarkView(model.downloadIndex.listMark(artist: artist))   // P1
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .artistMenu(artist)   // R12 Play next · Add to queue, R7 Favourite, P4 Reload artwork
        .collectionSwipeActions(.artist(artist.id), in: .list)   // R12
        .listRowBackground(Color.clear)
        .id(artist.id)
    }

    private func load() async {
        do {
            // Round 28 O3 (D340): offline, the artists on the phone (the same filter), nothing asked of the server.
            let read = model.isOffline
                ? await OfflineLists.artists(model, albumArtistsOnly: model.preferences.layout.albumArtistsOnly)
                : try await model.libraryArtists()
            if model.isOffline { phoneEmpty = await OfflineLists.phoneEmpty(model) }
            let sorted = Self.sorted(read)
            sections = LetterIndex.sections(sorted, ignoringArticles: LetterIndex.navidromeArticles, splitPastZ: true,
                                            name: \.name)
            artists = .loaded(sorted)
        } catch {
            if artists.value == nil { artists = .failed(BrowseErrorCopy.message(for: error)) }
        }
    }

    /// By name without a leading article, as Navidrome sorts them, so each letter is one run.
    nonisolated static func sorted(_ artists: [Artist]) -> [Artist] {
        let articles = LetterIndex.navidromeArticles
        return artists.map { (String(LetterIndex.sortName($0.name, ignoringArticles: articles)), $0) }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            .map(\.1)
    }
}

/// All albums, A–Z, a page at a time, with the letter index (P2). Round 24 (owner, 2026-11-08): a "Search albums" field
/// at the top (D224), and a header per held letter run past 25 albums (D225).
/// Round 28 O3 (owner, 2026-11-15; D340): offline, the albums on the phone (`OfflineAlbumsList`), nothing asked of the
/// server.
/// Round 47 A2 (owner, 2026-12-29; D721, D725, D726, D728): the whole list as one `LetterWindow` (Navidrome's order, its
/// articles dropped): a letter opens the window a page before its first album (fix round 1, D721's fallback) with its
/// header at the top; "Loading earlier albums…" above the grid reads the page before when scrolled to (the tile that was
/// first is put back at the top only when the grid is at its top and still); scrolling down reads on; "Loading B…" over
/// the grid while a far letter is read, its failure with Try again. "Show earlier albums" and the letter filter are gone.
struct AlbumsListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var window: LetterWindow<Album>?
    /// Round 24 (D224): the list's own search, albums only.
    @State private var search: SearchModel?
    /// Round 47 A2 (D726): the letter of the last jump, for its Try again.
    @State private var lastLetter: String?
    /// A2 fix round 1 (I1, M3): at the top, still, and moved by hand.
    @State private var scroll = LetterScrollState()

    var body: some View {
        if model.isOffline { OfflineAlbumsList() } else { online }
    }

    private var online: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let window {
                    if window.items.isEmpty {
                        if window.phase == .failed {
                            LoadableView(state: Loadable<Void>.failed(BrowseErrorCopy.message(for: window.failure ?? URLError(.unknown))),
                                         retry: { await window.load() }) { _ in EmptyView() }
                        } else if window.phase != .loaded {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                        }
                    } else {
                        albums(window, proxy: proxy)
                    }
                }
            }
            .readsAtItsEdges(window, scroll: scroll)   // D721, D728: the page before at the top, the page after at the bottom
            .letterIndex(available: window?.availableLetters ?? [], hidden: window?.items.isEmpty != false) { letter in
                lastLetter = letter
                window?.jump(to: letter)
            }
            .overlay(alignment: .top) {
                LetterJumpStatus(jumping: window?.jumping, failure: window?.jumpFailure, failedLetter: lastLetter) {
                    window?.jump(to: $0)
                }
            }
            // A2 fix round 1 (M3): moving the grid by hand puts a failed letter's line away.
            .onChange(of: scroll.handScrolls) { if window?.jumping == nil { lastLetter = nil } }
        }
        .kindSearch(.albums, search, available: window?.items.isEmpty == false)   // fix round 1 (M4)
        .navigationTitle("Albums")
        .navigationBarTitleDisplayMode(.inline)   // the field sits where a large title would
        .toolbar {
            // Round 27 H (owner, 2026-11-14): smaller or larger covers, the same setting as Settings › Home & Library
            // (D296). The label says what a tap does.
            // Fix round 1 (design H1, L1): hidden at accessibility sizes, where covers stay large (no dead control); a
            // Label, so Large Content Viewer and Voice Control get its name; VoiceOver hears the new size.
            if Self.showsCoverToggle(accessibility: typeSize.isAccessibilitySize) {
                ToolbarItem(placement: .topBarTrailing) {
                    let covers = model.preferences.layout.albumCovers
                    Button {
                        Self.toggleCovers(model)
                        AccessibilityNotification.Announcement(
                            AlbumCoversCopy.announcement(model.preferences.layout.albumCovers)).post()
                    } label: {
                        Label(AlbumCoversCopy.toolbarLabel(covers), systemImage: AlbumCoversCopy.toolbarSymbol(covers))
                            .labelStyle(.iconOnly)
                            .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                    }
                    .accessibilityIdentifier("albums-cover-size")
                }
            }
        }
        .magpieScreen()
        // Round 44 L1 fix round 1 (M1): leaving stops a jump's read and the seeks; coming back picks them up again. The
        // list stays where it was (Round 47 A2: SwiftUI's own state; nothing is restored by letter).
        .onDisappear { window?.suspend() }
        .onAppear { window?.resume() }
        .task {
            if search == nil { search = model.kindSearchModel(.albums) }
            if window == nil { window = model.albumsLetterWindow() }
            // The first page; then every letter's start is looked for in the background (D697).
            if window?.phase == .idle { await window?.load() }
        }
    }

    /// The held albums: a failed read above or below says so with Try again (controller ruling, round 47); the scroll
    /// view's edges read the pages before and after (`readsAtItsEdges`).
    @ViewBuilder private func albums(_ window: LetterWindow<Album>, proxy: ScrollViewProxy) -> some View {
        if let failure = window.earlierFailure {
            LetterEdgeFailure(failure: failure, identifier: "albums-earlier-error") { window.retryEarlier(letterOf: \.name) }
                .padding(.top, Tokens.Spacing.s)
        } else if !window.atStart {
            LetterEarlierRow(noun: "albums", identifier: "albums-earlier")   // fix round 1 (D721's fallback)
        }
        AlbumLetterGrid(albums: window.items, sections: window.sections, base: window.windowStart,
                        landing: window.landing, prepended: window.prepended, scroll: scroll, proxy: proxy)
            .padding(.vertical, Tokens.Spacing.l)
        if let failure = window.moreFailure {
            LetterEdgeFailure(failure: failure, identifier: "albums-more-error") { Task { await window.loadMore() } }
                .padding(.bottom, Tokens.Spacing.xxl)
        } else if window.loadingMore {
            ProgressView().padding(.bottom, Tokens.Spacing.xxl)
        }
    }

    /// Fix round 1 (design H1): the toolbar button only where the choice changes the grid.
    static func showsCoverToggle(accessibility: Bool) -> Bool { !accessibility }

    /// Round 27 H (D296): the toolbar's tap, Large to Small and back.
    static func toggleCovers(_ model: AppModel) {
        model.updatePreferences { $0.layout.albumCovers = $0.layout.albumCovers == .large ? .small : .large }
    }

}

/// Albums as tiles in columns, A–Z: one grid, and (D225: more than 25 and the A–Z bar on screen) a pinned header per
/// letter run in it (fix round 1, I1: one `LazyVGrid` with sections, one width, so a jump reaches any loaded run). Tiles
/// keep their place in the list held ("album-N"). It takes a paged window's landings itself, since it knows whether
/// headers show and how many tiles a row holds: a jump lands on the letter's header, never under it (I2), and is checked
/// (Round 47 A2, D722: each run's first tile reports where it is). `base`: the server offset of the first tile (a paged
/// window's start), so headers keep their names when tiles are read above them.
struct AlbumLetterGrid: View {
    let albums: [Album]
    let sections: [LetterIndex.Section]
    var base = 0
    /// Round 47 A2 (D721): a paged window's landing row, scrolled to the top.
    var landing: LetterWindow<Album>.Landing?
    /// Round 47 A2 (D728): albums read above a paged window: the tile that was first stays at the top.
    var prepended: LetterWindow<Album>.Prepend?
    /// A2 fix round 1 (D728): whether the paged grid is at its top and still (a put-back never overrides the listener).
    var scroll: LetterScrollState?
    var proxy: ScrollViewProxy?
    @Environment(AppModel.self) private var model
    @Environment(\.letterIndexShown) private var barShown
    @Environment(\.letterLanding) private var landingCheck
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 350

    /// Round 27 H (D296): the one album covers setting, as every `AlbumGrid`; the letter jump's row length follows it.
    private var size: AlbumCoverSize { model.preferences.layout.albumCovers }
    private var small: Bool { AlbumGrid.usesSmallTiles(size, accessibility: typeSize.isAccessibilitySize) }
    private var columns: Int { AlbumGrid.columnCount(width: width, accessibility: typeSize.isAccessibilitySize, size: size) }
    private var tileWidth: CGFloat { AlbumGrid.tileWidth(width: width, columns: columns, size: size) }

    var body: some View {
        let runs = LetterSectionHeader.runs(sections, itemCount: albums.count, barShown: barShown)
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: Tokens.Spacing.l, alignment: .top),
                                 count: columns),
                  alignment: .leading, spacing: small ? Tokens.Spacing.l : Tokens.Spacing.xl,
                  pinnedViews: [.sectionHeaders]) {
            if runs.isEmpty {
                tiles(albums.indices, runs: [])
            } else {
                // Keyed by server offset, so a run keeps its identity when albums are read above it.
                ForEach(runs.map { (offset: base + $0.range.lowerBound, run: $0) }, id: \.offset) { item in
                    Section {
                        tiles(item.run.range, runs: runs)
                    } header: {
                        // The grid sits on the page's margins; its header bar runs edge to edge.
                        LetterSectionHeader(run: item.run, pinned: true, base: base)
                            .padding(.horizontal, -Tokens.Spacing.largeTitleMargin)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(.horizontal, Tokens.Spacing.largeTitleMargin)
        .onChange(of: landing) { _, landed in
            guard let landed else { return }
            land(on: landed.id, runs: runs)
        }
        .onChange(of: prepended) { _, prepended in
            guard let prepended, prepended.count > 0, scroll?.nearTop == true, scroll?.still == true else { return }
            land(on: prepended.anchorId, runs: runs)
        }
    }

    /// Round 47 A2 (D722, D728): puts the album `id` at the top: its header when the tile starts its run, else the row
    /// before it (the header pins over it); checked until it lands.
    private func land(on id: String, runs: [LetterIndex.Section]) {
        guard let proxy, let index = albums.firstIndex(where: { $0.id == id }) else { return }
        switch LetterSectionHeader.scrollTarget(index: index, runs: runs, rowLength: columns, base: base) {
        case .header(let header): landingCheck?.land(on: header, header: header, via: id, proxy: proxy)
        case .item(let i): landingCheck?.land(on: albums[i].id, header: nil, proxy: proxy)
        }
    }

    private func tiles(_ indices: Range<Int>, runs: [LetterIndex.Section]) -> some View {
        ForEach(Array(zip(indices, albums[indices])), id: \.1.id) { index, album in
            NavigationLink(value: Route.album(id: album.id)) {
                AlbumGridTile(album: album, subtitle: album.artist, width: tileWidth, small: small)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("album-\(index)")
            .id(album.id)
            .letterRunFirstRow(LetterSectionHeader.firstRowHeader(index: index, runs: runs, base: base))
        }
    }
}

/// All playlists, A–Z, with the A–Z bar (P2; round 11 R2: the custom bar, so the letter bubble shows here too).
/// Round 11 R8: "+" makes a new playlist (a name, then `createPlaylist`); the list reads again after any change.
/// Round 22 R22P (owner, 2026-11-06): All or Yours above the list, remembered per account (D179, D180).
/// Round 24 (owner, 2026-11-08): in All, who made each playlist under its name and what All covers at the end (D223); a
/// header per letter past 25 playlists (D225).
/// Round 28 O3 (owner, 2026-11-15; D340): offline, the playlists on the phone (downloaded, and per Q3 the ones read
/// online since this build that hold a download), with no "+"; nothing on the phone says "Nothing downloaded yet".
struct PlaylistsListView: View {
    @Environment(AppModel.self) private var model
    /// Every playlist but Discover's, A–Z; `show` picks what is listed from it.
    @State private var playlists: Loadable<[Playlist]> = .loading
    @State private var show: PlaylistShow = .all
    @State private var sections: [LetterIndex.Section] = []
    @State private var naming = false
    @State private var newName = ""
    @State private var createError: String?
    /// The playlists revision (round 28 O3: and the offline key) the list was read for (M1).
    @State private var loadedRevision: String?
    /// Round 28 O3 fix round 1 (design H3): offline, nothing at all is on the phone (the empty list says so).
    @State private var phoneEmpty = false
    private let themed = Themed()

    var body: some View {
        let everyShown = playlists.value.map(listed) ?? []
        List {
                LoadableView(state: playlists, retry: load) { playlists in
                    let shown = everyShown
                    LetterSectionedRows(items: shown, sections: sections, id: \.id) { playlist in row(playlist) }
                    // Round 24 (D223): what All is: everything this account may see (Navidrome's own rule).
                    if let footer = show.footer(offline: model.isOffline), !shown.isEmpty {   // round 28 O3 fix round 1
                        Section {
                            Text(footer)
                                .font(.footnote)
                                .foregroundStyle(themed.palette.ink2Color)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .accessibilityIdentifier("playlist-show-footer")
                        }
                    }
                }
                .listRowSeparatorTint(themed.palette.sepColor)
        }
        .listStyle(.plain)
        // Round 47 A2 (D722, D725): a letter jumps to its header in the whole list.
        .letterIndex(sections: sections) { everyShown[$0].id }
        // Over the list, not a row in it, so no separators frame it (H3 M8). An empty Yours says so (D179).
        // Round 28 O3 (D340; fix round 1, design H3): offline, "Nothing downloaded yet" only with nothing on the phone;
        // otherwise what this list lacks (Yours with only others' playlists here says so too).
        .overlay {
            if let all = playlists.value, listed(all).isEmpty {
                if model.isOffline, all.isEmpty {
                    let empty = OfflineLists.empty(.playlists, phoneEmpty: phoneEmpty)
                    NothingDownloadedView(title: empty.title, detail: empty.detail)
                } else {
                    ContentUnavailableView(show.emptyTitle(offline: model.isOffline), systemImage: "music.note.list")
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { showPicker }
        .onAppear { show = model.playlistShow }
        .onChange(of: show) {
            model.playlistShow = show
            if let all = playlists.value { sections = LetterIndex.sections(listed(all), splitPastZ: true, name: \.name) }
        }
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)   // as with rows; an empty list would otherwise show a large title
        .toolbar {
            // Round 28 O3 (D345): offline a new playlist can't be made, so "+" hides rather than sitting greyed.
            if !model.isOffline {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newName = ""
                        naming = true
                    } label: {
                        Image(systemName: "plus").frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                    }
                    .accessibilityLabel("New playlist")
                    .accessibilityIdentifier("new-playlist")
                }
            }
        }
        .alert(PlaylistCopy.newPlaylistTitle, isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create") {
                Task {
                    do { try await model.createPlaylist(named: newName, songIds: []) } catch {
                        createError = PlaylistEditError.message(for: error)
                    }
                }
            }
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't make the playlist", isPresented: Binding(get: { createError != nil },
                                                                 set: { if !$0 { createError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(createError ?? "")
        }
        .magpieScreen()
        // Round 28 O3 (D340): and offline or back online, and offline when what's on the phone changes.
        .task(id: "\(model.libraryEdits.playlistsRevision)|\(model.offlinePageKey)") {
            // Once per change, not each time the list comes back into view (M1).
            let key = "\(model.libraryEdits.playlistsRevision)|\(model.offlinePageKey)"
            guard loadedRevision != key || playlists.value == nil else { return }
            loadedRevision = key
            await load()
        }
    }

    /// All / Yours (D179): text in each segment, read by VoiceOver as "Show playlists", 44 pt high at least.
    private var showPicker: some View {
        Picker("Show playlists", selection: $show) {
            ForEach(PlaylistShow.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(minHeight: Tokens.minHitSize)
        .padding(.horizontal, Tokens.Spacing.l)
        .padding(.vertical, Tokens.Spacing.s)
        .background(.bar)   // the rows scroll under it
        .accessibilityIdentifier("playlist-show")
    }

    /// What `show` lists of `all` (Yours: Save to playlist's owner rule, D101). Round 29 C (D366): and the user's own
    /// Aurral playlists while Settings › Aurral › Aurral playlists is In Playlists.
    private func listed(_ all: [Playlist]) -> [Playlist] { model.shownPlaylists(all, show) }

    /// Round 28 O3 fix round 1 (review I3): offline too, every row's long press and swipes queue its songs on the phone.
    private func row(_ playlist: Playlist) -> some View {
        NavigationLink(value: Route.playlist(id: playlist.id)) {
            HStack(spacing: Tokens.Spacing.m) {
                Artwork(playlist.coverArtId, side: 56) { SleeveArt(image: $0, side: 56) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name).font(.body)
                    // Round 24 (D223): who made it, in All only; nothing for your own or an unknown owner.
                    if show == .all { OwnerCaption(owner: playlist.owner, signedInUser: model.session?.username) }
                    HStack(spacing: 4) {
                        Text(playlist.songCount == 1 ? "1 song" : "\(playlist.songCount) songs")
                            .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                        DownloadMarkView(model.downloadIndex.mark(playlistId: playlist.id))   // P1
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .collectionMenu(.playlist(playlist.id), coverArtId: playlist.coverArtId)   // R12, P4
        .collectionSwipeActions(.playlist(playlist.id), in: .list)   // R12
        .listRowBackground(Color.clear)
        .id(playlist.id)
    }

    private func load() async {
        do {
            // A–Z for the letter index (P2); Discover's are under Discover (Y6). Round 28 O3 (D340): offline, the
            // playlists on the phone (downloaded, and recorded per Q3; Discover's kept out, D185).
            let sorted: [Playlist]
            if model.isOffline {
                sorted = await OfflineLists.playlists(model)
                phoneEmpty = await OfflineLists.phoneEmpty(model)
            } else {
                sorted = try await model.libraryPlaylists()
            }
            sections = LetterIndex.sections(listed(sorted), splitPastZ: true, name: \.name)
            playlists = .loaded(sorted)
        } catch {
            if playlists.value == nil { playlists = .failed(BrowseErrorCopy.message(for: error)) }
        }
    }
}

/// Round 28 O3 (owner, 2026-11-15, item 1: "In offline mode, only downloaded songs are visible within albums, artists,
/// songs, etc."; D340): what Library's lists show offline, read from the phone's catalogue (O2), never the server.
enum OfflineLists {
    /// Playlists: the downloaded ones and (Q3) the recorded ones holding a download, A–Z; flows and Discover's shared
    /// playlists stay out (D185: Discover lists them). Round 29 C (D367): unless Settings › Aurral › Aurral playlists
    /// moves them here (`offlinePlaylistsShown`).
    static func playlists(_ model: AppModel) async -> [Playlist] { await model.offlinePlaylistsShown() }

    /// The albums on the phone, A–Z.
    static func albums(_ model: AppModel) async -> [Album] { await model.offlineCatalog.albums() }

    /// The downloaded songs, A–Z by title (cached songs never, per Q2).
    static func songs(_ model: AppModel) async -> [Song] { await model.offlineCatalog.songs() }

    /// The artists on the phone; with "Album artists only" (R11) those with an album on the phone they are the album
    /// artist of (worked out off the main actor).
    static func artists(_ model: AppModel, albumArtistsOnly: Bool) async -> [Artist] {
        let catalog = await model.offlineCatalog
        let all = catalog.artists()
        guard albumArtistsOnly else { return all }
        return await Task.detached { all.filter { catalog.artistPage(id: $0.id)?.albums.isEmpty == false } }.value
    }

    /// Fix round 1 (design H3): nothing at all downloaded.
    static func phoneEmpty(_ model: AppModel) async -> Bool { await model.offlineCatalog.songs().isEmpty }

    /// Fix round 1 (design H3): the lists that can be empty with songs on the phone.
    enum Kind { case playlists, flows, albumArtists }

    /// What an empty offline list says: "Nothing downloaded yet" only when nothing is; otherwise what this list lacks.
    static func empty(_ kind: Kind, phoneEmpty: Bool) -> (title: String, detail: String?) {
        if phoneEmpty { return (OfflinePageCopy.nothingDownloaded, OfflinePageCopy.nothingDownloadedDetail) }
        switch kind {
        case .playlists: return ("No playlists on \(DeviceCopy.thisPhone)", "Download a playlist and it plays here without a connection.")
        case .flows: return ("No flows on \(DeviceCopy.thisPhone)", nil)
        case .albumArtists: return ("No album artists on \(DeviceCopy.thisPhone). Turn off Album artists only to see everyone.", nil)
        }
    }
}

/// Round 28 O3 (D340): Library › Albums offline: the albums on the phone as the same lettered grid (A–Z bar, headers past
/// 25, D225), each opening its phone page; nothing on the phone says "Nothing downloaded yet".
struct OfflineAlbumsList: View {
    @Environment(AppModel.self) private var model
    @State private var albums: [Album]?
    @State private var search: SearchModel?
    @State private var sections: [LetterIndex.Section] = []

    var body: some View {
        let list = albums ?? []
        ScrollView {
            if !list.isEmpty {
                AlbumLetterGrid(albums: list, sections: sections)
                    .padding(.vertical, Tokens.Spacing.l)
            }
        }
        // Round 47 A2 (D722, D725): a letter jumps to its header in the whole grid.
        .letterIndex(sections: sections) { list[$0].id }
        .overlay {
            if albums == nil { ProgressView() } else if albums?.isEmpty == true { NothingDownloadedView() }
        }
        // Fix round 1 (design M6): "Search albums" offline too (it searches the phone, KindSearchField).
        .kindSearch(.albums, search, available: albums?.isEmpty == false)
        .navigationTitle("Albums")
        .navigationBarTitleDisplayMode(.inline)
        .magpieScreen()
        .task { if search == nil { search = model.kindSearchModel(.albums) } }
        .task(id: model.offlinePageKey) {
            let read = await OfflineLists.albums(model)
            sections = LetterIndex.sections(read, splitPastZ: true, name: \.name)
            albums = read
        }
    }
}

/// Round 28 O3 (D340): Library › Songs offline: the downloaded songs A–Z with the A–Z bar and pinned headers (D225); a
/// row plays the list from that song; Remove download asks first. Nothing on the phone says "Nothing downloaded yet".
struct OfflineSongsList: View {
    @Environment(AppModel.self) private var model
    @State private var songs: [Song]?
    @State private var sections: [LetterIndex.Section] = []
    @State private var removing: Song?
    @State private var search: SearchModel?
    private let themed = Themed()

    var body: some View {
        // A row plays the list from that song.
        let numbered = songs.map { Array($0.enumerated()) } ?? []
        ScrollView {
            if let songs, !songs.isEmpty {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    LetterSectionedRows(items: numbered, sections: sections, id: \.element.id, pinned: true) { index, song in
                        row(song, index: index, in: songs).id(song.id)
                        Divider().overlay(themed.palette.sepColor).padding(.leading, 76)
                    }
                }
            }
        }
        // Round 47 A2 (D722, D725): a letter jumps to its header in the whole list.
        .letterIndex(sections: sections) { numbered[$0].element.id }
        .overlay {
            if songs == nil { ProgressView() } else if songs?.isEmpty == true { NothingDownloadedView() }
        }
        // Fix round 1 (design M6): "Search songs" offline too (it searches the phone, KindSearchField).
        .kindSearch(.songs, search, available: songs?.isEmpty == false)
        .task { if search == nil { search = model.kindSearchModel(.songs) } }
        .navigationTitle("Songs")
        .navigationBarTitleDisplayMode(.inline)
        .magpieScreen()
        .songRemovalDialog($removing)
        .task(id: model.offlinePageKey) {
            let read = await OfflineLists.songs(model)
            sections = LetterIndex.sections(read, splitPastZ: true, name: \.title)
            songs = read
        }
    }

    private func row(_ song: Song, index: Int, in songs: [Song]) -> some View {
        Button { model.play(songs, startAt: index) } label: {
            Artwork(song.coverArtId, side: 48) { SongRow(song: song, state: .library, artwork: $0) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("offline-song-\(index)")
        .contextMenu {
            SongQueueMenuItems(song: song)
            SongDownloadMenuItem(song: song, removing: $removing)
        }
        .songSwipeActions(song, in: .stack,
                          destructive: RowDestructiveAction(title: SongDownloadMenuItem.removeTitle, symbol: "trash") {
                              removing = song
                          })
    }
}
