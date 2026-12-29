import Foundation
import MagpieCore

// Home and Library from the owner's layout (spec §3, Task 22): the phone's order and switches, within the car's list
// limits (D12). Task 23: the screens of the new Library rows (Genres, Favourites, Downloads), Made for you, and the
// layout watch's decision.

/// One Home shelf as the car shows it: a section and its tiles (at most `CarPlayRows.homeShelfMaxSize`).
public struct CPHomeShelf: Sendable, Hashable {
    public enum Item: Sendable, Hashable {
        case album(Album)
        case playlist(Playlist)
        case genreGroup(id: String, name: String, albumCount: Int)
        /// A ListenBrainz playlist (`id`: its MBID).
        case madeForYou(id: String, title: String)
    }

    public var section: HomeSection
    public var items: [Item]
    /// Round 27 H (owner, 2026-11-14): whose a playlist tile is, by playlist id, for another user's flow on the Discover
    /// shelf (D299: the row's detail ends " · sam"); empty for every other shelf.
    public var captions: [String: String]

    public init(section: HomeSection, items: [Item], captions: [String: String] = [:]) {
        self.section = section
        self.items = items
        self.captions = captions
    }
}

/// One song of a Made for you playlist in the car: a library song (plays) or one not in the library (Try).
public enum CPMadeForYouTrack: Sendable, Hashable {
    case song(Song)
    case notYet(ExternalRecording)
}

/// What the car follows of the owner's layout: Home's sections, the Library's rows, whether it is offline, and (round
/// 13) the third tab.
public struct CPLayout: Sendable, Hashable {
    public var home: [HomeSection]
    public var library: [LibraryRow]
    public var offline: Bool
    public var tab: CarPlayTab
    /// Round 27 H (D300): Settings › CarPlay › Flows with your playlists, as it applies now.
    public var flowsWithPlaylists: Bool
    /// Round 29 C (D368): Settings › Aurral › Aurral playlists, as it applies now.
    public var aurralPlaylistPlacement: AurralPlaylistPlacement
    /// Round 47 C2 (D737): played lately's entries, newest noted first (`CarPlayCustomisationLibrary.playedLately`).
    public var playedLately: [String]

    public init(home: [HomeSection], library: [LibraryRow], offline: Bool, tab: CarPlayTab = .playlists,
                flowsWithPlaylists: Bool = false, aurralPlaylistPlacement: AurralPlaylistPlacement = .defaultValue,
                playedLately: [String] = []) {
        self.home = home; self.library = library; self.offline = offline; self.tab = tab
        self.flowsWithPlaylists = flowsWithPlaylists
        self.aurralPlaylistPlacement = aurralPlaylistPlacement
        self.playedLately = playedLately
    }
}

/// What a layout change does to the tabs: Home reloads when its sections change or the car goes offline or back
/// online (the same sections then read elsewhere); the Library tab is redrawn when its rows change; a new third tab
/// (round 13), or (round 27 H) Flows with your playlists switched, rebuilds the tab bar.
public struct CPLayoutChange: Sendable, Hashable {
    public var reloadsHome: Bool
    public var redrawsLibrary: Bool
    public var rebuildsTabs: Bool
    /// Round 29 C fix round 1 (design M3, D368): the Aurral playlists choice changed: followed in place (Home reloads,
    /// the Playlists tab reads again when next chosen), never by building the tabs again.
    public var refreshesPlaylists: Bool

    public init(reloadsHome: Bool, redrawsLibrary: Bool, rebuildsTabs: Bool = false, refreshesPlaylists: Bool = false) {
        self.reloadsHome = reloadsHome; self.redrawsLibrary = redrawsLibrary; self.rebuildsTabs = rebuildsTabs
        self.refreshesPlaylists = refreshesPlaylists
    }

