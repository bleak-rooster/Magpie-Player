import DesignSystem
import MagpieCore
import Search
import SwiftUI

/// Home (spec §3, Task 20): the "Finish setting up" card pinned on top, then the owner's sections in the owner's order
/// (Settings › Home & Library › Home, or Edit Home at the bottom). Made for you shows only with a listening-history
/// token (Task 7.1c) and fills in after the library's shelves. Empty sections are left out.
/// Round 14 A6 (Spotify-style): the greeting, the filter chips and the quick grid lead by default; each
/// shelf has its own card size and count, and the provided sections (Recommended, Trending…) come from
/// `HomeAurralShelves`.
/// Round 28 O3 (owner, 2026-11-15; D340, amends Task 14's Downloaded only): offline, the notice as a top inset (so
/// shelves never jump under a finger when it comes or goes), then the quick grid's tiles that open on the phone, Recently
/// downloaded, Your flows (flows on the phone) and Playlists (on the phone). Pull to refresh tries the library again.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var editsHome = false
    /// Round 36 F1 (D562): the card's sheets live here, not on the card, so finishing the last step (which removes the
    /// card) doesn't pull Settings away before its "All set".
    @State private var finishConnect = false
    @State private var finishSettings = false
    /// The chip picked (not saved: Home opens on All).
    @State private var filter: HomeFilter = .all
    /// Round 28 O3 (D340): offline, the quick grid's tiles that open on the phone; nil online.
    @State private var quickOnPhone: Set<String>?
    private let themed = Themed()

    private var key: HomeLoad.Key {
        .make(sections: model.homeSections, offline: model.isOffline, onPhone: model.downloads?.localFiles.count,
              genres: model.preferences.genres)
    }

    var body: some View {
        ScrollView {
            content
        }
        // Round 28 O3 (O1's design M4, D329): the notice above the scroll view, never a row in it.
        .safeAreaInset(edge: .top, spacing: 0) { OfflineNoticeInset() }
        .refreshable {
            model.reshuffleHomeFlows()   // Round 30 D (D414, Q6): with Random, Your flows in a new order
            // Round 28 O3 fix round 1 (design M5): offline by itself it tries the library; in Offline mode it reads the
            // phone again and says Offline mode is on.
            if await OfflineRefresh.run(model, reread: { await model.homeFeed.refresh(key) }) { return }
            async let made: Void = model.refreshMadeForYou()
            await model.homeFeed.refresh(key)
            await made
        }
        .magpieLargeTitle("Home")
        // Round 13 Z2 (item 13): the layout editor from the top of Home too, as a sheet; changes apply at once.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LayoutEditButton(title: "Edit Home") { editsHome = true }
                    .accessibilityIdentifier("home-edit-toolbar")
            }
        }
        // H3 M7: a solid bar in the page colour once scrolled, so covers don't show through under the title and
        // the status bar.
        .toolbarBackground(themed.palette.bgColor, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        // Final fix 2 H3-M7: the bar's soft scroll-edge blur still let covers show behind the large title; a hard
        // edge keeps the title on the page colour.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .magpieScreen()
        // Reads what a change needs: a section turned on or one that failed, offline or back online (everything
        // again), a song that landed on or left the phone (Downloaded), the genre preferences (Genres). A reorder or a
        // section turned off reads nothing.
        // P5: Home's feed (saved shelves at once, retries by itself) does the reading; see `HomeFeed`. Foreground and
        // background reach it from `AppModel.isForeground`, sign-out and another account from the session.
        .task(id: key) { await model.homeFeed.show(key) }
        .onChange(of: model.serverAnsweredGeneration) { model.homeFeed.reconnected() }
        .onChange(of: model.network.status.isConnected) { _, connected in if connected { model.homeFeed.reconnected() } }
        // Its own task, so the library's shelves never wait for it. Read once (Refresh reads again), and again
        // whenever the token is saved, replaced or removed (which also clears the shelf).
        .task(id: model.listenBrainzTokenGeneration) {
            if model.madeForYouShelf.isEmpty, !model.isOffline { await model.refreshMadeForYou() }
        }
        // Round 28 O3 (D340): offline, which of the quick grid's tiles open on the phone (again as songs come and go).
        // Fix round 1 (review M4): and again as plays are noted (a tile played offline joins at once).
        .task(id: Self.quickKey(pageKey: model.offlinePageKey, plays: model.homeFeed.recentPlays.map(\.id))) {
            quickOnPhone = await model.offlineQuickIds()
        }
        .sheet(isPresented: $editsHome) {
            LayoutEditorSheet(doneIdentifier: "home-edit-done") { HomeLayoutView() }
        }
        .sheet(isPresented: $finishConnect) { ConnectLidarrView() }   // Round 36 F1 (D562)
        .sheet(isPresented: $finishSettings) { SettingsView(opening: SettingsPage.finishSettingUp(model.tryAvailability)) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xxl) {
            OfflineNoticeRow()   // round 28 O3 fix round 1 (design H5): at accessibility sizes, it scrolls away
            LibrarySignedOutBanner().padding(.horizontal, Tokens.Spacing.margin)   // Round 29 E2 (E1's D378 on Home)
            if !model.isOffline, model.homeShowsFinishSettingUp {   // final fix 2 B-M2; Round 29 E2 (D387)
                FinishSettingUpCard(showsConnect: $finishConnect, showsSettings: $finishSettings)
                    .padding(.horizontal, Tokens.Spacing.margin)
            }
            SlskdOutageBanner().padding(.horizontal, Tokens.Spacing.margin)   // R24 (D219): slskd stayed disconnected
            HeldSongsBanner().padding(.horizontal, Tokens.Spacing.margin)   // R24C (D213): a song held for review
            LoadableView(state: model.homeFeed.state, retry: { await model.homeFeed.refresh(key) }) { read in
                let all = model.homeSections
                // Round 28 O3 fix round 1 (design M9): offline, Recently downloaded follows its switch unless Home would
                // otherwise be empty.
                let shown = model.isOffline
                    ? Self.offlineSections(all, downloadedOn: model.preferences.layout.home.entries
                                               .contains { $0.item == .downloaded && $0.visible },
                                           hasContent: { shows($0, read) })
                    : all
                let chips = HomeFilter.offered(for: shown.filter { shows($0, read) })
                let picked = chips.contains(filter) ? filter : .all
                let sections = picked.apply(shown).filter { shows($0, read, chips: chips) }
                if !sections.contains(where: { !$0.isChrome }) {
                    empty
                } else {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.xxl) {
                        ForEach(sections, id: \.self) { section in
                            switch section {
                            case .madeForYou: madeForYouShelf
                            case .greeting: HomeGreeting()
                            case .filterChips: HomeFilterChips(chips: chips, picked: picked) { filter = $0 }
                            case .quickAccess: QuickAccessGrid(tiles: quickTiles(read))
                            default:
                                if let shelf = read.found[section] {
                                    ShelfView(shelf: shelf, style: model.preferences.layout.style(for: section),
                                              rows: model.preferences.layout.becauseYouLikeRows)
                                } else {
                                    failure(section)
                                }
                            }
                        }
                    }
                }
            }
            Button {
                editsHome = true
            } label: {
                Label("Edit Home", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: Tokens.minHitSize)
            }
            .foregroundStyle(themed.palette.accentInkColor)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("home-edit")
        }
        .padding(.vertical, Tokens.Spacing.l)
    }

    /// Round 28 O3 fix round 1 (design M9): offline, Recently downloaded (always among the offline sections) shows when
    /// it's switched on, or when no other section has anything (so Home is never empty with downloads on the phone).
    static func offlineSections(_ sections: [HomeSection], downloadedOn: Bool,
                                hasContent: (HomeSection) -> Bool) -> [HomeSection] {
        guard !downloadedOn else { return sections }
        let others = sections.filter { $0 != .downloaded && !$0.isChrome }
        return others.contains(where: hasContent) ? sections.filter { $0 != .downloaded } : sections
    }

    /// Fix round 1 (review M4): what the quick grid's offline tiles are read again on.
    /// Fix round 2 (m1): by the plays' ids, so a full history (its count fixed at the cap) still reads again.
    static func quickKey(pageKey: String, plays: [String]) -> String { "\(pageKey)|\(plays.joined(separator: ","))" }

    /// Whether `section` has something to show. The greeting always does; the chips when there is more than All to
    /// pick; the quick grid when it has a tile. A section never stands in for another (round 13).
    private func shows(_ section: HomeSection, _ read: HomeLoad, chips: [HomeFilter] = HomeFilter.allCases) -> Bool {
        switch section {
        case .greeting: true
        case .filterChips: chips.count > 1
        case .quickAccess: !quickTiles(read).isEmpty
        case .madeForYou: !model.madeForYouShelf.isEmpty
        default: read.found[section] != nil || model.homeFeed.showsFailure(section)
        }
    }

    /// The quick grid: this phone's plays first, then the server's recently played albums (round 14 A6).
    private func quickTiles(_ read: HomeLoad) -> [RecentPlay] {
        let albums = read.found[.quickAccess]?.items.compactMap { item -> Album? in
            if case .album(let album) = item { album } else { nil }
        } ?? []
        // Round 28 O3 (D340): offline only the tiles that open on the phone (none until they're known).
        guard model.isOffline else { return model.quickAccessTiles(recentAlbums: albums) }
        return model.quickAccessTiles(recentAlbums: [], onPhone: quickOnPhone ?? [])
    }

    /// A section that couldn't be read: its title, and a line saying so.
    private func failure(_ section: HomeSection) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            Text(section.title).magpieDisplay(.title2).accessibilityAddTraits(.isHeader)
                .foregroundStyle(themed.palette.inkColor)
            Label(HomeCopy.couldNotLoad(section), systemImage: "wifi.exclamationmark")
                .font(.footnote).foregroundStyle(themed.palette.ink2Color)
        }
        .padding(.horizontal, Tokens.Spacing.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home-failed-\(section.rawValue)")
    }

    @ViewBuilder private var empty: some View {
        if model.isOffline {
            ContentUnavailableView("Nothing downloaded yet", systemImage: "arrow.down.circle",
                                   description: Text("Albums and playlists you download play here without a connection."))
        } else if model.homeSections.isEmpty {
            ContentUnavailableView("Nothing on Home", systemImage: "square.grid.2x2",
                                   description: Text("Choose what shows here with Edit Home."))
        } else {
            ContentUnavailableView("No music yet", systemImage: "music.note",
                                   description: Text("Albums show up here once your server has some."))
        }
    }

    @ViewBuilder private var madeForYouShelf: some View {
        ShelfSection("Made for you") {
            ForEach(Array(model.madeForYouShelf.enumerated()), id: \.element.id) { index, playlist in
                NavigationLink(value: Route.madeForYou(playlist)) {
                    AlbumTile(title: playlist.title,
                              subtitle: playlist.date.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "Playlist")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("made-for-you-\(index)")
            }
        }
        .accessibilityIdentifier("home-made-for-you")
    }
}

