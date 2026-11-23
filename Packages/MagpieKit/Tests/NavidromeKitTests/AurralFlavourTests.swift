import CryptoKit
import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
import os
@testable import NavidromeKit

/// Round 29 D (owner, 2026-11-23): Magpie's Subsonic client on Aurral 3's `/rest` (D369–D372, D374). Everything runs
/// against `StubAurralSubsonic` (Aurral 3.0.1's shapes, plan §2.2) or a `MockTransport`; nothing leaves the process.

/// Records each request's cap (nil: sent uncapped) on its way to `inner`.
final class CapRecorder: HTTPTransport, @unchecked Sendable {
    let inner: HTTPTransport
    private let caps = OSAllocatedUnfairLock<[(String, Int?)]>(initialState: [])
    init(_ inner: HTTPTransport) { self.inner = inner }
    var recorded: [(path: String, cap: Int?)] { caps.withLock { $0.map { ($0.0, $0.1) } } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        caps.withLock { $0.append((request.url?.path ?? "", nil)) }
        return try await inner.send(request)
    }

    func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        caps.withLock { $0.append((request.url?.path ?? "", maxBytes)) }
        let (data, response) = try await inner.send(request)
        guard data.count <= maxBytes else { throw ResponseTooLarge() }
        return (data, response)
    }
}

func aurralClient(_ stub: StubAurralSubsonic = StubAurralSubsonic(),
                  username: String = StubAurralSubsonic.defaultUsername,
                  password: String = StubAurralSubsonic.defaultPassword,
                  transport: HTTPTransport? = nil) -> NavidromeClient {
    NavidromeClient(endpoint: ServerEndpoint(bases: [stub.base]),
                    credentials: NavidromeCredentials(username: "unused", password: "unused"),
                    transport: transport ?? stub, flavour: .aurral(username: username, password: password))
}

private func md5(_ s: String) -> String { Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }

private func items(_ url: URL?) -> [URLQueryItem] {
    url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
}

private func value(_ url: URL?, _ name: String) -> String? { items(url).first { $0.name == name }?.value }

/// One native (non-Subsonic) call each: Aurral's `/rest` has none of them.
enum NativeCall: String, CaseIterable, Sendable {
    case songsPage, songTitle, songsInLibrary, songsByRecording, songsByRecordingUnder, songsTitled, allArtists, albumsPage,
         genreIds, libraries, startScanTarget, startScanTargets

    func run(_ c: NavidromeClient) async throws {
        let mbid = MBID("0d6d3a1b-2a3b-4c5d-8e9f-0a1b2c3d4e5f")!
        switch self {
        case .songsPage: _ = try await c.songsPage(start: 0, end: 50)
        case .songTitle: _ = try await c.songTitle(at: 3)
        case .songsInLibrary: _ = try await c.songs(inLibrary: 2)
        case .songsByRecording: _ = try await c.songs(recordingMBID: mbid, excludingLibrary: nil)
        case .songsByRecordingUnder: _ = try await c.songs(recordingMBID: mbid, inLibrary: 1, under: "Artist")
        case .songsTitled: _ = try await c.songs(titled: "Song", inLibrary: 1, under: "Artist")
        case .allArtists: _ = try await c.allArtists()
        case .albumsPage: _ = try await c.albumsPage(GenreAlbumQuery(genres: ["Jazz"], sort: .name), genreIds: ["g1"], start: 0, end: 50)
        case .genreIds: _ = try await c.genreIds()
        case .libraries: _ = try await c.libraries()
        case .startScanTarget: try await c.startScan(target: "1:Artist")
        case .startScanTargets: try await c.startScan(targets: [])
        }
    }
}

