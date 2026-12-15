import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import AurralKit

/// Round 14 A1 (D81): the exact set of Aurral calls Magpie may send. Each new 2.13 route is its own case; everything
/// else (Aurral's admin, settings, add, delete and download routes) is refused in code before a request is built.
@Suite struct Round14AllowListTests {
    static let mbid = "0383dadf-2a4e-4d10-a46a-e9e041da8eb3"

    static let allowed: [(String, String, AurralRoute)] = [
        ("GET", "api/health", .health),
        ("GET", "api/playlists/status", .playlistsStatus),
        ("GET", "api/playlists/jobs", .playlistsJobs),
        ("GET", "api/library/lookup/\(mbid)", .libraryLookup),
        ("POST", "api/playlists/start/flow-1", .startFlow),
        ("POST", "api/auth/login", .login),
        ("POST", "api/auth/logout", .logout),
        ("GET", "api/health/bootstrap", .bootstrap),
        ("GET", "api/auth/me", .authMe),
        ("GET", "api/discover", .recommendations),
        ("GET", "api/discover/trending", .trending),
        ("GET", "api/discover/trending/genres/132", .trendingGenre),
        ("GET", "api/discover/editorial", .editorialShelf),
        ("GET", "api/discover/editorial/links", .editorialLinks),
        ("GET", "api/discover/editorial/1313616925", .editorialPlaylist),
        ("POST", "api/discover/editorial/1313616925/library", .editorialAdd),
        ("POST", "api/discover/feedback", .discoverFeedback),
        ("GET", "api/artists/\(mbid)/preview", .artistPreview),
        ("GET", "api/artists/release-group/\(mbid)/tracks", .releaseGroupTracks),
        ("GET", "api/search", .search),
        ("GET", "api/search/unified", .searchUnified),
        ("GET", "api/playlists/jobs/flow-1", .playlistJobsById),
        ("POST", "api/playlists/flows/flow-1/download", .flowDownload),
        ("POST", "api/playlists/shared-playlists/pl-1/tracks/job-1/research", .trackResearch),
        ("GET", "api/deezer/preview/3135556.mp3", .deezerPreview),
        // Round 14 A7 (D111): Aurral's image proxy.
        ("POST", "api/image-proxy", .imageProxy),
        ("GET", "api/image-proxy/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.jpg", .imageProxyFile),
        // Round 15 C2 (D131): a chart flow, the user's own Aurral playlist of a chart's top N.
        ("POST", "api/playlists/shared-playlists", .chartFlowCreate),
        ("POST", "api/playlists/shared-playlists/pl-1/tracks", .chartFlowAppend),
        ("POST", "api/playlists/shared-playlists/pl-1/track-removals", .chartFlowRemoveSongs),
        ("DELETE", "api/playlists/shared-playlists/pl-1", .chartFlowDelete),
        // Round 16: the user's own recipe flows.
        ("POST", "api/playlists/flows", .recipeFlowCreate),
        ("PUT", "api/playlists/flows/flow-1/enabled", .recipeFlowTurnOn),
        ("PUT", "api/playlists/flows/flow-1", .recipeFlowUpdate),
        ("DELETE", "api/playlists/flows/flow-1", .recipeFlowDelete),
        // Round 24 B (D207): approve or deny a song Aurral held for review (the two deletes above also serve any of
        // the user's own flows and shared playlists).
        ("POST", "api/playlists/jobs/job-1/approve", .jobApprove),
        ("POST", "api/playlists/jobs/job-1/deny", .jobDeny),
        // Round 29 A (D354): Aurral 3's spellings of nine of them (each sent only on contract 2).
    ] + Aurral3RouteTests.v2Routes + [
        // Round 29 E4 (D393): getting music through Aurral 3 (contract 2 only).
        ("POST", "api/library/albums/request", .aurralAlbumRequest), ("POST", "api/library/downloads/track", .aurralTrackRequest),
        ("GET", "api/library/albums/7/status", .aurralAlbumStatus), ("GET", "api/requests", .aurralRequests),
        ("POST", "api/playlists/jobs/job-1/cancel", .aurralJobCancel), ("POST", "api/playlists/jobs/job-1/retry", .aurralJobRetry),
        ("POST", "api/library/albums/7/cancel", .aurralAlbumCancel),
        // Round 40 A1 (D586): Update now on a live chart Aurral keeps (contract 2 only).
        ("POST", "api/playlists/static-playlists/pl-1/sync", .staticPlaylistSync),
    ]