/// One shelf; each tile opens what it is (an album, a playlist, a genre group, a provided tile). Y3: Recently
/// downloaded has "See all" (Downloads), and its playlists open the phone's copy. Round 14 A6: the owner's card size
/// and count (`style`); Because you like is one row per seed artist, up to `rows`.
private struct ShelfView: View {
    @Environment(AppModel.self) private var model
    @Environment(TabNavigator.self) private var navigator: TabNavigator?
    let shelf: HomeShelf
    let style: HomeSectionStyle
    let rows: Int

    var body: some View {
        if shelf.section == .becauseYouLike {
            VStack(alignment: .leading, spacing: Tokens.Spacing.xxl) {
                ForEach(HomeShelfLayout.becauseYouLikeRows(shelf.items, rows: rows), id: \.seed) { row in
                    ShelfSection(HomeCopy.becauseYouLike(row.seed)) {
                        ForEach(row.items.prefix(style.count)) { tile($0) }
                    }
                }
            }
            .accessibilityIdentifier("home-\(shelf.section.rawValue)")
        } else {
            ShelfSection(shelf.section == .trending ? model.homeTrendingTitle : shelf.section.title, onSeeAll: seeAll) {
                ForEach(shelf.items.prefix(style.count)) { item in
                    tile(item)
                }
            }
            .accessibilityIdentifier("home-\(shelf.section.rawValue)")
            .aurralRowDeleteDialog($deleting)   // R37A fix round 1 (M10): D212's confirmation, on Home
        }
    }