    public init(from old: CPLayout, to new: CPLayout) {
        // Round 47 C2 (D740): a new play noted (here or on the phone) reloads Home, so Jump back in shows it; a list on
        // screen keeps its shape until it is off screen (`apply`).
        self.init(reloadsHome: old.home != new.home || old.offline != new.offline || old.playedLately != new.playedLately,
                  redrawsLibrary: old.library != new.library,
                  // Round 27 H (D300): the Playlists tab is read once, so the switch builds the tabs again.
                  rebuildsTabs: old.tab != new.tab || old.flowsWithPlaylists != new.flowsWithPlaylists,
                  refreshesPlaylists: old.aurralPlaylistPlacement != new.aurralPlaylistPlacement)
    }
}

extension CarPlayRows {
    /// Most tiles on one Home shelf.
    public static let homeShelfMaxSize = 4
    /// Round 47 C2 (owner item 4, Q3; D740): most tiles on the car's Jump back in, about one car screen.
    public static let jumpBackInMaxSize = 6
    /// The most tiles the car asks for per shelf (`CarPlayCustomisationLibrary.homeShelves`): Jump back in's.
    public static let homeShelfReadSize = max(homeShelfMaxSize, jumpBackInMaxSize)

    /// The one place Home's shelves are sized (T23): shelves with `counts` tiles share `maxItems` rows, a tile at a time
    /// in the owner's order, each up to `homeShelfMaxSize` and its own count. Earlier shelves get the spare rows; a
    /// shelf past the budget gets none. Round 47 C2 (D740): `firstClaim`, the first shelf (Jump back in) takes up to that
    /// many first, and the others share what is left.
    public static func homeShelfSizes(_ counts: [Int], maxItems: Int, firstClaim: Int? = nil) -> [Int] {
        var sizes = Array(repeating: 0, count: counts.count)
        var budget = max(0, maxItems)
        var shared = counts.indices
        if let claim = firstClaim, let first = counts.indices.first {
            sizes[first] = min(max(0, claim), max(0, counts[first]), budget)
            budget -= sizes[first]
            shared = counts.indices.dropFirst()
        }
        var grew = true
        while budget > 0, grew {
            grew = false
            for i in shared where budget > 0 && sizes[i] < min(homeShelfMaxSize, counts[i]) {
                sizes[i] += 1
                budget -= 1
                grew = true
            }
        }
        return sizes
    }

