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
    /// The Finds library (a Navidrome library id), from the settings transfer or chosen on the TV (T4 feeds it with
    /// `setFindsLibrary(_:)`). Kept in the TV's UserDefaults.
    private(set) var findsLibraryId: Int?

    // Home (D465): each shelf's read, refreshed at each launch and sign-in.
    private(set) var albumShelves: [TVHomeShelf: Load<[Album]>] = [:]
    private(set) var homePlaylists: Load<[Playlist]> = .loading
    private(set) var homeGenres: Load<[Genre]> = .loading
    // Playlists (D467).
    private(set) var playlists: Load<[Playlist]> = .loading
    // Finds (D470).
    private(set) var finds: Load<[TVFinds.Row]> = .loading
    private var played: TVFindsPlayed

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// Bumped on every session change, so a read that outlives its session drops its answer.
    @ObservationIgnored private var generation = 0

    static let findsLibraryKey = "magpie.tv.findsLibrary"
    static let findsPlayedKey = "magpie.tv.findsPlayed"
    static let playlistShowKey = "magpie.tv.playlistShow"

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        findsLibraryId = defaults.object(forKey: Self.findsLibraryKey) as? Int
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

    /// A transferred layout (Home order and switches, Library order, All / Yours, genre groups).
    func apply(_ layout: TVBrowseLayout) {
        self.layout = layout
        defaults.set(layout.playlistShow.rawValue, forKey: Self.playlistShowKey)
    }

    func setFindsLibrary(_ id: Int?) {
        findsLibraryId = id
        if let id { defaults.set(id, forKey: Self.findsLibraryKey) } else { defaults.removeObject(forKey: Self.findsLibraryKey) }
        finds = .loading
    }

    func setPlaylistShow(_ show: TVPlaylistShow) {
        layout.playlistShow = show
        defaults.set(show.rawValue, forKey: Self.playlistShowKey)
    }

    /// Finds show only with a Finds library, and never in Aurral only (D387, D470).
    var showsFinds: Bool { TVFinds.isShown(findsLibraryId: findsLibraryId, source: source) }

    var homeShelves: [TVHomeShelf] { layout.homeShelves(hasFinds: showsFinds && newFindsCount > 0) }
    var libraryRows: [LibraryRow] { layout.libraryRows(hasFinds: showsFinds) }

    var newFindsCount: Int {
        if case .loaded(let rows) = finds { return TVFinds.newCount(rows) }
        return 0
    }

    // MARK: - Home

    /// Reads every shelf Home shows, side by side; a shelf that fails says so on its own.
    func loadHome() async {
        guard let client else { return }
        let token = generation
        if showsFinds { await loadFinds() }
        await withTaskGroup(of: Void.self) { group in
            for shelf in layout.homeShelves(hasFinds: false) {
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
        case .loaded(let songs): finds = .loaded(TVFinds.rows(songs, played: played.set, now: now()))
        case .failed: finds = .failed
        case .loading: break
        }
    }

    /// A find started on this TV is no longer New here (plan §2.3).
    func markPlayed(_ songs: [Song]) {
        guard case .loaded(let rows) = finds else { return }
        let ids = Set(rows.map(\.id))
        let started = songs.filter { ids.contains($0.id) }
        guard !started.isEmpty else { return }
        for song in started { played.insert(song.id) }
        defaults.set(played.stored, forKey: Self.findsPlayedKey)
        finds = .loaded(TVFinds.rows(rows.map(\.song), played: played.set, now: now()))
    }

    // MARK: - Pages and lists (read on demand by each screen)

    func album(id: String) async throws -> Album { try await require().album(id: id) }
    func playlist(id: String) async throws -> (Playlist, [Song]) { try await require().playlist(id: id) }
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

    /// A cover's address at `size` points (artwork is held in memory and the purgeable Caches only, PD12).
    func coverURL(_ id: String?, size: Int) -> URL? {
        guard let id, let client else { return nil }
        return client.coverArtURL(id: id, size: size)
    }

    private func require() throws -> NavidromeClient {
        guard let client else { throw NavidromeError.unexpectedData }
        return client
    }

    private static func read<Value>(_ body: () async throws -> Value) async -> Load<Value> {
        do { return .loaded(try await body()) } catch { return .failed }
    }
}
