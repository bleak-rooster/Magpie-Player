import Foundation
import MagpieCore
import NavidromeKit
import Observation
import TVCore

/// Round 32 T2 (owner, 2026-12-06): the TV's browsing state (plan §5.4–§5.8, PD14, PD16; D465–D471). Reads only:
/// Home's server shelves, playlists, the library's lists and pages, search in your library, and the Finds library's
/// songs. Nothing here writes, asks for new music or talks to anything but the music server (PD10, PD14).
@MainActor @Observable
final class TVLibraryModel {
    /// The signed-in library's client; nil when signed out. Set by `TVModel` on sign-in, sign-out and launch.
    private(set) var client: NavidromeClient?
    /// Where the library comes from (Navidrome, or Aurral 3's `/rest`; Finds are hidden in Aurral only, D387).
    private(set) var source: TVLibrarySource?

    /// A read's state on screen: "Loading…", its result, or "Can't reach your music" with Try Again (plan §5.11).
    enum Load<Value> {
        case loading
        case loaded(Value)
        case failed
    }

    /// What browsing takes from the phone's settings (D465–D467); the defaults until a transfer gives it.
    /// Round 32 T4 feeds it with `apply(_:)`.
    private(set) var layout = TVBrowseLayout()
    /// The Finds library (a Navidrome library id). Round 32 T4's Settings › Libraries chooser (or the settings copy)
    /// owns it and tells this model through `setFindsLibrary(_:)` (fix round 1 ruling); nothing here stores it.
    private(set) var findsLibraryId: Int?

    // Home (D465): each shelf's read, refreshed at each launch and sign-in.
    private(set) var albumShelves: [TVHomeShelf: Load<[Album]>] = [:]
    private(set) var homePlaylists: Load<[Playlist]> = .loading
    private(set) var homeGenres: Load<[Genre]> = .loading
    // Playlists (D467).
    private(set) var playlists: Load<[Playlist]> = .loading
    // Finds (D470).
    private(set) var finds: Load<[TVFindsList.Row]> = .loading
    private var played: TVFindsPlayed
    /// A short line the tab shows for a moment (fix round 1, M6: a long-press Play that couldn't read its songs).
    var notice: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// Bumped on every session change, so a read that outlives its session drops its answer.
    @ObservationIgnored private var generation = 0