    /// R37A fix round 1 (M10, D574): the Your flows tile whose Delete is being confirmed.
    @State private var deleting: AurralRowDeleteTarget?

    private func deleteAction(_ item: HomeShelf.Item) -> (title: String, action: () -> Void)? {
        guard case .playlist(let playlist) = item, let offer = model.homeTileDelete(item, in: shelf.section) else { return nil }
        return (AurralDeleteCopy.menuItem(offer.kind), {
            deleting = AurralRowDeleteTarget(row: DiscoverRow(link: .playlist(playlist)), item: offer)
        })
    }

    private var width: CGFloat { HomeShelfLayout.width(style.size) }

    private var seeAll: (() -> Void)? {
        guard shelf.section == .downloaded, let navigator else { return nil }
        return { navigator.push(.downloads) }
    }

    @ViewBuilder private func tile(_ item: HomeShelf.Item) -> some View {
        switch item {
        case .album(let album), .downloadedAlbum(let album):
            NavigationLink(value: Route.album(id: album.id)) {
                AlbumTileView(album: album, subtitle: album.artist, width: width)
            }
            .buttonStyle(.plain)
        case .playlist(let playlist):
            // Y3: a playlist looks like one (stacked frame, "Playlist · N songs"), not like another album.
            NavigationLink(value: shelf.section == .downloaded ? Route.downloadedPlaylist(id: playlist.id)
                                                               : Route.playlist(id: playlist.id)) {
                Artwork(playlist.coverArtId, side: width) { image in
                    PlaylistTile(playlist: playlist, artwork: image, width: width,
                                 mark: model.downloadIndex.mark(playlistId: playlist.id))
                }
                .collectionMenu(.playlist(playlist.id), coverArtId: playlist.coverArtId, delete: deleteAction(item))   // R12, P4; R37A M10
            }
            .buttonStyle(.plain)
        case .genreGroup(let section):
            NavigationLink(value: Route.genreGroup(id: section.group.id)) {
                AlbumTile(title: section.group.name,
                          subtitle: section.albumCount == 1 ? "1 album" : "\(section.albumCount) albums", width: width)
            }
            .buttonStyle(.plain)
        case .outside(let outside):
            OutsideTile(item: outside, section: shelf.section, size: style.size)
        }
    }
}

