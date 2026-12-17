import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import AurralKit

/// Round 40 A1 (owner, 2026-12-15, Q3; D586): Update now on a live chart Aurral keeps. One new route,
/// `POST api/playlists/static-playlists/<plain id>/sync` (Aurral 3.0.1 `staticPlaylists.ts`: the owner only, a forced
/// re-read of the playlist's import source), Aurral 3 only, no body, no query; 54 routes in all. 2.13's spelling and
/// every other verb or shape stay refused (D131's refusal is lifted for this one shape only).
@Suite struct AurralRouteTests {
    @Test func syncRouteContract2Only() {
        let path = "api/playlists/static-playlists/pl-1/sync"
        #expect(AurralRoute.route(method: "POST", path: path) == .staticPlaylistSync)
        #expect(AurralRoute.staticPlaylistSync.spelling == .v2_3x)
        #expect(AurralRoute.staticPlaylistSync.isAuthorised && AurralRoute.staticPlaylistSync.queryNames.isEmpty)
        #expect(AurralRoute.isAllowed(method: "POST", path: path, contract: .v2_3x))
        #expect(!AurralRoute.isAllowed(method: "POST", path: path, contract: .v1_213), "never to 2.13")
        #expect(!AurralRoute.isAllowed(method: "POST", path: path, contract: .none), "never unvouched")
        #expect(!AurralRoute.isAllowed(method: "POST", path: path, query: [URLQueryItem(name: "force", value: "true")]))
        let refused: [(String, String)] = [
            ("GET", path), ("PUT", path), ("DELETE", path),
            ("POST", "api/playlists/shared-playlists/pl-1/sync"), ("POST", "api/playlists/static-playlists/sync"),
            ("POST", "api/playlists/static-playlists/pl-1/sync/now"), ("POST", "api/playlists/static-playlists/a b/sync"),
            ("POST", "api/playlists/static-playlists/../sync"), ("POST", "api/playlists/static-playlists/pl.1/sync"),
            ("POST", "api/playlists/flows/flow-1/sync"), ("POST", "api/playlists/static-playlists/pl-1/import-source"),
            ("PUT", "api/playlists/static-playlists/pl-1"),
        ]
        for (method, path) in refused { #expect(!AurralRoute.isAllowed(method: method, path: path), "\(method) \(path)") }
        #expect(AurralRoute.allCases.count == 54)
    }

    @Test func spellingOnlyForAurral3AndAPlainId() {
        #expect(AurralSpelling.staticPlaylistSync(id: "pl-1", contract: .v2_3x) == "api/playlists/static-playlists/pl-1/sync")
        #expect(AurralSpelling.staticPlaylistSync(id: "pl-1", contract: .v1_213) == nil)
        #expect(AurralSpelling.staticPlaylistSync(id: "pl-1", contract: .none) == nil)
        for bad in ["", "a/b", "..", "pl 1", "pl-1?x=1", String(repeating: "a", count: 101)] {
            #expect(AurralSpelling.staticPlaylistSync(id: bad, contract: .v2_3x) == nil, "\(bad)")
        }
    }

    static let songs: [(title: String, artist: String, durationMs: Int)] = [("Song 1", "Artist 1", 200_000)]

    @Test func updateNowSendsOnceWithNoBody() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        stub.addSharedPlaylist(id: "s1", name: "Top Australia", provider: "deezer-playlist", externalId: "1313616925",
                               songs: Self.songs)
        let client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        try await client.syncLiveChart(playlistId: "s1")
        #expect(stub.asked == ["POST /api/playlists/static-playlists/s1/sync"], "sent once")
        let sent = try #require(stub.requests.last)
        #expect(sent.httpBody == nil && sent.url?.query == nil)
        #expect(stub.liveChartSyncs == ["s1"])
        // The status names the chart it follows on Aurral 3.
        let item = try #require(try await client.status().sharedPlaylists.first)
        #expect(item.importExternalId == "1313616925" && item.syncEnabled && item.updatedAt != nil)
    }

    @Test func updateNowNeverOn213() async throws {
        let stub = StubAurral()
        stub.useAurral213()
        stub.addSharedPlaylist(id: "s1", name: "Top Australia", provider: "deezer-playlist", externalId: "1313616925",
                               songs: Self.songs)
        let client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        await #expect(throws: AurralError.self) { try await client.syncLiveChart(playlistId: "s1") }
        for bad in ["", "a/b", "../x"] {
            await #expect(throws: AurralError.self) { try await client.syncLiveChart(playlistId: bad) }
        }
        #expect(stub.requests.isEmpty, "nothing was sent")
        // 2.13's status names no chart.
        let item = try #require(try await client.status().sharedPlaylists.first)
        #expect(item.importExternalId == nil && item.importProvider == "deezer-playlist")
    }

    @Test func updateNowRefusals() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        stub.addSharedPlaylist(id: "hand", name: "Road Trip", provider: nil, songs: Self.songs)
        stub.addSharedPlaylist(id: "theirs", name: "Top Australia", provider: "deezer-playlist", externalId: "1313616925",
                               owner: 7, songs: Self.songs)
        stub.addUser(id: 2, username: "jordan", password: "pw", role: "user")
        stub.setPermissions(.init(accessFlow: true, addArtist: true, addAlbum: true), for: "jordan")
        let session = AurralSession(username: "jordan", password: "pw",
                                    login: AurralLogin(token: stub.issueToken(username: "jordan"), expiresAt: nil,
                                                       user: AurralUser(id: 2, username: "jordan", role: "user")),
                                    contract: .v2_3x)
        let jordan = AurralClient(base: stub.base, session: session, transport: stub)
        await #expect(throws: AurralError.notFound) { try await jordan.syncLiveChart(playlistId: "theirs") }
        let admin = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        await #expect(throws: AurralError.http(status: 400)) { try await admin.syncLiveChart(playlistId: "hand") }
        #expect(stub.liveChartSyncs.isEmpty, "nothing synced")
        #expect(stub.asked.filter { $0.hasSuffix("/sync") }.count == 2, "each sent once, never again")
    }
}