    /// Home: one section per shelf with tiles, in the order given (the owner's), headed with the section's name, at most
    /// `maxSections` of them and `maxItems` tiles in all (the car's list limits, D12), sized by `homeShelfSizes`.
    /// Albums and playlists open their tracks; a genre group opens its page; Made for you opens its playlist.
    /// Downloaded albums open from the phone.
    /// Round 47 C2 (Q3; D740): Jump back in, first (where the car's preferences put it while it is on), claims up to
    /// `jumpBackInMaxSize` before the others share the rest.
    ///
    /// Round 47 fix round 2 (N1; owner: "always be able to scroll more"): Home never drops a shelf. Jump back in keeps its
    /// claim first; when the other shelves can't each keep a tile within the ceiling (rows or sections), Home's last row is
    /// "More…" ("4 more shelves", counted among the rows), opening the shelves that didn't fit as their own list (the
    /// same tiles, up to 4 each; paged with More… again if it is long). When everything fits there is no More….
    public static func home(_ shelves: [CPHomeShelf], maxItems: Int = 12, maxSections: Int = 12) -> [CPSectionModel] {
        let built = shelves.map { shelf in
            (shelf.section, CPSectionModel(header: shelf.section.title, rows: unique(shelf.items.map { item in
                let row = homeRow(item, shelf.section)
                guard case .playlist(let playlist) = item else { return row }
                return captioned(row, shelf.captions[playlist.id])   // round 27 H (D299)
            }, \.id)))
        }.filter { !$0.1.rows.isEmpty }
        guard !built.isEmpty, maxItems > 0, maxSections > 0 else { return state(.empty) }
        let claim = built.first?.0 == .jumpBackIn ? jumpBackInMaxSize : nil
        let counts = built.map(\.1.rows.count)
        // How many shelves Home keeps: all of them when they fit, else as many as leave room for the "More…" row.
        let own = maxSections >= 2   // "More…" in a section of its own when there is room for one
        var keep = built.count
        if !fits(counts, keep, items: maxItems, sections: maxSections, claim: claim) {
            keep = max(1, built.count - 1)
            while keep > 1, !fits(counts, keep, items: maxItems - 1, sections: own ? maxSections - 1 : maxSections,
                                  claim: claim) { keep -= 1 }
        }
        let sizes = homeShelfSizes(Array(counts.prefix(keep)), maxItems: keep < built.count ? maxItems - 1 : maxItems,
                                   firstClaim: claim)
        var sections = zip(built.prefix(keep).map(\.1), sizes).compactMap { section, size in
            size > 0 ? CPSectionModel(header: section.header, rows: Array(section.rows.prefix(size))) : nil
        }
        if keep < built.count {
            let rest = built.dropFirst(keep).map { section in
                CPSectionModel(header: section.1.header, rows: Array(section.1.rows.prefix(homeShelfMaxSize)))
            }
            let n = rest.count
            let more = CPRowModel(id: "home.more", title: "More\u{2026}", detail: n == 1 ? "1 more shelf" : "\(n) more shelves",
                                  action: .open(.letterGroup(title: "More on Home", sections: rest)))
            if own || sections.isEmpty { sections.append(CPSectionModel(header: nil, rows: [more])) }
            else { sections[sections.count - 1].rows.append(more) }
        }
        return sections.isEmpty ? state(.empty) : sections
    }

    /// Whether the first `keep` shelves each keep a tile within `items` rows and `sections` sections: Jump back in's claim
    /// (or one tile) first, and one for every other.
    private static func fits(_ counts: [Int], _ keep: Int, items: Int, sections: Int, claim: Int?) -> Bool {
        guard keep >= 1, keep <= sections, items >= 1 else { return false }
        let first = claim.map { min($0, counts[0]) } ?? 1
        return first + (keep - 1) <= items
    }


    private static func homeRow(_ item: CPHomeShelf.Item, _ section: HomeSection) -> CPRowModel {
        let key = "home.\(section.rawValue)."
        switch item {
        case .album(let album) where section == .downloaded:
            let name = display(album.name, untitledAlbum)
            return CPRowModel(id: key + album.id, title: name, detail: album.artist, artworkKey: album.coverArtId,
                              action: .open(.downloadedAlbum(id: album.id, title: name)))
        case .album(let album):
            return albumRow(album, id: key + album.id)
        case .playlist(let playlist) where section == .downloaded:   // Y3: the phone's copy, so it opens offline
            let name = display(playlist.name, untitledPlaylist)
            return CPRowModel(id: key + playlist.id, title: name, detail: songCount(playlist.songCount),
                              artworkKey: playlist.coverArtId, action: .open(.downloadedPlaylist(id: playlist.id, title: name)))
        case .playlist(let playlist):
            let name = display(playlist.name, untitledPlaylist)
            return CPRowModel(id: key + playlist.id, title: name, detail: songCount(playlist.songCount),
                              artworkKey: playlist.coverArtId, action: .open(.playlist(id: playlist.id, title: name)))
        case .genreGroup(let id, let name, let count):
            let title = display(name, untitledGenre)
            return CPRowModel(id: key + id, title: title, detail: albumCount(count),
                              action: .open(.genreGroup(id: id, name: title)))
        case .madeForYou(let id, let title):
            let name = display(title, untitledPlaylist)
            return CPRowModel(id: key + id, title: name, action: .open(.madeForYou(id: id, title: name)))
        }
    }