@Suite struct AurralFlavourTests {
    @Test func navidromeFlavour_unchanged() async throws {
        // The default is Navidrome, and it still signs in at `auth/login` with the server's token (every other
        // NavidromeKit suite runs on this default too).
        let (client, transport) = makeClient()
        #expect(client.flavour == .navidrome)
        _ = try await client.connect()
        #expect(transport.requests.map { $0.url?.path ?? "" } == ["/navidrome/rest/ping", "/navidrome/auth/login"])
        let stream = client.streamURL(songId: "s1", maxBitRate: nil, format: nil)
        #expect(value(stream, "s") == "fakesalt")
        // A 429 stays Navidrome's `http(429)` (D325's handling unchanged).
        transport.stub(pathSuffix: "/rest/getAlbum", status: 429, body: Data(), headers: ["Retry-After": "30"])
        await #expect(throws: NavidromeError.http(status: 429)) { try await client.album(id: "al-1") }
    }

    @Test func aurral_connectPingsThenGetUser() async throws {
        let stub = StubAurralSubsonic()
        let recorder = CapRecorder(stub)
        let client = aurralClient(stub, transport: recorder)
        let login = try await client.connect()
        #expect(stub.methods == ["ping", "ping", "getUser"])
        #expect(!stub.requests.contains { $0.url?.path.contains("auth/login") == true })
        // The first ping is bare (no credentials before the address proves to be a library).
        #expect(value(stub.requests[0].url, "u") == nil && value(stub.requests[0].url, "t") == nil)
        #expect(value(stub.requests[1].url, "u") == "jordan")
        #expect(value(stub.requests[2].url, "username") == "jordan")
        #expect(login.isAdmin)
        #expect(login.username == "jordan")
        #expect(login.jwt.isEmpty)
        // Capped: pings 16 KiB, getUser 64 KiB (D371).
        #expect(recorder.recorded.map(\.cap) == [NavidromeClient.pingMaxBytes, NavidromeClient.pingMaxBytes,
                                                 NavidromeClient.loginMaxBytes])
    }

    @Test func aurral_nonAdminReadsAsNotAdmin() async throws {
        let client = aurralClient(username: "sam", password: "sam-password-not-real")
        #expect(try await client.connect().isAdmin == false)
    }

    @Test func aurral_libraryReadsUncapped() async throws {
        let stub = StubAurralSubsonic()
        let recorder = CapRecorder(stub)
        let client = aurralClient(stub, transport: recorder)
        _ = try await client.connect()
        _ = try await client.artists()
        _ = try await client.album(id: "album:al1")
        #expect(recorder.recorded.suffix(2).map(\.cap) == [nil, nil])
    }

    @Test func aurral_neverSendsP() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        _ = try await client.artists()
        _ = try await client.search("first")
        try await client.star(id: "song:s1")
        try await client.scrobble(songId: "song:s1", submission: true, at: nil)
        let urls = stub.requests.compactMap(\.url) + [client.streamURL(songId: "song:s1", maxBitRate: nil, format: nil),
                                                       client.coverArtURL(id: "art-album:al1", size: 300)].compactMap { $0 }
        #expect(urls.count == stub.requests.count + 2)
        for url in urls {
            #expect(!items(url).contains { $0.name.lowercased() == "p" })
            #expect(!url.absoluteString.contains(StubAurralSubsonic.defaultPassword))
        }
    }

    @Test func aurral_neverSendsApiKey() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        _ = try await client.playlists()
        let urls = stub.requests.compactMap(\.url) + [client.streamURL(songId: "song:s1", maxBitRate: 320, format: "mp3")!]
        for url in urls { #expect(!items(url).contains { $0.name.lowercased() == "apikey" }) }
        #expect(stub.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    @Test func aurral_tokenIsMd5OfPasswordAndSalt() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        _ = try await client.album(id: "album:al1")
        let authed = stub.requests.dropFirst()   // the bare ping carries none
        #expect(authed.count == 3)
        for request in authed {
            let s = try #require(value(request.url, "s"))
            #expect(value(request.url, "u") == "jordan")
            #expect(value(request.url, "t") == md5(StubAurralSubsonic.defaultPassword + s))
            #expect(value(request.url, "v") == "1.16.1")
        }
        let stream = try #require(client.streamURL(songId: "song:s1", maxBitRate: nil, format: nil))
        #expect(value(stream, "t") == md5(StubAurralSubsonic.defaultPassword + (value(stream, "s") ?? "")))
    }

    @Test func aurral_saltFreshPerURL() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        _ = try await client.artists()
        _ = try await client.artists()
        let salts = stub.requests.dropFirst().compactMap { value($0.url, "s") }
            + (0..<3).compactMap { _ in value(client.streamURL(songId: "song:s1", maxBitRate: nil, format: nil), "s") }
            + (0..<3).compactMap { _ in value(client.coverArtURL(id: "art-album:al1", size: 300), "s") }
        #expect(salts.count == 10)
        #expect(Set(salts).count == salts.count)
        #expect(salts.allSatisfy { $0.count == 12 })
    }

    @Test(arguments: NativeCall.allCases)
    func aurral_nativeMethodsThrowBeforeSending(_ call: NativeCall) async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        await #expect(throws: NavidromeError.notOnThisServer) { try await call.run(client) }
        #expect(stub.requests.isEmpty)
    }

    @Test func aurral_starredReadsNoNativeList() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        client.setLibraryScope(2)   // Aurral keeps one library: a scope is ignored
        _ = try await client.connect()
        try await client.star(id: "song:s1")
        let starred = try await client.starred()
        #expect(starred.songs.map(\.id) == ["song:s1"])
        #expect(!stub.requests.contains { $0.url?.path.contains("/api/") == true })
        #expect(!stub.requests.contains { value($0.url, "musicFolderId") != nil })
    }

    @Test func aurral_methodOutsideListRefused() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        for method in ["getNowPlaying", "savePlayQueue", "startScan", "getBookmarks", "jukeboxControl", "ping.view", "PING"] {
            await #expect(throws: NavidromeError.notOnThisServer) { _ = try await client.subsonic(method) }
        }
        #expect(stub.requests.isEmpty)
    }

    @Test func aurral_setRatingRefused() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        let before = stub.requests.count
        await #expect(throws: NavidromeError.notOnThisServer) {
            _ = try await client.subsonic("setRating", [URLQueryItem(name: "id", value: "song:s1"),
                                                        URLQueryItem(name: "rating", value: "5")])
        }
        #expect(stub.requests.count == before)
        #expect(!AurralLibraryMethod.allows(method: "setRating", query: []))
    }

    @Test func aurral_deleteFlowIdRefused() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        let before = stub.requests.count
        await #expect(throws: NavidromeError.notOnThisServer) { try await client.deletePlaylist(id: "flow:f1") }
        await #expect(throws: NavidromeError.notOnThisServer) {
            try await client.updatePlaylist(id: "flow:f1", name: "Mine now", adding: [], removingIndexes: [])
        }
        await #expect(throws: NavidromeError.notOnThisServer) { try await client.deletePlaylist(id: "album:al1") }
        #expect(stub.requests.count == before)
        #expect(stub.playlists.contains { $0.id == "flow:f1" })
        // The user's own static playlist goes.
        try await client.deletePlaylist(id: "shared:p1")
        #expect(!stub.playlists.contains { $0.id == "shared:p1" })
    }

    @Test func aurral_playlistWritesOnOwnPlaylist() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        let made = try #require(try await client.createPlaylist(name: "Late Night", songIds: ["song:s1"]))
        #expect(made.id.hasPrefix("shared:"))
        #expect(made.owner == "jordan")
        try await client.updatePlaylist(id: made.id, name: nil, adding: ["song:s2"], removingIndexes: [])
        #expect(stub.playlists.first { $0.id == made.id }?.songIds == ["song:s1", "song:s2"])
        let owners = try await client.playlists().map { "\($0.id)=\($0.owner ?? "")" }
        #expect(owners.contains("shared:p2=sam"))
    }

    @Test func aurral_badCredentialsNoLoop() async throws {
        let stub = StubAurralSubsonic()
        let wrong = aurralClient(stub, password: "not-the-password")
        await #expect(throws: NavidromeError.badCredentials) { try await wrong.connect() }
        #expect(stub.methods == ["ping", "ping"])

        // A password changed in Aurral after sign-in: one refused read, no sign-in loop.
        let stub2 = StubAurralSubsonic()
        let client = aurralClient(stub2)
        _ = try await client.connect()
        stub2.setUsers([.init(username: "jordan", password: "changed-in-aurral", admin: true)])
        let before = stub2.requests.count
        await #expect(throws: NavidromeError.badCredentials) { try await client.album(id: "album:al1") }
        #expect(stub2.methods.dropFirst(before) == ["getAlbum"])
    }

    @Test func aurral_code41IsBadCredentials() async throws {
        let transport = MockTransport()
        transport.stub(pathSuffix: "/rest/ping") { request in
            let authed = request.url?.query?.contains("u=") == true
            let code = authed ? 41 : 10
            return .init(status: 200, body: Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":\#(code)}}}"#.utf8))
        }
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [URL(string: "http://nas.local:3001")!]),
                                     credentials: NavidromeCredentials(username: "x", password: "y"), transport: transport,
                                     flavour: .aurral(username: "jordan", password: "pw"))
        await #expect(throws: NavidromeError.badCredentials) { try await client.connect() }
        #expect(transport.requests.count == 2)
    }

    @Test(arguments: [20, 30])
    func aurral_oldProtocolIsUnexpectedData(_ code: Int) async throws {
        let transport = MockTransport()
        transport.stub(pathSuffix: "/rest/ping") { request in
            let authed = request.url?.query?.contains("u=") == true
            return .init(status: 200, body: Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":\#(authed ? code : 10)}}}"#.utf8))
        }
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [URL(string: "http://nas.local:3001")!]),
                                     credentials: NavidromeCredentials(username: "x", password: "y"), transport: transport,
                                     flavour: .aurral(username: "jordan", password: "pw"))
        await #expect(throws: NavidromeError.unexpectedData) { try await client.connect() }
        #expect(LibraryFlavour.olderAurral == "Playing your library from Aurral needs Aurral 3 or later.")
    }

    @Test func aurral_429IsBusyWithRetryAfter() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        stub.setRateLimited(retryAfter: "120")
        await #expect(throws: NavidromeError.busy(retryAfter: 120)) { try await client.album(id: "album:al1") }
        stub.setRateLimited(retryAfter: "86400")   // held to 15 minutes
        await #expect(throws: NavidromeError.busy(retryAfter: 900)) { try await client.artists() }
        stub.setRateLimited(retryAfter: nil)       // no header: a minute
        await #expect(throws: NavidromeError.busy(retryAfter: 60)) { try await client.artists() }
        stub.setRateLimited(retryAfter: "soon")    // unreadable: a minute
        await #expect(throws: NavidromeError.busy(retryAfter: 60)) { try await client.artists() }
        stub.clearRateLimit()
        #expect(try await client.artists().count == 1)
    }

    @Test func aurral_429AtConnectIsBusyNotUnreachable() async throws {
        let stub = StubAurralSubsonic()
        stub.setRateLimited(retryAfter: "30")
        let client = aurralClient(stub)
        await #expect(throws: NavidromeError.busy(retryAfter: 30)) { try await client.connect() }
        #expect(stub.methods == ["ping"])
    }

    @Test func aurral_retryAfterAsHTTPDate() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stub = StubAurralSubsonic()
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [stub.base]),
                                     credentials: NavidromeCredentials(username: "x", password: "y"), transport: stub,
                                     flavour: .aurral(username: "jordan", password: StubAurralSubsonic.defaultPassword),
                                     now: { now })
        _ = try await client.connect()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        stub.setRateLimited(retryAfter: formatter.string(from: now.addingTimeInterval(200)))
        await #expect(throws: NavidromeError.busy(retryAfter: 200)) { try await client.artists() }
    }

    @Test func aurral_capabilities() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        let caps = try await client.capabilities()
        #expect(!caps.multipleLibraries && !caps.nativeFilters && !caps.scan && !caps.bookmarks)
        #expect(caps.lyrics && caps.transcodeOffset)
        #expect(caps.albumListTypes == ["alphabeticalByName", "starred", "frequent", "recent", "newest", "random",
                                        "byGenre", "byYear"])
        #expect(caps.supports(.newest) && caps.supports(.starred))
        stub.setExtensions(["formPost"])
        let fewer = try await client.capabilities()
        #expect(!fewer.lyrics && !fewer.transcodeOffset)

        let (navidrome, transport) = makeClient()
        transport.stub(pathSuffix: "/rest/getOpenSubsonicExtensions", body: Fixtures.data("getOpenSubsonicExtensions"))
        let nd = try await navidrome.capabilities()
        #expect(nd.multipleLibraries && nd.nativeFilters && nd.scan && nd.bookmarks && nd.lyrics && nd.transcodeOffset)
        #expect(nd.albumListTypes.isSuperset(of: caps.albumListTypes))
    }

    @Test func aurral_streamAndCoverAreRestURLsOnTheBase() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        let stream = try #require(client.streamURL(songId: "song:s1", maxBitRate: nil, format: "mp3", timeOffset: 30))
        #expect(stream.path == "/rest/stream")
        #expect(value(stream, "timeOffset") == "30")
        #expect(stream.host == "nas.local")
        let cover = try #require(client.coverArtURL(id: "art-album:al1", size: 300))
        #expect(cover.path == "/rest/getCoverArt")
        let (data, response) = try await stub.send(URLRequest(url: stream))
        #expect(response.statusCode == 200 && !data.isEmpty)
    }

    /// Fix round 1 (M2): Aurral has no `auth/login`, so there is no login URL for the offline gate to let out.
    @Test func aurral_firstLoginURLIsNil() {
        #expect(aurralClient().firstLoginURL == nil)
        let (navidrome, _) = makeClient()
        #expect(navidrome.firstLoginURL?.path == "/navidrome/auth/login")
    }

    /// Fix round 1 (M7): a connect URL the allow-list refuses is `notOnThisServer` (never a bare `badURL`), and the
    /// connect's two URLs pass it.
    @Test func aurral_connectRefusalIsNotOnThisServer() throws {
        let endpoint = ServerEndpoint(bases: [StubAurralSubsonic.defaultBase])
        #expect(throws: NavidromeError.notOnThisServer) {
            _ = try NavidromeClient.aurralConnectURL(endpoint: endpoint, base: StubAurralSubsonic.defaultBase,
                                                     method: "setRating", query: [])
        }
        #expect(throws: NavidromeError.notOnThisServer) {
            _ = try NavidromeClient.aurralConnectURL(endpoint: endpoint, base: StubAurralSubsonic.defaultBase,
                                                     method: "ping", query: [URLQueryItem(name: "p", value: "x")])
        }
        let ping = try NavidromeClient.aurralConnectURL(endpoint: endpoint, base: StubAurralSubsonic.defaultBase,
                                                        method: "ping", query: [URLQueryItem(name: "f", value: "json")])
        #expect(ping.path == "/rest/ping")
    }

    @Test func aurral_descriptionHidesPassword() {
        let flavour = LibraryFlavour.aurral(username: "jordan", password: "secret-not-real")
        #expect(!"\(flavour)".contains("secret-not-real"))
        #expect(!String(reflecting: flavour).contains("secret-not-real"))
    }
}
