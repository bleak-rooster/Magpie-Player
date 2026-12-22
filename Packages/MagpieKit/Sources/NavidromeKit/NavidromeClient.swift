import Foundation
import MagpieCore
import os

public actor NavidromeClient {
    /// Everything `nonisolated` URL builders need, readable without hopping onto the actor.
    private struct Session: Sendable {
        var base: URL?
        var login: LoginResult?
        var generation = 0
    }

    private let endpoint: ServerEndpoint
    private let credentials: NavidromeCredentials
    private let transport: HTTPTransport
    private let clientName: String
    private let now: @Sendable () -> Date
    private let session = OSAllocatedUnfairLock(initialState: Session())
    /// Round 12 Y3: the library the app's lists read (the main library), or nil for all of them.
    private let scope = OSAllocatedUnfairLock<[Int]?>(initialState: nil)
    private var loginTask: Task<Session, Error>?
    private var lastScan: [String: Date] = [:]
    private static let scanDebounce: TimeInterval = 10
    private static let log = Log.logger("navidrome")

    /// Round 29 D (owner, 2026-11-23): Navidrome, or Aurral 3's `/rest` (D369). Fixed for the client's life.
    public nonisolated let flavour: LibraryFlavour

    /// Round 29 D (D369, D370): with `.aurral`, `credentials` is not used: the flavour's Aurral username and password
    /// are the ones the Subsonic token is derived from.
    public init(endpoint: ServerEndpoint, credentials: NavidromeCredentials, transport: HTTPTransport,
                clientName: String = "Magpie", flavour: LibraryFlavour = .navidrome,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.flavour = flavour
        self.endpoint = endpoint
        if case .aurral(let username, let password) = flavour {
            self.credentials = NavidromeCredentials(username: username, password: password)
        } else {
            self.credentials = credentials
        }
        self.transport = transport
        self.clientName = clientName
        self.now = now
    }

    // MARK: - Connect and auth

    /// Round 28 O1 fix round 1 (security M2): the most a ping's answer may be; a Subsonic ping is a few dozen bytes.
    public static let pingMaxBytes = 16 * 1024
    /// Round 28 O1 fix round 2 (security SN5): the most a login's answer may be (a token and a few names).
    public static let loginMaxBytes = 64 * 1024

    /// Round 28 O1 fix round 1 (security L2): the login URL on the first address, the one a reconnect's client (made
    /// with the address that answered first) signs in at; the app's offline gate lets exactly that one out.
    /// Round 29 D fix round 1 (M2): nil in Aurral, which has no `auth/login` (its connect is `rest/` GETs only).
    public nonisolated var firstLoginURL: URL? {
        guard !flavour.isAurral else { return nil }
        return endpoint.bases.first.flatMap { endpoint.url($0, path: "auth/login") }
    }

    /// Picks the first base answering `/rest/ping` with a Subsonic answer, then logs in. Concurrent callers share one login.
    public func connect() async throws -> LoginResult {
        let s = try await singleFlightLogin(reprobe: true, staleGeneration: nil)
        return s.login!
    }

    private func currentSession() async throws -> Session {
        let s = session.withLock { $0 }
        if s.login != nil, s.base != nil { return s }
        return try await singleFlightLogin(reprobe: true, staleGeneration: nil)
    }

    /// Single-flight login. A caller whose request failed under `staleGeneration` skips the login when
    /// somebody else has already refreshed the session since.
    private func singleFlightLogin(reprobe: Bool, staleGeneration: Int?) async throws -> Session {
        if let stale = staleGeneration {
            let s = session.withLock { $0 }
            if s.generation > stale, s.login != nil { return s }
        }
        if let task = loginTask { return try await task.value }
        let task = Task { try await self.performLogin(reprobe: reprobe) }
        loginTask = task
        defer { loginTask = nil }
        return try await task.value
    }

    private func performLogin(reprobe: Bool) async throws -> Session {
        if flavour.isAurral { return try await performAurralConnect() }   // Round 29 D (D369): no auth/login
        var base = session.withLock { $0.base }
        if reprobe || base == nil {
            let transport = self.transport
            let endpoint = self.endpoint
            let clientName = self.clientName
            base = await firstReachable(endpoint) { candidate in
                guard let url = endpoint.url(candidate, path: "rest/ping", query: [
                    URLQueryItem(name: "v", value: SubsonicAuth.apiVersion),
                    URLQueryItem(name: "c", value: clientName),
                    URLQueryItem(name: "f", value: "json"),
                ]) else { return false }
                // Round 28 O1 fix round 1 (security M2): capped, like the app's own probe.
                guard let (data, response) = try? await transport.send(URLRequest(url: url), maxBytes: Self.pingMaxBytes) else {
                    return false
                }
                // Security H2: a 200 from a router or captive portal is not a server; the password stays home.
                return (200..<300).contains(response.statusCode) && SubsonicPing.isServerAnswer(data)
            }
        }
        guard let base else { throw NavidromeError.noReachableServer }

        guard let loginURL = endpoint.url(base, path: "auth/login") else { throw URLError(.badURL) }
        var request = URLRequest(url: loginURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["username": credentials.username,
                                                      "password": credentials.password])
        Log.request(request)
        // Round 28 O1 fix round 2 (SN5): capped; an answer bigger than a login is no answer from the library.
        let (data, response): (Data, HTTPURLResponse)
        do { (data, response) = try await transport.send(request, maxBytes: Self.loginMaxBytes) } catch is ResponseTooLarge {
            throw NavidromeError.unexpectedResponse
        }
        switch response.statusCode {
        case 200..<300: break
        default: throw Self.failure(status: response.statusCode, data, refusals: [401, 403], emptyIsForeign: true, needsShape: true)
        }
        let dto = try Self.decode(LoginDTO.self, data)
        let login = LoginResult(userId: dto.id, isAdmin: dto.isAdmin ?? false,
                                username: dto.username ?? credentials.username, jwt: dto.token,
                                subsonicToken: dto.subsonicToken ?? "", subsonicSalt: dto.subsonicSalt ?? "")
        return session.withLock { s in
            s.base = base
            s.login = login
            s.generation += 1
            return s
        }
    }

    /// Round 29 D (D369, D370): Aurral's connect (`aurralConnect`, LibraryFlavour.swift), kept as the session.
    private func performAurralConnect() async throws -> Session {
        let (base, login) = try await Self.aurralConnect(endpoint: endpoint, transport: transport, credentials: credentials,
                                                         clientName: clientName, now: now)
        return session.withLock { s in
            s.base = base
            s.login = login
            s.generation += 1
            return s
        }
    }

    // MARK: - Request plumbing

    /// Sends with the current session; on an auth failure re-logs in (single-flight) and retries once.
    private func authorized(_ make: @Sendable (Session) throws -> URLRequest,
                            isExpired: @Sendable (Data, HTTPURLResponse) -> Bool) async throws -> (Data, HTTPURLResponse) {
        var current = try await currentSession()
        for attempt in 0..<2 {
            let request = try make(current)
            Log.request(request)
            let result = try await transport.send(request)
            if attempt == 0, isExpired(result.0, result.1) {
                current = try await singleFlightLogin(reprobe: false, staleGeneration: current.generation)
                continue
            }
            return result
        }
        preconditionFailure("unreachable")
    }

    private static func subsonicAuthFailure(_ data: Data, _ response: HTTPURLResponse) -> Bool {
        if response.statusCode == 401 { return true }
        guard let code = try? JSONDecoder().decode(SubsonicEnvelope.self, from: data).response.error?.code else { return false }
        return code == 40 || code == 44
    }

    private nonisolated func subsonicURL(_ method: String, _ s: Session, _ extra: [URLQueryItem]) -> URL? {
        Self.subsonicURL(endpoint: endpoint, session: s, method: method, extra: extra,
                         password: credentials.password, clientName: clientName, flavour: flavour)
    }

    private static func subsonicURL(endpoint: ServerEndpoint, session s: Session, method: String,
                                    extra: [URLQueryItem], password: String, clientName: String,
                                    flavour: LibraryFlavour) -> URL? {
        let base = s.base ?? endpoint.bases[0]
        let auth = s.login.map { SubsonicAuth.queryItems(login: $0, password: password, clientName: clientName) } ?? []
        // Round 29 D (D374): in Aurral, a method or item off the allow-list never becomes a URL.
        if flavour.isAurral, !AurralLibraryMethod.allows(method: method, query: auth + extra) { return nil }
        return endpoint.url(base, path: "rest/\(method)", query: auth + extra)
    }

    /// Internal (not private) since round 29 D so the allow-list's refusals are tested on the client itself.
    func subsonic(_ method: String, _ extra: [URLQueryItem] = []) async throws -> SubsonicBody {
        // Round 29 D (D374): refused before a session or a URL; Aurral's refusals of the session never re-sign in (D370).
        if flavour.isAurral, !AurralLibraryMethod.allows(method: method, query: extra) { throw NavidromeError.notOnThisServer }
        let aurral = flavour.isAurral
        let (data, response) = try await authorized({ s in
            guard let url = self.subsonicURL(method, s, extra) else { throw URLError(.badURL) }
            return URLRequest(url: url)
        }, isExpired: aurral ? { _, _ in false } : Self.subsonicAuthFailure)
        if aurral, response.statusCode == 429 { throw NavidromeError.busy(retryAfter: Self.retryAfter(response, now: now())) }
        guard (200..<300).contains(response.statusCode) else {
            throw Self.failure(status: response.statusCode, data, refusals: [401])
        }
        let body = try Self.decode(SubsonicEnvelope.self, data).response
        if body.status != "ok" {
            let error = body.error
            if aurral { throw Self.aurralFailure(code: error?.code, message: error?.message) }
            if error?.code == 40 || error?.code == 44 { throw NavidromeError.badCredentials }
            throw NavidromeError.api(code: error?.code ?? 0, message: error?.message ?? "")
        }
        return body
    }

    /// Round 32 TV security fix round (M1; D454): the most `X-Total-Count` is believed to be. No library is that big;
    /// the cap keeps every pager's and the A–Z seek's offset arithmetic far from `Int.max`.
    static let maxTotalCount = 50_000_000

    /// The native API's `X-Total-Count`, clamped to `0...maxTotalCount` (a negative count is 0); nil when the header
    /// is missing or isn't a number (callers treat that as "not known", as before).
    static func totalCount(_ response: HTTPURLResponse) -> Int? {
        guard let header = response.value(forHTTPHeaderField: "X-Total-Count") else { return nil }
        let text = header.trimmingCharacters(in: .whitespaces)
        if let value = Int(text) { return min(max(value, 0), maxTotalCount) }
        // A number too long for Int: all digits (with an optional sign) is a huge count, either way past the cap.
        let digits = text.hasPrefix("-") || text.hasPrefix("+") ? text.dropFirst() : Substring(text)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return text.hasPrefix("-") ? 0 : maxTotalCount
    }

    /// A body that isn't JSON at all (a proxy's HTML sign-in page, a captive portal, nothing) is
    /// `unexpectedResponse`; JSON in a shape Magpie can't read is `unexpectedData`.
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch is DecodingError {
            let first = data.first { !$0.isASCIIWhitespace }
            throw first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
                ? NavidromeError.unexpectedData : NavidromeError.unexpectedResponse
        }
    }

    /// Round 28 O1 fix round 1 (security M3, D325): a failed answer is judged by its body. Text that isn't JSON (a
    /// proxy's or portal's page, a CDN's error) is `unexpectedResponse` at any status: it isn't the library, so the app
    /// fails over and probes. An empty or JSON body is the library's (or a gateway's bare) answer and keeps its status.
    /// `emptyIsForeign` (the login): there only the library's JSON is its answer, so an empty failure (other than a
    /// refusal) isn't either (security L4 with M3).
    /// Fix round 2 (security SN6): `needsShape` (the login): JSON counts as the library's only with its error shape, a
    /// Subsonic envelope or Navidrome's `{"error": …}`; other JSON (a CDN's, a proxy's) is no answer.
    static func failure(status: Int, _ data: Data, refusals: Set<Int>, emptyIsForeign: Bool = false,
                        needsShape: Bool = false) -> NavidromeError {
        if isForeignBody(data) { return .unexpectedResponse }
        let empty = !data.contains(where: { !$0.isASCIIWhitespace })
        if needsShape, !empty, !hasLibraryShape(data) { return .unexpectedResponse }
        if refusals.contains(status) { return .badCredentials }
        if emptyIsForeign, empty { return .unexpectedResponse }
        return .http(status: status)
    }

    /// A Subsonic envelope, or Navidrome's native error object. Fix round 3 (security SN15a): exactly `{"error": "…"}`,
    /// not any object that happens to carry an `error` string (a CDN's or proxy's JSON).
    static func hasLibraryShape(_ data: Data) -> Bool {
        guard let object = JSONNesting.object(with: data) as? [String: Any] else { return false }
        if object["subsonic-response"] is [String: Any] { return true }
        return Set(object.keys) == ["error"] && object["error"] is String
    }

    /// Non-empty and not JSON.
    static func isForeignBody(_ data: Data) -> Bool {
        guard let first = data.first(where: { !$0.isASCIIWhitespace }) else { return false }
        return first != UInt8(ascii: "{") && first != UInt8(ascii: "[")
    }

    private func int(_ name: String, _ v: Int) -> URLQueryItem { URLQueryItem(name: name, value: String(v)) }

    // MARK: - Library scope (round 12 Y3)

    /// Scopes every list and search call to `ids` (the libraries the app lists: the main library, and every other
    /// library holding music), so another library's music (Aurral's playlists, the Finds folder) never reaches Home,
    /// Library, Search or the car. Navidrome reads a repeated `musicFolderId` / `library_id` as "any of" (verified on
    /// 0.64.2). Nil or empty: no library is named. Lookups by id, playlists, the Finds library read and recording
    /// lookups are never scoped.
    public nonisolated func setLibraryScope(_ ids: [Int]?) {
        scope.withLock { $0 = ids.flatMap { $0.isEmpty ? nil : $0 } }
    }

    /// One library.
    public nonisolated func setLibraryScope(_ id: Int?) { setLibraryScope(id.map { [$0] }) }

    /// The libraries list calls are scoped to, if any.
    public nonisolated var libraryScope: [Int]? { scope.withLock { $0 } }

    /// `musicFolderId=<id>` for each scoped library, for a Subsonic list call; nothing when unscoped.
    /// Round 29 D (D369): nothing in Aurral (one library: a scope is never sent).
    private var folderItem: [URLQueryItem] { flavour.isAurral ? [] : (libraryScope ?? []).map { int("musicFolderId", $0) } }

    /// `library_id=<id>` for each scoped library, for a native list call; nothing when unscoped.
    private var libraryItem: [URLQueryItem] { (libraryScope ?? []).map { int("library_id", $0) } }

    /// Round 29 D (D369): Aurral's `/rest` has no native API. Every native method asks this first, so in Aurral it
    /// throws before a session or a request is made.
    private nonisolated func refuseNative() throws {
        if flavour.isAurral { throw NavidromeError.notOnThisServer }
    }

    /// Round 29 D (D369): rows whose id is over 1,024 bytes dropped in Aurral (`LibraryIds`); Navidrome's as read.
    private nonisolated func kept(_ songs: [Song]) -> [Song] { flavour.isAurral ? LibraryIds.songs(songs) : songs }
    private nonisolated func kept(_ albums: [Album]) -> [Album] { flavour.isAurral ? LibraryIds.albums(albums) : albums }
    private nonisolated func kept(_ artists: [Artist]) -> [Artist] { flavour.isAurral ? LibraryIds.artists(artists) : artists }
    private nonisolated func kept(_ lists: [Playlist]) -> [Playlist] { flavour.isAurral ? LibraryIds.playlists(lists) : lists }

    /// The music folders (libraries) any account may read, unlike `libraries()`.
    public func musicFolders() async throws -> [MusicFolder] {
        let body = try await subsonic("getMusicFolders")
        return (body.musicFolders?.musicFolder ?? []).map { MusicFolder(id: $0.id, name: $0.name ?? "") }
    }

    // MARK: - Browse

    public func albumList(_ type: AlbumListType, size: Int, offset: Int) async throws -> [Album] {
        try await albumList2([URLQueryItem(name: "type", value: type.rawValue)], size: size, offset: offset)
    }

    public func albums(genre: String, size: Int, offset: Int) async throws -> [Album] {
        try await albumList2([URLQueryItem(name: "type", value: "byGenre"), URLQueryItem(name: "genre", value: genre)],
                             size: size, offset: offset)
    }

    /// `getAlbumList2` with `filter` (the list type and its arguments) and a clamped page.
    private func albumList2(_ filter: [URLQueryItem], size: Int, offset: Int) async throws -> [Album] {
        let body = try await subsonic("getAlbumList2", filter + page("size", size, offset) + folderItem)
        return kept((body.albumList2?.album ?? []).map { Mapping.album($0) })
    }

    /// A page's size and offset, never fewer than one item or before the start.
    private func page(_ sizeName: String, _ size: Int, _ offset: Int) -> [URLQueryItem] {
        [int(sizeName, max(1, size)), int("offset", max(0, offset))]
    }

    /// A genre's songs, `count` at a time from `offset`.
    public func songs(genre: String, count: Int, offset: Int) async throws -> [Song] {
        let body = try await subsonic("getSongsByGenre", [URLQueryItem(name: "genre", value: genre)] + page("count", count, offset)
                                      + folderItem)
        return kept((body.songsByGenre?.song ?? []).map(Mapping.song))
    }

    /// Every genre the server lists. A row with no name is dropped; missing counts read as 0 and the genre is marked
    /// `countsKnown == false`, so it is still shown.
    public func genres() async throws -> [Genre] {
        let body = try await subsonic("getGenres", folderItem)
        return (body.genres?.genre ?? []).compactMap { g in
            g.value.map { Genre(name: $0, songCount: g.songCount ?? 0, albumCount: g.albumCount ?? 0,
                                countsKnown: g.songCount != nil && g.albumCount != nil) }
        }
    }

    /// Everything starred. Scoped (Y3 fix): getStarred2 ignores `musicFolderId`, so only what the native API lists as
    /// starred in the scoped library is kept.
    public func starred() async throws -> Starred {
        let body = try await subsonic("getStarred2", folderItem)
        var starred = Starred(songs: kept((body.starred2?.song ?? []).map(Mapping.song)),
                              albums: kept((body.starred2?.album ?? []).map { Mapping.album($0) }),
                              artists: kept((body.starred2?.artist ?? []).map(Mapping.artist)))
        guard libraryScope != nil, !flavour.isAurral else { return starred }   // Round 29 D: Aurral is unscoped
        let songs = try await starredIds("api/song")
        let albums = try await starredIds("api/album")
        let artists = try await starredIds("api/artist")
        starred.songs.removeAll { !songs.contains($0.id) }
        starred.albums.removeAll { !albums.contains($0.id) }
        starred.artists.removeAll { !artists.contains($0.id) }
        return starred
    }

    /// Round 39 (owner, 2026-12-15, D582): everything starred in every library, whatever the scope. For the keep list
    /// read before a delete: a favourite in a library the player isn't scoped to still keeps its song. Throws when it
    /// can't be read (the delete then doesn't happen).
    public func starredInEveryLibrary() async throws -> Starred {
        let body = try await subsonic("getStarred2")
        return Starred(songs: kept((body.starred2?.song ?? []).map(Mapping.song)),
                       albums: kept((body.starred2?.album ?? []).map { Mapping.album($0) }),
                       artists: kept((body.starred2?.artist ?? []).map(Mapping.artist)))
    }

    private struct IdRow: Decodable { let id: String }

    /// The ids the native API lists as starred in the scoped library (at most 5,000).
    private func starredIds(_ path: String) async throws -> Set<String> {
        try refuseNative()
        let query = [URLQueryItem(name: "starred", value: "true"), int("_start", 0), int("_end", 5000)] + libraryItem
        let (data, _) = try await native(path, query)
        return Set(try Self.decode([IdRow].self, data).map(\.id))
    }

    public func album(id: String) async throws -> Album {
        let body = try await subsonic("getAlbum", [URLQueryItem(name: "id", value: id)])
        guard let album = body.album else { throw NavidromeError.api(code: 70, message: "album missing from response") }
        let mapped = Mapping.album(album, withSongs: true)
        guard flavour.isAurral else { return mapped }
        guard let fits = LibraryIds.album(mapped) else { throw NavidromeError.unexpectedData }   // Round 29 D (D369)
        return fits
    }

    /// One song by id (a request that just became Ready, D6).
    public func song(id: String) async throws -> Song {
        let body = try await subsonic("getSong", [URLQueryItem(name: "id", value: id)])
        guard let song = body.song else { throw NavidromeError.api(code: 70, message: "song missing from response") }
        guard let fits = kept([Mapping.song(song)]).first else { throw NavidromeError.unexpectedData }   // Round 29 D (D369)
        return fits
    }

    /// One song with what Now Playing's Song info shows (round 11 R9). No path.
    public func songDetails(id: String) async throws -> SongDetails {
        let body = try await subsonic("getSong", [URLQueryItem(name: "id", value: id)])
        guard let song = body.song else { throw NavidromeError.api(code: 70, message: "song missing from response") }
        return SongDetails(song)
    }

    public func artists() async throws -> [Artist] {
        let body = try await subsonic("getArtists", folderItem)
        return kept((body.artists?.index ?? []).flatMap { $0.artist ?? [] }.map(Mapping.artist))
    }

    public func artist(id: String) async throws -> (Artist, [Album]) {
        let body = try await subsonic("getArtist", [URLQueryItem(name: "id", value: id)])
        guard let artist = body.artist else { throw NavidromeError.api(code: 70, message: "artist missing from response") }
        guard let fits = kept([Mapping.artist(artist)]).first else { throw NavidromeError.unexpectedData }   // Round 29 D (D369)
        return (fits, kept((artist.album ?? []).map { Mapping.album($0) }))
    }

    public func playlists() async throws -> [Playlist] {
        let body = try await subsonic("getPlaylists")
        return kept((body.playlists?.playlist ?? []).map(Mapping.playlist))
    }

    public func playlist(id: String) async throws -> (Playlist, [Song]) {
        let body = try await subsonic("getPlaylist", [URLQueryItem(name: "id", value: id)])
        guard let playlist = body.playlist else { throw NavidromeError.unexpectedData }   // R37A fix round 1 (I2): never a synthetic "not found"
        guard let fits = kept([Mapping.playlist(playlist)]).first else { throw NavidromeError.unexpectedData }   // Round 29 D (D369)
        return (fits, kept((playlist.entry ?? []).map(Mapping.song)))
    }

    /// `search3`, in the scoped library (Y3's folder). Offsets page one section (round 12, Y1); a zero offset is left out.
    public func search(_ q: String, songCount: Int = 20, albumCount: Int = 10, artistCount: Int = 5,
                       songOffset: Int = 0, albumOffset: Int = 0, artistOffset: Int = 0) async throws -> LibrarySearchResult {
        var items = [URLQueryItem(name: "query", value: q), int("songCount", songCount),
                     int("albumCount", albumCount), int("artistCount", artistCount)]
        for (name, offset) in [("songOffset", songOffset), ("albumOffset", albumOffset), ("artistOffset", artistOffset)]
            where offset > 0 {
            items.append(int(name, offset))
        }
        let body = try await subsonic("search3", items + folderItem)
        let r = body.searchResult3
        return LibrarySearchResult(songs: kept((r?.song ?? []).map(Mapping.song)),
                                   albums: kept((r?.album ?? []).map { Mapping.album($0) }),
                                   artists: kept((r?.artist ?? []).map(Mapping.artist)))
    }

    /// `size` random songs (at most 500, the server's cap) from the scoped library.
    public func randomSongs(size: Int) async throws -> [Song] {
        let body = try await subsonic("getRandomSongs", [int("size", min(500, max(1, size)))] + folderItem)
        return kept((body.randomSongs?.song ?? []).map(Mapping.song))
    }

    public func extensions() async throws -> Set<String> {
        let body = try await subsonic("getOpenSubsonicExtensions")
        return Set((body.openSubsonicExtensions ?? []).map(\.name))
    }

    public func lyrics(songId: String) async throws -> Lyrics? {
        do {
            let body = try await subsonic("getLyricsBySongId", [URLQueryItem(name: "id", value: songId)])
            return Mapping.lyrics(body.lyricsList)
        } catch NavidromeError.api(code: 70, _) {
            return nil
        }
    }

    /// May be empty: needs the server's Last.fm agent.
    public func topSongs(artistName: String) async throws -> [Song] {
        let body = try await subsonic("getTopSongs", [URLQueryItem(name: "artist", value: artistName)])
        return kept((body.topSongs?.song ?? []).map(Mapping.song))
    }

    /// Round 27 P (owner, 2026-11-14): songs like `id` (a song, album or artist) for Automix, `getSimilarSongs2`
    /// (D282). Navidrome maps what its agents suggest to library songs only; `count` is held to the API's 1 to 500. May be
    /// empty (no agent answered); an absent list is empty.
    public func similarSongs(id: String, count: Int) async throws -> [Song] {
        let n = min(max(count, 1), 500)
        let body = try await subsonic("getSimilarSongs2", [URLQueryItem(name: "id", value: id),
                                                           URLQueryItem(name: "count", value: String(n))])
        return kept((body.similarSongs2?.song ?? []).map(Mapping.song))
    }

    // MARK: - URLs (usable from any context; auth comes from the latest session)

    /// Nil when no URL can be built on the active address (QC); the song then fails like any unreachable stream.
    /// Round 27 P (owner, 2026-11-14): `timeOffset` (whole seconds, never below 0) starts a conversion there, where the
    /// server advertises `transcodeOffset` (D278, D281); left out unless asked.
    public nonisolated func streamURL(songId: String, maxBitRate: Int?, format: String?, timeOffset: Int? = nil) -> URL? {
        var extra = [URLQueryItem(name: "id", value: songId)]
        if let maxBitRate { extra.append(URLQueryItem(name: "maxBitRate", value: String(maxBitRate))) }
        if let format { extra.append(URLQueryItem(name: "format", value: format)) }
        if let timeOffset { extra.append(URLQueryItem(name: "timeOffset", value: String(max(timeOffset, 0)))) }
        // Navidrome's estimate is exact for the original file, but ffmpeg's AAC and Opus run past it and the server cuts
        // the stream ("wrote more than the declared Content-Length"), so they go out chunked (D42, D45; TranscodeIT).
        // Round 27 P (owner item 11, D282): so does MP3: on the dev image MP3 192 and 128 of a VBR file were cut short
        // the same way (`TranscodeIT.mp3OfAVBRFileEndsAtItsLength`), a song ending early. Only the original keeps it.
        if format == nil || format == "raw" { extra.append(URLQueryItem(name: "estimateContentLength", value: "true")) }
        return Self.subsonicURL(endpoint: endpoint, session: session.withLock { $0 }, method: "stream",
                                extra: extra, password: credentials.password, clientName: clientName, flavour: flavour)
    }

    /// Nil when no URL can be built on the active address (QC); the art is skipped.
    public nonisolated func coverArtURL(id: String, size: Int) -> URL? {
        Self.subsonicURL(endpoint: endpoint, session: session.withLock { $0 }, method: "getCoverArt",
                         extra: [URLQueryItem(name: "id", value: id), URLQueryItem(name: "size", value: String(size))],
                         password: credentials.password, clientName: clientName, flavour: flavour)
    }

    // MARK: - Writes

    public func scrobble(songId: String, submission: Bool, at: Date?) async throws {
        var extra = [URLQueryItem(name: "id", value: songId),
                     URLQueryItem(name: "submission", value: submission ? "true" : "false")]
        // A time milliseconds can't hold (a damaged queue file) is left out rather than trapping: the server uses now.
        if let ms = at.map({ $0.timeIntervalSince1970 * 1000 }), ms.isFinite, abs(ms) < 1e15 {
            extra.append(URLQueryItem(name: "time", value: String(Int64(ms))))
        }
        _ = try await subsonic("scrobble", extra)
    }

    /// Stars ("likes") a song, album or artist by id.
    public func star(id: String) async throws {
        _ = try await subsonic("star", [URLQueryItem(name: "id", value: id)])
    }

    /// Removes a star.
    public func unstar(id: String) async throws {
        _ = try await subsonic("unstar", [URLQueryItem(name: "id", value: id)])
    }

    /// Stars an album (`albumId`; round 11 R7, verified on the dev Navidrome 0.64.2).
    public func star(albumId: String) async throws {
        _ = try await subsonic("star", [URLQueryItem(name: "albumId", value: albumId)])
    }

    public func unstar(albumId: String) async throws {
        _ = try await subsonic("unstar", [URLQueryItem(name: "albumId", value: albumId)])
    }

    /// Stars an artist (`artistId`; round 11 R7, verified on the dev Navidrome 0.64.2).
    public func star(artistId: String) async throws {
        _ = try await subsonic("star", [URLQueryItem(name: "artistId", value: artistId)])
    }

    public func unstar(artistId: String) async throws {
        _ = try await subsonic("unstar", [URLQueryItem(name: "artistId", value: artistId)])
    }

    // MARK: - Playlist writes (round 11 R8; only on the user's own, explicit action)

    /// A new playlist owned by the signed-in user, with `songIds` in order: the playlist as the server answers
    /// (Navidrome sends it back; nil from a server that doesn't).
    @discardableResult
    public func createPlaylist(name: String, songIds: [String]) async throws -> Playlist? {
        let body = try await subsonic("createPlaylist", [URLQueryItem(name: "name", value: name)]
                                      + songIds.map { URLQueryItem(name: "songId", value: $0) })
        return body.playlist.map(Mapping.playlist).flatMap { kept([$0]).first }
    }

    /// Renames (`name` non-nil), appends `adding` (repeats allowed) and removes the songs at `removingIndexes`
    /// (positions in the playlist before this call), in one request.
    public func updatePlaylist(id: String, name: String?, adding: [String], removingIndexes: [Int]) async throws {
        var extra = [URLQueryItem(name: "playlistId", value: id)]
        if let name { extra.append(URLQueryItem(name: "name", value: name)) }
        extra += adding.map { URLQueryItem(name: "songIdToAdd", value: $0) }
        extra += removingIndexes.map { int("songIndexToRemove", $0) }
        _ = try await subsonic("updatePlaylist", extra)
    }

    public func deletePlaylist(id: String) async throws {
        _ = try await subsonic("deletePlaylist", [URLQueryItem(name: "id", value: id)])
    }

    /// Quick scan (`fullScan=false`). `target` is `<libraryId>:<path relative to that library>`.
    /// At most one scan per target per 10 s; a debounced call returns without contacting the server.
    public func startScan(target: String?) async throws {
        try refuseNative()
        try await startScan(targets: target.map { [$0] } ?? [])
    }

    /// One quick scan of several targets (A12; Keep scans the folder a find left and the one it moved to).
    /// Empty: the whole library. Debounced per set of targets like `startScan(target:)`.
    public func startScan(targets: [String]) async throws {
        try refuseNative()
        let key = targets.joined(separator: "\u{1F}")
        let t = now()
        if let last = lastScan[key], t.timeIntervalSince(last) < Self.scanDebounce { return }
        var extra = [URLQueryItem(name: "fullScan", value: "false")]
        extra += targets.map { URLQueryItem(name: "target", value: $0) }
        _ = try await subsonic("startScan", extra)
        lastScan[key] = t   // only after success: a failed scan must be retryable immediately
    }

    public func scanStatus() async throws -> Bool {
        let body = try await subsonic("getScanStatus")
        return body.scanStatus?.scanning ?? false
    }

    // MARK: - Native API

    /// Which libraries a native read covers (round 12 Y3).
    public enum LibraryFilter: Sendable, Equatable {
        /// The client's scope (the main library), or every library when unscoped.
        case scoped
        /// Every library.
        case all
        /// These libraries (`library_id` repeated: Navidrome reads it as "any of").
        case only([Int])
    }

    private func items(_ filter: LibraryFilter) -> [URLQueryItem] {
        switch filter {
        case .scoped: libraryItem
        case .all: []
        case .only(let ids): ids.map { int("library_id", $0) }
        }
    }

    /// One page of the library via `/api/song`, of `libraries` (the scoped library by default); `end` is exclusive.
    /// Songs flagged `missing` are skipped.
    public func songsPage(start: Int, end: Int, sort: String = "id",
                          libraries: LibraryFilter = .scoped) async throws -> (songs: [Song], total: Int) {
        try refuseNative()
        let query = [int("_start", start), int("_end", end),
                     URLQueryItem(name: "_sort", value: sort), URLQueryItem(name: "_order", value: "ASC")]
            + items(libraries)
        let (data, response) = try await native("api/song", query)
        let rows = try Self.decode([NativeSong].self, data)
        let songs = rows.filter { $0.missing != true }.map(Mapping.song)
        // Without the header (a proxy dropped it), a full page means there may be more; a short one is the end.
        let total = Self.totalCount(response)
            ?? (rows.count < end - start ? start + rows.count : end + 1)
        return (songs, total)
    }

    /// The title at `offset` of the whole library in title order (nil past the end), and the song count: the A–Z
    /// index's seek (P2). Missing files count: they hold their place in the server's order.
    public func songTitle(at offset: Int) async throws -> SongTitleRow {
        try refuseNative()
        let query = [int("_start", offset), int("_end", offset + 1),
                     URLQueryItem(name: "_sort", value: "title"), URLQueryItem(name: "_order", value: "ASC")] + libraryItem
        let (data, response) = try await native("api/song", query)
        let rows = try Self.decode([NativeSong].self, data)
        let total = Self.totalCount(response)
        return SongTitleRow(title: rows.first.map { $0.title ?? "" }, total: total)
    }

    /// Round 45 LF (owner, 2026-12-22; D709): `count` titles from `offset` of the whole library in title order, one
    /// request: the A–Z seek reads aligned blocks of eight instead of one row a probe, so a large library's scan stays far
    /// under a Magpie server's 1,200 requests a minute. Fewer than `count` titles is the list's end. Missing files
    /// count, as in `songTitle(at:)`.
    public func songTitles(from offset: Int, count: Int) async throws -> SongTitleBlock {
        try refuseNative()
        let size = max(1, count)
        let query = [int("_start", offset), int("_end", offset + size),
                     URLQueryItem(name: "_sort", value: "title"), URLQueryItem(name: "_order", value: "ASC")] + libraryItem
        let (data, response) = try await native("api/song", query)
        let rows = try Self.decode([NativeSong].self, data)
        return SongTitleBlock(titles: rows.map { $0.title ?? "" }, total: Self.totalCount(response))
    }

    /// Round 45 LF (D709): `count` album names from `offset` in A–Z order, one request, for the seek's aligned blocks.
    /// Unlike `albumList`, no row is dropped (`kept`'s Aurral long-id filter, D369): only names are read here, never
    /// opened, and an offset must keep its place in the server's order, so a dropped row would shift every later offset
    /// and make a short block look like the list's end. The listing that follows a seek still uses `albumList`.
    public func albumNames(from offset: Int, count: Int) async throws -> [String] {
        let body = try await subsonic("getAlbumList2", [URLQueryItem(name: "type", value: AlbumListType.alphabeticalByName.rawValue)]
                                      + page("size", count, offset) + folderItem)
        return (body.albumList2?.album ?? []).map { Mapping.album($0).name }
    }

    /// One library folder's songs as read, and whether that is all of them.
    public struct LibrarySongs: Sendable, Equatable {
        public var songs: [Song]
        /// False when the read stopped at the page limit with more songs left: the list is partial (FM2: a song not
        /// in it may still be in the library).
        public var complete: Bool

        public init(songs: [Song], complete: Bool) { self.songs = songs; self.complete = complete }
    }

    /// Every song of one library folder (the Finds shelf, Task 6.2a), via `/api/song?library_id=`. Rows of
    /// another library are dropped too, in case a server ignores the filter; at most `maxPages` pages (100,000
    /// songs by default), and `complete` says whether that was all (security FM2: never a silent cap).
    public func songs(inLibrary libraryId: Int, pageSize: Int = 500, maxPages: Int = 200) async throws -> LibrarySongs {
        try refuseNative()
        var songs: [Song] = [], seen = Set<String>(), start = 0
        for _ in 0..<maxPages {
            let query = [int("library_id", libraryId), int("_start", start), int("_end", start + pageSize),
                         URLQueryItem(name: "_sort", value: "id"), URLQueryItem(name: "_order", value: "ASC")]
            let (data, response) = try await native("api/song", query)
            let rows = try Self.decode([NativeSong].self, data)
            for song in rows.filter({ $0.missing != true && $0.libraryId == libraryId }).map(Mapping.song)
            where seen.insert(song.id).inserted {
                songs.append(song)
            }
            start += pageSize
            let total = Self.totalCount(response)
            if rows.count < pageSize || total.map({ start >= $0 }) == true { return LibrarySongs(songs: songs, complete: true) }
        }
        return LibrarySongs(songs: songs, complete: false)
    }

    /// Songs with this MusicBrainz recording id (`/api/song?mbz_recording_id=`, verified on 0.64.2), outside
    /// `excludingLibrary`. Exact id matches only; missing rows dropped.
    public func songs(recordingMBID: MBID, excludingLibrary: Int?) async throws -> [Song] {
        try refuseNative()
        return try await recordingRows(recordingMBID).filter { excludingLibrary == nil || $0.libraryId != excludingLibrary }
            .map(Mapping.song)
    }

    /// Keep (A3): the recording's songs in library `libraryId` under `folder` (relative to that library, compared
    /// component by component), i.e. where a kept find moved, never the owner's own copy on another release.
    public func songs(recordingMBID: MBID, inLibrary libraryId: Int, under folder: String) async throws -> [Song] {
        try refuseNative()
        // Split and compared on bytes (security FL1): a combining mark after `/` can't hide a component.
        let components = { (p: String) in p.utf8.split(separator: UInt8(ascii: "/")).map(Array.init) }
        let prefix = components(folder)
        return try await recordingRows(recordingMBID).filter { row in
            guard row.libraryId == libraryId, !prefix.isEmpty, let parts = row.path.map(components),
                  parts.count > prefix.count else {
                return false
            }
            return Array(parts.prefix(prefix.count)) == prefix
        }.map(Mapping.song)
    }

    /// Y5 (item 9.2): songs whose title contains `title` (`/api/song?title=`), in library `libraryId` under `folder`
    /// (compared on bytes, as above), with their path relative to the library. For matching a find whose files carry
    /// no MusicBrainz tags, by Lidarr's file path or by title + artist + duration; never outside the artist's folder.
    public func songs(titled title: String, inLibrary libraryId: Int, under folder: String) async throws
        -> [(song: Song, path: String)] {
        try refuseNative()
        let components = { (p: String) in p.utf8.split(separator: UInt8(ascii: "/")).map(Array.init) }
        let prefix = components(folder)
        guard !prefix.isEmpty, !title.isEmpty else { return [] }
        let query = [URLQueryItem(name: "title", value: title), int("_start", 0), int("_end", 100),
                     URLQueryItem(name: "_sort", value: "id"), URLQueryItem(name: "_order", value: "ASC")]
        let (data, _) = try await native("api/song", query)
        return try Self.decode([NativeSong].self, data).compactMap { row in
            guard row.missing != true, row.libraryId == libraryId, let path = row.path,
                  components(path).count > prefix.count, Array(components(path).prefix(prefix.count)) == prefix else { return nil }
            return (Mapping.song(row), path)
        }
    }

    private func recordingRows(_ recording: MBID) async throws -> [NativeSong] {
        try refuseNative()
        let query = [URLQueryItem(name: "mbz_recording_id", value: recording.rawValue), int("_start", 0), int("_end", 50),
                     URLQueryItem(name: "_sort", value: "id"), URLQueryItem(name: "_order", value: "ASC")]
        let (data, _) = try await native("api/song", query)
        return try Self.decode([NativeSong].self, data)
            .filter { $0.missing != true && $0.mbzRecordingID.flatMap { MBID($0) } == recording }
    }

    /// Every artist whatever their role (album artists and track-only artists; R11 "Album artists only" off), by
    /// name, via `/api/artist` without a role filter, a page at a time up to `maxPages`. Rows flagged `missing` (no
    /// files left) are skipped. On the dev Navidrome 0.64.2, `role=albumartist` gives what `getArtists` gives.
    public func allArtists(pageSize: Int = 500, maxPages: Int = 200) async throws -> [Artist] {
        try refuseNative()
        var artists: [Artist] = [], seen = Set<String>(), start = 0
        for _ in 0..<maxPages {
            let query = [int("_start", start), int("_end", start + pageSize),
                         URLQueryItem(name: "_sort", value: "name"), URLQueryItem(name: "_order", value: "ASC")] + libraryItem
            let (data, response) = try await native("api/artist", query)
            let rows = try Self.decode([NativeArtist].self, data)
            for row in rows where row.missing != true && seen.insert(row.id).inserted {
                artists.append(Mapping.artist(row))
            }
            start += pageSize
            let total = Self.totalCount(response)
            if rows.count < pageSize || total.map({ start >= $0 }) == true { break }
        }
        return artists
    }

    /// Round 15 C4 (D141): albums `start..<end` of any of `genreIds`, in `query`'s order and narrowed by its text
    /// (Navidrome's full-text `name` filter: album and artist) and Favourites only, via `/api/album` in the scoped
    /// libraries; `end` is exclusive. Albums flagged `missing` are left out. Verified on the dev Navidrome 0.64.2:
    /// repeated `genre_id` is "any of", the six sort keys, and `random` with a `seed` is the same order every page.
    public func albumsPage(_ query: GenreAlbumQuery, genreIds: [String], start: Int, end: Int) async throws -> GenreAlbumPage {
        try refuseNative()
        let (sort, order): (String, String?) = switch query.sort {
        case .name: ("name", "ASC")
        case .artist: ("artist", "ASC")
        case .newest: ("max_year", "DESC")
        case .oldest: ("max_year", "ASC")
        case .recentlyAdded: ("recently_added", "DESC")
        case .mostPlayed: ("play_count", "DESC")
        case .random: ("random", nil)
        }
        // `missing=false`: albums whose files are gone are left out by the server, so the count matches the rows.
        var items = [int("_start", start), int("_end", end), URLQueryItem(name: "_sort", value: sort),
                     URLQueryItem(name: "missing", value: "false")]
        if let order { items.append(URLQueryItem(name: "_order", value: order)) }
        if query.sort == .random { items.append(int("seed", query.seed)) }
        items += genreIds.map { URLQueryItem(name: "genre_id", value: $0) }
        if let text = query.text { items.append(URLQueryItem(name: "name", value: text)) }
        if query.favouritesOnly { items.append(URLQueryItem(name: "starred", value: "true")) }
        // Navidrome reads any value of it as `play_count > 0` (v0.63.2 `recentlyPlayedFilter`).
        if query.playedOnly { items.append(URLQueryItem(name: "recently_played", value: "true")) }
        let (data, response) = try await native("api/album", items + libraryItem)
        let rows = try Self.decode([NativeAlbum].self, data)
        // Without the header (a proxy dropped it), a full page means there may be more; a short one is the end.
        let total = Self.totalCount(response)
            ?? (rows.count < end - start ? start + rows.count : end + 1)
        return GenreAlbumPage(albums: rows.filter { $0.missing != true }.map(Mapping.album), total: total)
    }

    /// Round 15 C4: every genre's native id by name (`/api/genre`, at most 5,000), for `albumsPage`.
    public func genreIds() async throws -> [String: String] {
        try refuseNative()
        let query = [int("_start", 0), int("_end", 5000), URLQueryItem(name: "_sort", value: "name"),
                     URLQueryItem(name: "_order", value: "ASC")]
        let (data, _) = try await native("api/genre", query)
        var ids: [String: String] = [:]
        for row in try Self.decode([NativeGenre].self, data) {
            if let name = row.name, ids[name] == nil { ids[name] = row.id }
        }
        return ids
    }

    /// The library folders and their paths as Navidrome sees them (`/api/library`; B6, G2). Some versions
    /// answer 403 to non-admin accounts (`NavidromeError.http(status: 403)`).
    public func libraries() async throws -> [NavidromeLibrary] {
        try refuseNative()
        let (data, _) = try await native("api/library", [])
        return try Self.decode([NativeLibrary].self, data).map { NavidromeLibrary(id: $0.id, name: $0.name ?? "", path: $0.path) }
    }

    /// A GET on the native API with the session's JWT; keeps a refreshed token. Throws for a non-2xx answer.
    /// Round 29 B (D360): internal, for `nativePlaylists()` in its own file (a marked overlap with round 29 D).
    func native(_ path: String, _ query: [URLQueryItem]) async throws -> (Data, HTTPURLResponse) {
        try refuseNative()
        let (data, response) = try await authorized({ s in
            guard let url = self.endpoint.url(s.base ?? self.endpoint.bases[0], path: path, query: query) else {
                throw URLError(.badURL)
            }
            var request = URLRequest(url: url)
            request.setValue("Bearer \(s.login?.jwt ?? "")", forHTTPHeaderField: "X-ND-Authorization")
            return request
        }, isExpired: { _, r in r.statusCode == 401 })
        guard (200..<300).contains(response.statusCode) else {
            throw Self.failure(status: response.statusCode, data, refusals: [401])
        }
        if let refreshed = response.value(forHTTPHeaderField: "X-ND-Authorization")?
            .replacingOccurrences(of: "Bearer ", with: ""), !refreshed.isEmpty {
            session.withLock { $0.login?.jwt = refreshed }
        }
        return (data, response)
    }
}

private extension UInt8 {
    var isASCIIWhitespace: Bool { self == 0x20 || self == 0x09 || self == 0x0A || self == 0x0D }
}

/// Round 45 LF (D709): up to eight titles in title order from an offset (`NavidromeClient.songTitles(from:count:)`) and the
/// song count when the server sent it.
public struct SongTitleBlock: Sendable, Equatable {
    public var titles: [String]
    public var total: Int?

    public init(titles: [String], total: Int?) { self.titles = titles; self.total = total }
}

/// One row of the library in title order (`NavidromeClient.songTitle(at:)`): its title, nil past the end, and the
/// song count when the server sent it.
public struct SongTitleRow: Sendable, Equatable {
    public var title: String?
    public var total: Int?

    public init(title: String?, total: Int?) { self.title = title; self.total = total }
}