    /// The Library tab: the owner's rows in the owner's order. Never Requests. Round 13: Songs shows (it opens on its
    /// five letter groups), and Finds is a row here (the Finds tab is gone).
    public static func libraryRoot(_ rows: [LibraryRow]) -> [CPSectionModel] {
        let models = rows.compactMap { row -> CPRowModel? in
            let destination: CPDestination? = switch row {
            case .playlists: .playlists
            case .artists: .artists
            case .albums: .albums
            case .songs: .songs
            case .genres: .genres
            case .favourites: .favourites
            case .downloads: .downloads
            case .finds: .finds
            case .discover: .discover   // Y6
            case .requests: nil
            case .trending, .recommended: nil   // round 14 A4: CarPlay is unchanged this round
            }
            return destination.map { CPRowModel(id: "library.\(row.rawValue)", title: row.title, action: .open($0)) }
        }
        return nonEmpty(unique(models, \.id))
    }
}

// MARK: - Task 23: the new Library rows' screens

extension CarPlayRows {
    static let untitledPlaylist = "Untitled playlist"
    static let untitledGenre = "Untitled genre"

    static func albumCount(_ n: Int) -> String { n == 1 ? "1 album" : "\(n) albums" }

    /// Library › Genres (depth 2): the phone's genre groups; each opens its page.
    public static func genres(_ groups: [(id: String, name: String, albumCount: Int)]) -> [CPSectionModel] {
        nonEmpty(unique(groups.map { group in
            let title = display(group.name, untitledGenre)
            return CPRowModel(id: "genres.\(group.id)", title: title, detail: albumCount(group.albumCount),
                              action: .open(.genreGroup(id: group.id, name: title)))
        }, \.id))
    }

    /// A genre group's page (D41, a leaf: it may sit at depth 3). The group offers only Shuffle; each of its genres is
    /// a row that plays the genre's songs in server order. A genre's Shuffle is Now Playing's shuffle button.
    public static func genreGroup(id: String, subgenres: [Genre]) -> [CPSectionModel] {
        guard !subgenres.isEmpty else { return state(.empty) }
        let shuffle = CPRowModel(id: "genre.shuffle", title: "Shuffle", action: .play(.genreGroup(id: id, shuffled: true)))
        let genres = unique(subgenres.map { genre in
            CPRowModel(id: "genre.\(genre.name)", title: display(genre.name, untitledGenre),
                       detail: genre.countsKnown ? songCount(genre.songCount) : nil,
                       action: .play(.genre(name: genre.name, shuffled: false)))
        }, \.id)
        return [CPSectionModel(header: nil, rows: [shuffle]), CPSectionModel(header: "Genres", rows: genres)]
    }

    /// Library › Downloads (depth 2): what's on the phone. Albums, artists and playlists open from the phone, with only
    /// their songs on it, online or offline.
    public static func downloads(albums: [Album], artists: [Artist] = [], playlists: [Playlist]) -> [CPSectionModel] {
        let albumRows = unique(albums, \.id).map { album in
            let name = display(album.name, untitledAlbum)
            return CPRowModel(id: "downloads.album.\(album.id)", title: name, detail: album.artist, artworkKey: album.coverArtId,
                              action: .open(.downloadedAlbum(id: album.id, title: name)))
        }
        let artistRows = unique(artists, \.id).map { artist in
            let name = display(artist.name, unknownArtist)
            return CPRowModel(id: "downloads.artist.\(artist.id)", title: name, detail: albumCount(artist.albumCount),
                              action: .open(.downloadedArtist(id: artist.id, name: name)))
        }
        let playlistRows = unique(playlists, \.id).map { playlist in
            let name = display(playlist.name, untitledPlaylist)
            return CPRowModel(id: "downloads.playlist.\(playlist.id)", title: name, detail: songCount(playlist.songCount),
                              artworkKey: playlist.coverArtId, action: .open(.downloadedPlaylist(id: playlist.id, title: name)))
        }
        let sections = [CPSectionModel(header: "Albums", rows: albumRows), CPSectionModel(header: "Artists", rows: artistRows),
                        CPSectionModel(header: "Playlists", rows: playlistRows)].filter { !$0.rows.isEmpty }
        return sections.isEmpty ? state(.empty) : sections
    }