    @Test func theExactAllowedCalls() {
        for (method, path, route) in Self.allowed {
            #expect(AurralRoute.route(method: method, path: path) == route, "\(method) \(path)")
        }
        #expect(AurralRoute.allCases.count == Self.allowed.count)
        #expect(Set(Self.allowed.map(\.2)) == Set(AurralRoute.allCases), "each route its own case")
    }

    /// Who carries the session token: never the preview or the image proxy's pictures (open on Aurral), the version
    /// check or the login.
    @Test func onlyThePublicCallsGoWithoutTheToken() {
        let open = AurralRoute.allCases.filter { !$0.isAuthorised }
        #expect(Set(open) == [.health, .login, .deezerPreview, .imageProxyFile])
    }

    /// The writes are exactly the eight POSTs (A7: the image proxy's cache step is the eighth), round 15 C2's four
    /// chart flow writes (D131), round 16's four recipe flow writes and round 24 B's approve and deny (D207).
    @Test func theWritesAreExactlyEighteen() {
        let writes = AurralRoute.allCases.filter { $0.method != "GET" }
        #expect(Set(writes) == [.startFlow, .login, .logout, .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch,
                                .imageProxy, .chartFlowCreate, .chartFlowAppend, .chartFlowRemoveSongs, .chartFlowDelete,
                                .recipeFlowCreate, .recipeFlowTurnOn, .recipeFlowUpdate, .recipeFlowDelete,
                                .jobApprove, .jobDeny,
                                // Round 29 A (D354): the same writes spelled for Aurral 3 (24 in all).
                                .staticPlaylistCreate, .staticPlaylistAppend, .staticPlaylistRemoveSongs,
                                .staticPlaylistDelete, .staticTrackResearch, .browseAdd,
                                // Round 29 E4 (D393): Get this album and song, a song's stop and try again, an album's
                                // stop (29 in all).
                                .aurralAlbumRequest, .aurralTrackRequest, .aurralJobCancel, .aurralJobRetry, .aurralAlbumCancel,
                                // Round 40 A1 (D586): Update now (30 in all).
                                .staticPlaylistSync])
    }

    @Test func bannedAndTwistedCallsAreRefused() async throws {
        let refused: [(String, String)] = [
            // Aurral's admin and taste-changing Discover routes.
            ("POST", "api/discover/refresh"), ("POST", "api/discover/clear"), ("POST", "api/discover/clear-discovery"),
            ("GET", "api/discover/blocked-tags"), ("POST", "api/discover/blocked-tags"), ("DELETE", "api/discover/blocked-tags"),
            ("GET", "api/discover/feedback"), ("DELETE", "api/discover/feedback/1"), ("POST", "api/discover/feedback/reset"),
            ("POST", "api/discover/feedback/restore"), ("POST", "api/discover/preferences"), ("GET", "api/discover/preferences"),
            ("PUT", "api/discover/spotify-import"), ("GET", "api/discover/status"), ("GET", "api/discover/tags"),
            // Adds and downloads Magpie leaves to Lidarr (D: downloads go through Lidarr).
            // Round 29 E4 (D393): the album and song requests are allowed on Aurral 3 only (AurralRequestsTests).
            ("POST", "api/library/artists"), ("POST", "api/library/albums"),
            ("POST", "api/library/downloads/album"), ("GET", "api/library/downloads"),
            ("PUT", "api/playlists/shared-playlists/pl-1"), ("POST", "api/playlists/shared-playlists/pl-1/sync"),
            ("GET", "api/playlists/flows"), ("POST", "api/playlists/flows/flow-1"), ("PATCH", "api/playlists/flows/flow-1"),
            ("POST", "api/playlists/flows/flow-1/static-playlist"), ("POST", "api/playlists/flows/flow-1/enabled"),
            ("POST", "api/playlists/flows/flow-1/tracks/job-1/research"),   // 2.13: synced playlists use shared-playlists
            ("GET", "api/playlists/flows/flow-1/lidarr-import-list"),
            ("GET", "api/playlists/jobs/job-1/files"), ("DELETE", "api/playlists/jobs/all"),
            ("GET", "api/settings"), ("GET", "api/users"), ("GET", "api/auth/api-key"), ("POST", "api/auth/reauth"),
            ("GET", "api/search/library"), ("GET", "api/search/link"), ("GET", "api/artists/\(Self.mbid)/similar"),
            // The allowed ones with the wrong verb.
            ("POST", "api/discover"), ("DELETE", "api/discover/trending"), ("POST", "api/discover/editorial/1"),
            ("GET", "api/discover/editorial/1/library"), ("GET", "api/discover/feedback"), ("POST", "api/search"),
            ("GET", "api/playlists/flows/flow-1/download"), ("GET", "api/playlists/shared-playlists/p/tracks/j/research"),
            ("POST", "api/deezer/preview/1.mp3"), ("POST", "api/auth/me"), ("POST", "api/health/bootstrap"),
            // Twisted ids.
            ("GET", "api/discover/trending/genres/1234567"), ("GET", "api/discover/trending/genres/pop"),
            ("GET", "api/discover/trending/genres/-1"), ("GET", "api/discover/trending/genres/1/x"),
            ("GET", "api/discover/editorial/abc"), ("GET", "api/discover/editorial/123456789012345678901"),
            ("POST", "api/discover/editorial/links/library"), ("POST", "api/discover/editorial/1/library/x"),
            ("POST", "api/discover/editorial/../settings/library"),
            ("GET", "api/artists/not-an-mbid/preview"), ("GET", "api/artists/\(Self.mbid)/preview/x"),
            ("GET", "api/artists/release-group/x/tracks"), ("GET", "api/artists/release-group/\(Self.mbid)"),
            ("GET", "api/search/unified/x"), ("GET", "api/search?q=x"),
            ("GET", "api/playlists/jobs/a%2Fb"), ("GET", "api/playlists/jobs/../settings"),
            ("POST", "api/playlists/flows/../download"), ("POST", "api/playlists/flows/a b/download"),
            ("POST", "api/playlists/shared-playlists/p/tracks/../research"),
            ("POST", "api/playlists/shared-playlists/p/tracks/j/research/x"),
            ("GET", "api/deezer/preview/1.mp3x"), ("GET", "api/deezer/preview/abc.mp3"), ("GET", "api/deezer/preview/.mp3"),
            ("GET", "api/deezer/preview/123456789012345678901.mp3"), ("GET", "api/deezer/preview/1.MP3"),
            ("GET", "api/deezer/preview/1"), ("GET", "api/deezer/preview/1.mp3/x"),
            ("GET", "api/image-proxy"), ("POST", "api/image-proxy/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"), ("GET", "api/image-proxy/abc.jpg"),
            ("GET", "api/image-proxy/../settings"), ("DELETE", "api/image-proxy/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
            ("GET", "api//discover"), ("GET", "/api/discover"), ("GET", "API/DISCOVER"), ("GET", "api/discover/"),
        ]
        let stub = StubAurral()
        let client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        for (method, path) in refused {
            #expect(!AurralRoute.isAllowed(method: method, path: path), "\(method) \(path)")
            await #expect(throws: AurralError.forbidden("\(method) \(path)"), "\(method) \(path)") {
                _ = try await client.send(method: method, path: path)
            }
        }
        #expect(stub.requests.isEmpty, "nothing was sent")
    }

    /// Query names are allow-listed per route too: a route never carries a parameter Magpie didn't mean to send.
    @Test func queryNamesAreAllowListedPerRoute() async throws {
        #expect(AurralRoute.recommendations.queryNames == ["limit", "offset"])
        #expect(AurralRoute.search.queryNames == ["q", "scope", "limit", "offset"])
        #expect(AurralRoute.searchUnified.queryNames == ["q", "mode", "limit"])
        #expect(AurralRoute.editorialLinks.queryNames == ["artist", "album", "albumId"])
        #expect(AurralRoute.artistPreview.queryNames == ["artistName"])
        #expect(AurralRoute.releaseGroupTracks.queryNames == ["artistMbid", "artistName", "albumTitle", "deezerAlbumId"])
        #expect(AurralRoute.deezerPreview.queryNames == ["download"])   // A7 (D110)
        #expect(AurralRoute.browseLinks.queryNames == ["artist", "album", "albumId", "track"])   // round 29 A (D354)
        for route in AurralRoute.allCases where ![.recommendations, .search, .searchUnified, .editorialLinks, .artistPreview,
                                                  .releaseGroupTracks, .deezerPreview, .browseLinks].contains(route) {
            #expect(route.queryNames.isEmpty, "\(route)")
        }
        let stub = StubAurral()
        let client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        await #expect(throws: AurralError.self) {
            _ = try await client.send(method: "GET", path: "api/discover", query: [URLQueryItem(name: "refresh", value: "1")])
        }
        await #expect(throws: AurralError.self) {
            _ = try await client.send(method: "GET", path: "api/discover/trending", query: [URLQueryItem(name: "limit", value: "1")])
        }
        #expect(stub.requests.isEmpty)
    }
}