/// What Home's "Finish setting up" card says. About the music; it points to Settings without naming a service (§5).
enum HomeCopy {
    /// Under a section's title when it couldn't be read (Task 21).
    static func couldNotLoad(_ section: HomeSection) -> String { "Couldn't load \(section.title). Pull to refresh." }

    /// Try works; only Finds is left (B-M2).
    static let finishFinds = "Your Finds folder needs one more step in Settings."

    static func finishSettingUp(connected: Bool) -> String {
        connected
            ? "Search shows music that's not in your library. To bring songs home, finish the last steps in Settings."
            : "Let Magpie find songs you don't have yet and bring the ones you love home."
    }
}

/// D9: setup continues from Home. Opens the Lidarr connection sheet until one is connected; then Review opens
/// Settings › Requests, where the steps left are, or Finds set-up when that is all that is left (final fix 2 B-M2, T21b).
private struct FinishSettingUpCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Round 36 F1 (D562): HomeView's, which presents them (the card goes as soon as nothing is left).
    @Binding var showsConnect: Bool
    @Binding var showsSettings: Bool
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        let connected = model.lidarr != nil
        // Symbol above the text at accessibility sizes, so the text keeps the card's full width (D15).
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Spacing.s))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Tokens.Spacing.m))
        Button { if connected { showsSettings = true } else { showsConnect = true } } label: {
            layout {
                Image(systemName: connected ? "checkmark.circle" : "sparkles")
                    .font(.title2)
                    .foregroundStyle(p.accentInkColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
                    Text("Finish setting up").font(.headline)
                    Text(model.tryAvailability.message == nil ? HomeCopy.finishFinds : HomeCopy.finishSettingUp(connected: connected))
                        .font(.subheadline)
                        .foregroundStyle(p.ink2Color)
                    Text(connected ? "Review" : "Continue")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.accentInkColor)
                        .padding(.top, Tokens.Spacing.xs)
                }
            }
            .padding(Tokens.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.surfaceColor, in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("finish-setting-up")
    }
}

/// An `AlbumTile` with its cover loaded.
struct AlbumTileView: View {
    @Environment(AppModel.self) private var model
    let album: Album
    let subtitle: String
    var width: CGFloat = 140

    var body: some View {
        Artwork(album.coverArtId, side: width) { image in
            AlbumTile(title: album.name, subtitle: subtitle, artwork: image, width: width,
                      mark: model.downloadIndex.mark(album: album))   // P1
        }
        .albumMenu(album)   // R7 Favourite, R8 Add to playlist…, P4 Reload artwork
    }
}