    /// An album on the phone (a leaf): Play, Shuffle (2c) and its tracks, all from the phone.
    public static func downloadedAlbum(_ album: Album, playingId: String?) -> [CPSectionModel] {
        let songs = album.songs ?? []
        guard !songs.isEmpty else { return state(.empty) }
        let tracks = songs.enumerated().map { i, song in
            CPRowModel(id: "track.\(i).\(song.id)", title: display(song.title, untitled), detail: duration(song.duration),
                       playing: song.id == playingId, action: .play(.songs(songs, startAt: i)))
        }
        return [playShuffle(id: "album", detail: songCount(songs.count), play: .songs(songs, startAt: nil), shuffle: .shuffle(songs)),
                CPSectionModel(header: album.artist, rows: tracks)]
    }

    /// An artist's albums on the phone (a leaf): Play and Shuffle of them all (2c), then each album, which plays from
    /// its start.
    /// Fix round 1 (I2): albums open their downloaded page when the depth allows (`albumsOpen`).
    public static func downloadedArtist(_ artist: Artist, albums: [Album], albumsOpen: Bool = false) -> [CPSectionModel] {
        let albums = unique(albums, \.id).filter { !($0.songs ?? []).isEmpty }
        guard !albums.isEmpty else { return state(.empty) }
        let all = albums.flatMap { $0.songs ?? [] }
        let rows = albums.map { album in
            let name = display(album.name, untitledAlbum)
            return CPRowModel(id: "album.\(album.id)", title: name, detail: album.year.map(String.init),
                              artworkKey: album.coverArtId,
                              action: albumsOpen ? .open(.downloadedAlbum(id: album.id, title: name))
                                  : .play(.songs(album.songs ?? [], startAt: nil)))
        }
        return [playShuffle(id: "artist", detail: display(artist.name, unknownArtist), play: .songs(all, startAt: nil),
                            shuffle: .shuffle(all)),
                CPSectionModel(header: "Albums", rows: rows)]
    }

    /// Library › Favourites (depth 2): starred songs, which play from the one tapped, then starred albums, which open.
    public static func favourites(_ starred: Starred, playingId: String?) -> [CPSectionModel] {
        let songs = starred.songs
        let songRows = songs.enumerated().map { i, song in
            CPRowModel(id: "favourites.song.\(i).\(song.id)", title: display(song.title, untitled), detail: song.artist,
                       artworkKey: song.coverArtId, playing: song.id == playingId, action: .play(.songs(songs, startAt: i)))
        }
        let albumRows = unique(starred.albums, \.id).map { albumRow($0, id: "favourites.album.\($0.id)") }
        let sections = [CPSectionModel(header: "Songs", rows: songRows), CPSectionModel(header: "Albums", rows: albumRows)]
            .filter { !$0.rows.isEmpty }
        return sections.isEmpty ? state(.empty) : sections
    }