    static let findsPlayedKey = "magpie.tv.findsPlayed"
    static let playlistShowKey = "magpie.tv.playlistShow"

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        played = TVFindsPlayed(stored: defaults.stringArray(forKey: Self.findsPlayedKey))
        layout.playlistShow = TVPlaylistShow(stored: defaults.string(forKey: Self.playlistShowKey))
    }

    func sessionChanged(client: NavidromeClient?, source: TVLibrarySource?) {
        self.client = client
        self.source = source
        generation += 1
        albumShelves = [:]
        homePlaylists = .loading
        homeGenres = .loading
        playlists = .loading
        finds = .loading
    }

    // MARK: - What the phone's settings say (Round 32 T4 feeds these)

    /// A transferred layout (Home order and switches, Library order, All / Yours, genre groups). Fix round 1 (I2): a
    /// read in flight for the old layout drops its answer; Home's `.task` is keyed on the layout, so `loadHome` runs
    /// again and reads every shelf that isn't read yet (a shelf turned on, or one whose read was dropped).
    func apply(_ layout: TVBrowseLayout) {
        guard layout != self.layout else { return }
        generation += 1
        self.layout = layout
        defaults.set(layout.playlistShow.rawValue, forKey: Self.playlistShowKey)
    }

    /// Fix round 1 (I2): a new Finds library drops what was read for the old one and reads again (Home's `.task` is
    /// keyed on it too).
    func setFindsLibrary(_ id: Int?) {
        guard id != findsLibraryId else { return }
        generation += 1
        findsLibraryId = id
        finds = .loading
    }

    func setPlaylistShow(_ show: TVPlaylistShow) {
        layout.playlistShow = show
        defaults.set(show.rawValue, forKey: Self.playlistShowKey)
    }

    /// Finds show only with a Finds library, and never in Aurral only (D387, D470).
    var showsFinds: Bool { TVFindsList.isShown(findsLibraryId: findsLibraryId, source: source) }

    /// New finds joins Home with at least one find (plan §5.4).
    var homeShelves: [TVHomeShelf] { layout.homeShelves(hasFinds: showsFinds && findsCount > 0) }
    var libraryRows: [LibraryRow] { layout.libraryRows(hasFinds: showsFinds) }

    var findsCount: Int {
        if case .loaded(let rows) = finds { return rows.count }
        return 0
    }

    var newFindsCount: Int {
        if case .loaded(let rows) = finds { return TVFindsList.newCount(rows) }
        return 0
    }

    // MARK: - Home

    /// Reads every shelf Home shows that isn't read yet, side by side; a shelf that fails says so on its own. A
    /// shelf with no entry has never been read (fix round 1, I2).
    func loadHome() async {
        guard let client else { return }
        let token = generation
        if showsFinds, !Self.isLoaded(finds) { await loadFinds() }
        await withTaskGroup(of: Void.self) { group in
            for shelf in layout.homeShelves(hasFinds: false) where !isRead(shelf) {
                group.addTask { await self.loadShelf(shelf, client: client, token: token) }
            }
        }
    }

    private func loadShelf(_ shelf: TVHomeShelf, client: NavidromeClient, token: Int) async {
        switch shelf {
        case .playlists:
            let result = await Self.read { try await client.playlists() }
            if token == generation { homePlaylists = result }
        case .genres:
            let result = await Self.read { GenreGroups.allGenres(try await client.genres()) }
            if token == generation { homeGenres = result }
        case .newFinds:
            break
        case .recentlyPlayed, .recentlyAdded, .mostPlayed, .favourites, .randomAlbums:
            guard let type = Self.listType(shelf) else { return }
            if albumShelves[shelf] == nil { albumShelves[shelf] = .loading }
            let result = await Self.read { try await client.albumList(type, size: 20, offset: 0) }
            if token == generation { albumShelves[shelf] = result }
        }
    }

    private func isRead(_ shelf: TVHomeShelf) -> Bool {
        switch shelf {
        case .playlists: Self.isLoaded(homePlaylists)
        case .genres: Self.isLoaded(homeGenres)
        case .newFinds: true
        default: albumShelves[shelf].map(Self.isLoaded) ?? false
        }
    }

    private static func isLoaded<Value>(_ load: Load<Value>) -> Bool {
        if case .loaded = load { return true }
        return false
    }

    static func listType(_ shelf: TVHomeShelf) -> AlbumListType? {
        switch shelf {
        case .recentlyPlayed: .recent
        case .recentlyAdded: .newest
        case .mostPlayed: .frequent
        case .favourites: .starred
        case .randomAlbums: .random
        case .newFinds, .playlists, .genres: nil
        }
    }

    // MARK: - Playlists

    func loadPlaylists() async {
        guard let client else { return }
        let token = generation
        if case .failed = playlists { playlists = .loading }
        let result = await Self.read { try await client.playlists() }
        if token == generation { playlists = result }
    }

    // MARK: - Finds

    /// The Finds library's songs (one Navidrome read), newest first, "New" until played on this TV.
    func loadFinds() async {
        guard let client, let library = findsLibraryId, showsFinds else { return }
        let token = generation
        let result = await Self.read { try await client.songs(inLibrary: library).songs }
        guard token == generation else { return }
        switch result {
        case .loaded(let songs): finds = .loaded(TVFindsList.rows(songs, played: played.set, now: now()))
        case .failed: finds = .failed
        case .loading: break
        }
    }

    /// A find started on this TV is no longer New here (plan §2.3).
    /// Fix round 1: "is a find" is T3's one rule (`TVFinds.isFind`, D474), so a find started from any list (an album,
    /// a search) stops being New too, not only one started from Finds.
    func markPlayed(_ songs: [Song]) {
        let started = songs.filter { TVFinds.isFind($0, findsLibraryId: findsLibraryId) }
        guard showsFinds, !started.isEmpty else { return }
        for song in started { played.insert(song.id) }
        defaults.set(played.stored, forKey: Self.findsPlayedKey)
        if case .loaded(let rows) = finds {
            finds = .loaded(TVFindsList.rows(rows.map(\.song), played: played.set, now: now()))
        }
    }

    // MARK: - Pages and lists (read on demand by each screen)

    func album(id: String) async throws -> Album { try await require().album(id: id) }
    /// Round 37 A (owner, 2026-12-13: "even deleted playlists are visible but show an error when clicked", D573): a
    /// playlist the music server says isn't there leaves Home's shelf and Playlists at once; the page says it's gone.
    func playlist(id: String) async throws -> (Playlist, [Song]) {
        do { return try await require().playlist(id: id) } catch {
            if NavidromeError.isGone(error) { forgetPlaylist(id) }
            throw error
        }
    }

    private func forgetPlaylist(_ id: String) {
        if case .loaded(let lists) = homePlaylists { homePlaylists = .loaded(lists.filter { $0.id != id }) }
        if case .loaded(let lists) = playlists { playlists = .loaded(lists.filter { $0.id != id }) }
    }
    func artist(id: String) async throws -> (Artist, [Album]) { try await require().artist(id: id) }
    func topSongs(artist: String) async -> [Song] { (try? await require().topSongs(artistName: artist)) ?? [] }
    func artists() async throws -> [Artist] { try await require().artists() }
    func genres() async throws -> [Genre] { GenreGroups.allGenres(try await require().genres()) }
    func albums(genre: String) async throws -> [Album] { try await require().albums(genre: genre, size: 100, offset: 0) }
    func starred() async throws -> Starred { try await require().starred() }
    func search(_ query: String) async throws -> LibrarySearchResult? {
        try await TVLibrarySearch.run(query, client: require())
    }

    func songsList() throws -> TVLetterList<Song> { .songs(try require()) }
    func albumsList() throws -> TVLetterList<Album> { .albums(try require()) }

    private func require() throws -> NavidromeClient {
        guard let client else { throw NavidromeError.unexpectedData }
        return client
    }

    private static func read<Value>(_ body: () async throws -> Value) async -> Load<Value> {
        do { return .loaded(try await body()) } catch { return .failed }
    }
}
