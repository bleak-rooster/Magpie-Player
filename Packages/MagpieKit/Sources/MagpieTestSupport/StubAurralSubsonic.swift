import CryptoKit
import Foundation
import MagpieCore
import os

/// Round 29 D (owner, 2026-11-23): a stub of Aurral 3's Subsonic library (`/rest/:method`, v3.0.1
/// `backend/routes/subsonic.ts`, plan §2.2) for tests, in process. Never the owner's Aurral: it answers only its own
/// host (`nas.local` by default) and fails every other request without answering it (it is still recorded, so a test
/// can prove nothing was asked of another host). (D369, D370, D372, D373, D374)
///
/// Like Aurral 3.0.1: protocol `1.16.1`; token auth `u` + `t` = md5(password + `s`) or `u` + `p`; `apiKey` refused
/// (42); `t` with `p` refused (43); a client protocol above 1.16 refused (30); an unauthenticated `ping` answers a
/// `failed` body with code 10 at HTTP 200; a wrong token is 40. Ids are `<kind>:<key>`. Playlists carry their Aurral
/// owner's username; an admin may delete anyone's (Magpie must not). `getCoverArt` 302-redirects to Aurral's own
/// `/api/image-proxy/<key>` (or wherever `coverRedirect` says). `setRateLimited` answers every request 429 with
/// `Retry-After` and a plain-text body. Methods Aurral doesn't implement answer "Unsupported request".
public final class StubAurralSubsonic: HTTPTransport, @unchecked Sendable {
    public static let defaultUsername = "jordan"
    public static let defaultPassword = "test-password-not-real"
    public static let defaultBase = URL(string: "http://nas.local:3001")!

    public struct User: Sendable {
        public var username: String
        public var password: String
        public var admin: Bool
        public init(username: String, password: String, admin: Bool) {
            self.username = username; self.password = password; self.admin = admin
        }
    }

    public struct Playlist: Sendable {
        public var id: String
        public var name: String
        public var owner: String
        public var songIds: [String]
        public init(id: String, name: String, owner: String, songIds: [String] = []) {
            self.id = id; self.name = name; self.owner = owner; self.songIds = songIds
        }
    }

    public struct SongRow: Sendable {
        public var id: String
        public var title: String
        public var albumId: String
        public var artistId: String
        public init(id: String, title: String, albumId: String = "album:al1", artistId: String = "artist:a1") {
            self.id = id; self.title = title; self.albumId = albumId; self.artistId = artistId
        }
    }

    private struct State {
        var users = [User(username: StubAurralSubsonic.defaultUsername, password: StubAurralSubsonic.defaultPassword, admin: true),
                     User(username: "sam", password: "sam-password-not-real", admin: false)]
        var songs = [SongRow(id: "song:s1", title: "First Light"), SongRow(id: "song:s2", title: "Second Wind")]
        var playlists = [Playlist(id: "flow:f1", name: "Chill", owner: StubAurralSubsonic.defaultUsername, songIds: ["song:s1"]),
                         Playlist(id: "shared:p1", name: "Road Trip", owner: StubAurralSubsonic.defaultUsername,
                                  songIds: ["song:s1", "song:s2"]),
                         Playlist(id: "shared:p2", name: "Indie Picks", owner: "sam", songIds: ["song:s2"])]
        var starred: Set<String> = []
        var nextPlaylist = 3
        var rateLimited = false
        var rateLimitHeader: String?
        var down = false
        var coverRedirect: String? = "/api/image-proxy/0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef.jpg"
        var extensions = ["formPost", "topSongsByArtistId", "songLyrics", "transcodeOffset", "indexBasedQueue"]
        /// Extra raw rows answered by `getAlbum` (a test's hostile ids).
        var extraAlbumSongs = Data("[]".utf8)
        var requests: [URLRequest] = []
    }

    public let base: URL
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(base: URL = StubAurralSubsonic.defaultBase) { self.base = base }

    // MARK: - Set-up

    public func setUsers(_ users: [User]) { state.withLock { $0.users = users } }
    public func setSongs(_ songs: [SongRow]) { state.withLock { $0.songs = songs } }
    public func setPlaylists(_ playlists: [Playlist]) { state.withLock { $0.playlists = playlists } }
    /// Every request is answered 429 with `Retry-After: <value>` (nil: the header left out) until cleared.
    public func setRateLimited(retryAfter: String?) {
        state.withLock { $0.rateLimited = true; $0.rateLimitHeader = retryAfter }
    }
    public func clearRateLimit() { state.withLock { $0.rateLimited = false } }
    public func setDown(_ on: Bool) { state.withLock { $0.down = on } }
    /// Where `getCoverArt` redirects (a path or an absolute URL); nil answers the picture itself.
    public func setCoverRedirect(_ location: String?) { state.withLock { $0.coverRedirect = location } }
    public func setExtensions(_ names: [String]) { state.withLock { $0.extensions = names } }
    public func setExtraAlbumSongs(_ rows: [[String: Any]]) {
        let data = (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8)
        state.withLock { $0.extraAlbumSongs = data }
    }

    // MARK: - What was asked