    /// A Made for you playlist (a leaf): its songs in order. A library song plays from there among the playlist's
    /// library songs; a song not in the library offers Try, as in the car's search (D6).
    public static func madeForYou(_ tracks: [CPMadeForYouTrack], offer: CPTryOffer, playingId: String?) -> [CPSectionModel] {
        let songs = tracks.compactMap { if case .song(let song) = $0 { song } else { nil } }
        var played = 0
        let rows = tracks.enumerated().map { i, track -> CPRowModel in
            switch track {
            case .song(let song):
                defer { played += 1 }
                return CPRowModel(id: "madeForYou.\(i).\(song.id)", title: display(song.title, untitled), detail: song.artist,
                                  artworkKey: song.coverArtId, playing: song.id == playingId,
                                  action: .play(.songs(songs, startAt: played)))
            case .notYet(let recording):
                var row = notYetRows([recording], offer: offer)[0]
                row.id = "\(notYetPrefix)\(i).\(recording.recordingMBID?.rawValue ?? recording.title)"
                return row
            }
        }
        // Fix round 1: Play and Shuffle here too (2c), over the playlist's library songs.
        guard !rows.isEmpty else { return state(.empty) }
        let tracks = CPSectionModel(header: nil, rows: rows)
        guard !songs.isEmpty else { return [tracks] }
        return [playShuffle(id: "madeForYou", detail: songCount(songs.count), play: .songs(songs, startAt: nil),
                            shuffle: .shuffle(songs)), tracks]
    }

    /// What the car says after a tap on Now Playing's star (Y2), only when it didn't go through.
    public static func favouriteMessage(_ result: CPFavouriteResult) -> String? {
        switch result {
        case .done: nil
        case .offline: "You're offline"
        case .failed(let adding): adding ? "Couldn't add to your favourites" : "Couldn't remove from your favourites"
        }
    }
}

/// How a favourite change from the car went (Y2).
public enum CPFavouriteResult: Sendable, Hashable {
    case done
    /// Nothing was sent.
    case offline
    /// The server said no (or didn't answer); the star is back to the real state.
    case failed(adding: Bool)
}

// MARK: - Round 13 item 10: the third tab

extension CarPlayTab {
    /// The screen the tab shows at its root (depth 1).
    public var destination: CPDestination {
        switch self {
        case .playlists: .playlists
        case .artists: .artists
        case .albums: .albums
        case .songs: .songs
        case .genres: .genres
        case .favourites: .favourites
        case .discover: .discover
        case .downloads: .downloads
        }
    }

    /// Read again each time the tab is chosen (short lists that change); the letter-grouped ones only when they
    /// couldn't be read.
    public var reloadsOnSelect: Bool { ![.playlists, .artists, .albums, .songs].contains(self) }
}

// MARK: - Round 47 C2: Jump back in, as played (owner item 4, 2026-12-29; D737)

/// What a car play started from, for the phone's played lately (Jump back in and the quick grid): an album or a playlist
/// (yours, a flow, an Aurral playlist; a flow is a library playlist too). `title` nil when the car doesn't know it (an
/// album row on an artist's page); the app takes it from the songs.
public struct CPPlayContext: Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case album, playlist }

    public var kind: Kind
    public var id: String
    public var title: String?

    public init(kind: Kind, id: String, title: String?) {
        self.kind = kind; self.id = id; self.title = title
    }
}

extension CarPlayRows {
    /// D737: the context of a play tapped on `top` (the list on screen): an album's or playlist's page, downloaded or
    /// not, or a page of one (D232); else an album row's play (an artist's page). Artist, genre, search, Favourites, Made
    /// for you and Up Next plays keep nothing (Q5: artists aren't this round).
    public static func playContext(top: CPDestination?, request: CPPlayRequest) -> CPPlayContext? {
        switch request {
        case .artistShuffle, .artistInOrder, .genre, .genreGroup: return nil
        case .songs, .shuffle, .album: break
        }
        if let top, let context = pageContext(top) { return context }
        if case .album(let id, _) = request { return CPPlayContext(kind: .album, id: id, title: nil) }
        return nil
    }

    private static func pageContext(_ destination: CPDestination) -> CPPlayContext? {
        switch destination {
        case .album(let id, let title), .downloadedAlbum(let id, let title): CPPlayContext(kind: .album, id: id, title: title)
        case .playlist(let id, let title), .downloadedPlaylist(let id, let title):
            CPPlayContext(kind: .playlist, id: id, title: title)
        case .page(let ref): ref.base.flatMap(pageContext)
        default: nil
        }
    }
}