    public var requests: [URLRequest] { state.withLock { $0.requests } }
    public var playlists: [Playlist] { state.withLock { $0.playlists } }
    public var starred: Set<String> { state.withLock { $0.starred } }
    /// The `/rest` methods asked for, in order.
    public var methods: [String] {
        requests.compactMap { r in
            guard let path = r.url?.path, let range = path.range(of: "/rest/") else { return nil }
            return String(path[range.upperBound...])
        }
    }

    // MARK: - Serving

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let snapshot = state.withLock { s -> State in
            s.requests.append(request)
            return s
        }
        guard let url = request.url, url.host?.lowercased() == base.host?.lowercased(), url.port == base.port else {
            throw URLError(.cannotFindHost)   // never anywhere else
        }
        if snapshot.down { throw URLError(.cannotConnectToHost) }
        if snapshot.rateLimited {
            var headers = ["Content-Type": "text/plain"]
            if let value = snapshot.rateLimitHeader { headers["Retry-After"] = value }
            return Self.reply(url, 429, Data("Too many requests, please try again later.".utf8), headers)
        }
        let path = url.path
        if path.hasPrefix("/api/image-proxy/") {
            return Self.reply(url, 200, Data([0xFF, 0xD8, 0xFF, 0xE0]), ["Content-Type": "image/jpeg"])
        }
        guard let range = path.range(of: "/rest/") else { return Self.reply(url, 404, Data(), [:]) }
        let method = String(path[range.upperBound...])
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        // Auth, in Aurral's order (`validateRequest`, `authenticate`).
        if value("apiKey") != nil { return Self.failed(url, 42, "API key authentication is not supported") }
        let username = value("u")
        if username == nil {
            return Self.failed(url, 10, "Required parameter is missing")
        }
        if value("t") != nil, value("p") != nil { return Self.failed(url, 43, "Multiple conflicting authentication mechanisms") }
        if let v = value("v"), Self.isNewer(v) { return Self.failed(url, 30, "Incompatible Subsonic REST protocol version") }
        guard let user = snapshot.users.first(where: { $0.username == username }) else {
            return Self.failed(url, 40, "Wrong username or password")
        }
        if let t = value("t"), let s = value("s") {
            guard t == Self.md5Hex(user.password + s) else { return Self.failed(url, 40, "Wrong username or password") }
        } else if let p = value("p") {
            guard p == user.password else { return Self.failed(url, 40, "Wrong username or password") }
        } else {
            return Self.failed(url, 10, "Required parameter is missing")
        }
        return answer(method, url: url, user: user, items: items, snapshot: snapshot)
    }

    private func answer(_ method: String, url: URL, user: User, items: [URLQueryItem],
                        snapshot: State) -> (Data, HTTPURLResponse) {
        let id = items.first { $0.name == "id" }?.value, name = items.first { $0.name == "name" }?.value
        let playlistId = items.first { $0.name == "playlistId" }?.value
        let songIds = items.filter { $0.name == "songId" }.compactMap(\.value)
        let adding = items.filter { $0.name == "songIdToAdd" }.compactMap(\.value)
        let starIds = items.filter { ["id", "albumId", "artistId"].contains($0.name) }.compactMap(\.value)
        func song(_ row: SongRow) -> [String: Any] {
            ["id": row.id, "title": row.title, "album": "Album One", "albumId": row.albumId, "artist": "Artist One",
             "artistId": row.artistId, "duration": 200, "coverArt": "art-album:al1", "suffix": "flac",
             "starred": snapshot.starred.contains(row.id) ? "2026-11-23T10:00:00Z" : NSNull()]
                .filter { !($0.value is NSNull) }
        }
        func playlist(_ p: Playlist, entries: Bool) -> [String: Any] {
            var o: [String: Any] = ["id": p.id, "name": p.name, "owner": p.owner, "public": false,
                                    "songCount": p.songIds.count, "duration": 200 * p.songIds.count]
            if entries { o["entry"] = p.songIds.compactMap { id in snapshot.songs.first { $0.id == id } }.map(song) }
            return o
        }
        switch method {
        case "ping":
            return Self.ok(url, [:])
        case "getUser":
            return Self.ok(url, ["user": ["username": user.username, "adminRole": user.admin, "playlistRole": true,
                                          "streamRole": true, "folder": [1]]])
        case "getOpenSubsonicExtensions":
            return Self.ok(url, ["openSubsonicExtensions": snapshot.extensions.map { ["name": $0, "versions": [1]] }])
        case "getMusicFolders":
            return Self.ok(url, ["musicFolders": ["musicFolder": [["id": 1, "name": "Library"]]]])
        case "getArtists":
            return Self.ok(url, ["artists": ["index": [["name": "A", "artist": [["id": "artist:a1", "name": "Artist One",
                                                                                 "albumCount": 1]]]]]])
        case "getAlbum":
            let extra = (try? JSONSerialization.jsonObject(with: snapshot.extraAlbumSongs)) as? [[String: Any]] ?? []
            let rows = snapshot.songs.map(song) + extra
            return Self.ok(url, ["album": ["id": id ?? "", "name": "Album One", "artist": "Artist One",
                                           "artistId": "artist:a1", "songCount": rows.count, "song": rows]])
        case "getAlbumList2":
            return Self.ok(url, ["albumList2": ["album": [["id": "album:al1", "name": "Album One", "artist": "Artist One"]]]])
        case "getSong":
            guard let row = snapshot.songs.first(where: { $0.id == id }) else {
                return Self.failed(url, 70, "Song not found")
            }
            return Self.ok(url, ["song": song(row)])
        case "search3":
            // Round 29 P (D386): a page from `songOffset`, at most `songCount` (every song when not asked), as Aurral pages.
            let offset = items.first { $0.name == "songOffset" }?.value.flatMap { Int($0) } ?? 0
            let count = items.first { $0.name == "songCount" }?.value.flatMap { Int($0) } ?? snapshot.songs.count
            let page = snapshot.songs.dropFirst(max(0, offset)).prefix(max(0, count))
            return Self.ok(url, ["searchResult3": ["song": page.map(song)]])
        case "getPlaylists":
            let visible = snapshot.playlists.filter { user.admin || $0.owner == user.username }
            return Self.ok(url, ["playlists": ["playlist": visible.map { playlist($0, entries: false) }]])
        case "getPlaylist":
            guard let p = snapshot.playlists.first(where: { $0.id == id }) else {
                return Self.failed(url, 70, "Playlist not found")
            }
            return Self.ok(url, ["playlist": playlist(p, entries: true)])
        case "createPlaylist":
            let made = state.withLock { s -> Playlist in
                let p = Playlist(id: "shared:p\(s.nextPlaylist)", name: name ?? "", owner: user.username,
                                 songIds: songIds)
                s.nextPlaylist += 1
                s.playlists.append(p)
                return p
            }
            return Self.ok(url, ["playlist": playlist(made, entries: true)])
        case "updatePlaylist":
            let found = state.withLock { s -> Bool in
                guard let i = s.playlists.firstIndex(where: { $0.id == playlistId && $0.id.hasPrefix("shared:") })
                else { return false }
                if let name = name { s.playlists[i].name = name }
                s.playlists[i].songIds += adding
                return true
            }
            return found ? Self.ok(url, [:]) : Self.failed(url, 70, "Playlist not found")
        case "deletePlaylist":
            // Like Aurral 3.0.1: an admin may delete anyone's static playlist (Magpie must not ask).
            let found = state.withLock { s -> Bool in
                guard let i = s.playlists.firstIndex(where: { $0.id == id && $0.id.hasPrefix("shared:") }),
                      user.admin || s.playlists[i].owner == user.username else { return false }
                s.playlists.remove(at: i)
                return true
            }
            return found ? Self.ok(url, [:]) : Self.failed(url, 70, "Playlist not found")
        case "star":
            state.withLock { s in for id in starIds { s.starred.insert(id) } }
            return Self.ok(url, [:])
        case "unstar":
            state.withLock { s in for id in starIds { s.starred.remove(id) } }
            return Self.ok(url, [:])
        case "getStarred2":
            return Self.ok(url, ["starred2": ["song": snapshot.songs.filter { snapshot.starred.contains($0.id) }.map(song)]])
        case "scrobble":
            return Self.ok(url, [:])
        case "stream", "download":
            return Self.reply(url, 200, Data(repeating: 0x49, count: 64), ["Content-Type": "audio/flac"])
        case "getCoverArt":
            if let location = snapshot.coverRedirect { return Self.reply(url, 302, Data(), ["Location": location]) }
            return Self.reply(url, 200, Data([0xFF, 0xD8, 0xFF, 0xE0]), ["Content-Type": "image/jpeg"])
        default:
            return Self.failed(url, 0, "Unsupported request")
        }
    }

    // MARK: - Answers

    static func md5Hex(_ s: String) -> String {
        Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A client protocol above 1.16.x (Aurral refuses it with 30).
    static func isNewer(_ version: String) -> Bool {
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        let major = parts.first ?? 0, minor = parts.count > 1 ? parts[1] : 0
        return major > 1 || (major == 1 && minor > 16)
    }

    private static func ok(_ url: URL, _ body: [String: Any]) -> (Data, HTTPURLResponse) {
        var envelope = body
        envelope["status"] = "ok"; envelope["version"] = "1.16.1"; envelope["type"] = "aurral"; envelope["openSubsonic"] = true
        return json(url, ["subsonic-response": envelope])
    }

    private static func failed(_ url: URL, _ code: Int, _ message: String) -> (Data, HTTPURLResponse) {
        json(url, ["subsonic-response": ["status": "failed", "version": "1.16.1", "type": "aurral", "openSubsonic": true,
                                         "error": ["code": code, "message": message]]])
    }

    private static func json(_ url: URL, _ object: [String: Any]) -> (Data, HTTPURLResponse) {
        reply(url, 200, (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), ["Content-Type": "application/json"])
    }

    private static func reply(_ url: URL, _ status: Int, _ body: Data, _ headers: [String: String]) -> (Data, HTTPURLResponse) {
        (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
    }
}
