import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import AurralKit

/// Round 29 A (owner, 2026-11-23): the 46-route allow-list (D354), each renamed route sent only to its own contract,
/// and the v2 shapes read (D356). Paths and bodies from Aurral 3.0.1's `routes/playlists/handlers/staticPlaylists.ts`
/// and `routes/discovery/handlers/playlists.ts` (`services/discovery/browsePlaylists.ts`).
@Suite struct Aurral3RouteTests {
    static let v2Routes: [(String, String, AurralRoute)] = [
        ("POST", "api/playlists/static-playlists", .staticPlaylistCreate),
        ("POST", "api/playlists/static-playlists/pl-1/tracks", .staticPlaylistAppend),
        ("POST", "api/playlists/static-playlists/pl-1/track-removals", .staticPlaylistRemoveSongs),
        ("DELETE", "api/playlists/static-playlists/pl-1", .staticPlaylistDelete),
        ("POST", "api/playlists/static-playlists/pl-1/tracks/job-1/research", .staticTrackResearch),
        ("GET", "api/discover/playlists", .browseShelf),
        ("GET", "api/discover/playlists/deezer/1313616925", .browseDetail),
        ("POST", "api/discover/playlists/deezer/1313616925/library", .browseAdd),
        ("GET", "api/discover/playlists/links", .browseLinks),
    ]

    static let v1Spelled: [(String, String)] = [
        ("POST", "api/playlists/shared-playlists"), ("POST", "api/playlists/shared-playlists/pl-1/tracks"),
        ("POST", "api/playlists/shared-playlists/pl-1/track-removals"), ("DELETE", "api/playlists/shared-playlists/pl-1"),
        ("POST", "api/playlists/shared-playlists/pl-1/tracks/job-1/research"), ("GET", "api/discover/editorial"),
        ("GET", "api/discover/editorial/1313616925"), ("POST", "api/discover/editorial/1313616925/library"),
        ("GET", "api/discover/editorial/links"),
    ]

    /// Round 29 E4 (D393): A's 46 and E4's seven (AurralRequestsTests pins the 53). Round 40 A1 (D586): and Update now.
    @Test func allowList_nineV2Spellings() {
        #expect(AurralRoute.allCases.count == 46 + 7 + 1)
        for (method, path, route) in Self.v2Routes {
            #expect(AurralRoute.route(method: method, path: path) == route, "\(method) \(path)")
        }
        #expect(AurralRoute.browseLinks.queryNames == ["artist", "album", "albumId", "track"])
        #expect(AurralRoute.editorialLinks.queryNames == ["artist", "album", "albumId"], "2.13's unchanged")
        let refused: [(String, String)] = [
            ("GET", "api/discover/playlists/community/abc"), ("POST", "api/discover/playlists/community/abc/library"),
            ("GET", "api/discover/playlists/community"), ("GET", "api/discover/playlists/made-for-you"),
            ("GET", "api/discover/playlists/deezer/1/cover"), ("GET", "api/discover/playlists/Deezer/1"),
            ("GET", "api/discover/playlists/deezer/../settings"), ("POST", "api/discover/playlists/deezer/1"),
            ("GET", "api/discover/playlists/deezer/1/library"), ("POST", "api/discover/playlists"),
            ("PUT", "api/playlists/static-playlists/pl-1"), ("GET", "api/playlists/static-playlists/pl-1/sync"),   // R40 A1 lifts the POST (D586)
            ("POST", "api/playlists/static-playlists/pl-1/members"), ("GET", "api/playlists/static-playlists/pl-1/people"),
            ("POST", "api/playlists/static-playlists/pl-1/track-moves"), ("DELETE", "api/playlists/static-playlists/pl-1/tracks/j"),
            ("PUT", "api/playlists/static-playlists/pl-1/track-order"), ("GET", "api/playlists/static-playlists"),
            ("GET", "api/people"), ("POST", "api/auth/pair"), ("GET", "api/auth/sessions"), ("GET", "api/plugins"),
            ("GET", "api/library/radio"), ("PUT", "api/play-queue"),   // E4 lifts POST api/library/albums/request (D393)
            ("GET", "api/library"), ("POST", "api/mcp"),
        ]
        for (method, path) in refused { #expect(!AurralRoute.isAllowed(method: method, path: path), "\(method) \(path)") }
    }

    /// The writes: round 14–24's eighteen and the six v2 spellings of the shared-playlist writes and Add flow.
    @Test func theWritesIncludeTheSixV2Spellings() {
        let writes = Set(AurralRoute.allCases.filter { $0.method != "GET" })
        #expect(writes.count == 24 + 5 + 1, "round 29 E4 adds five (D393), round 40 A1 Update now (D586)")
        #expect(writes.isSuperset(of: [.staticPlaylistCreate, .staticPlaylistAppend, .staticPlaylistRemoveSongs,
                                       .staticPlaylistDelete, .staticTrackResearch, .browseAdd]))
    }

    @Test func route_v2SpellingRefusedOnV1Server() async throws {
        for (method, path, _) in Self.v2Routes {
            #expect(!AurralRoute.isAllowed(method: method, path: path, contract: .v1_213), "\(method) \(path)")
        }
        for (method, path) in Self.v1Spelled {
            #expect(AurralRoute.isAllowed(method: method, path: path, contract: .v1_213), "\(method) \(path)")
        }
        let stub = StubAurral()
        stub.useAurral213()
        let client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        _ = try await client.bootstrap()
        let sent = stub.requests.count
        for (method, path, _) in Self.v2Routes {
            await #expect(throws: AurralError.forbidden("\(method) \(path)")) { _ = try await client.ok(method: method, path: path) }
        }
        #expect(stub.requests.count == sent, "nothing was sent")
    }

    /// Fix round 1 (task I2, security M1): no contract known (nothing read yet, or an Aurral Magpie can't vouch for)
    /// refuses every renamed route in both spellings, unsent; the routes both contracts spell alike still go.
    @Test func route_noneRefusesEverySpelledRoute() async throws {
        for (method, path, _) in Self.v2Routes {
            #expect(!AurralRoute.isAllowed(method: method, path: path, contract: .none), "\(method) \(path)")
        }
        for (method, path) in Self.v1Spelled {
            #expect(!AurralRoute.isAllowed(method: method, path: path, contract: .none), "\(method) \(path)")
        }
        #expect(AurralRoute.isAllowed(method: "GET", path: "api/playlists/status", contract: .none))
        #expect(AurralRoute.isAllowed(method: "GET", path: "api/health/bootstrap", contract: .none))
        let stub = StubAurral()
        stub.useAurral213()
        let session = AurralSession(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword,
                                    login: AurralLogin(token: stub.issueToken(), expiresAt: nil, user: StubAurral.defaultUser))
        let client = AurralClient(base: stub.base, session: session, transport: stub)
        #expect(await session.contract == .none)
        let sent = stub.requests.count
        await #expect(throws: AurralError.forbidden("DELETE api/playlists/shared-playlists/pl-1")) {
            _ = try await client.deleteSharedPlaylist("pl-1")
        }
        await #expect(throws: AurralError.self) { _ = try await client.editorialShelf() }
        await #expect(throws: AurralError.self) { _ = try await client.addEditorialPlaylist("908622995") }
        #expect(stub.requests.count == sent, "nothing was sent")
    }

    /// Fix round 1 (task I2, security M1, task M3): a renamed route's 404 is "gone" only when a fresh bootstrap names
    /// the same contract and a fresh status doesn't list the item; Aurral changed under Magpie (2.13 → 3 mid-session)
    /// is a retryable `aurralChanged`, and the item is kept.
    @Test func notFound_afterContractChange_isNotGone() async throws {
        let stub = StubAurral()
        stub.useAurral213()
        stub.setSyncedCreationDelay(reads: 0)
        stub.addSharedPlaylist(id: "pl-9", name: "Road Trip", provider: nil, songs: [("One", "A", 1_000)])
        let session = stub.signedInSession()
        let client = AurralClient(base: stub.base, session: session, transport: stub)
        _ = try await client.bootstrap()
        stub.useAurral3()   // upgraded under Magpie: 2.13's spelling now answers 404
        await #expect(throws: AurralError.aurralChanged) { _ = try await client.deleteSharedPlaylist("pl-9") }
        #expect(await session.contract == .v2_3x, "the bootstrap was read again")
        #expect(stub.sharedPlaylistSongs("pl-9") != nil, "nothing deleted")
        await #expect(throws: AurralError.aurralChanged) {
            _ = try await AurralClient(base: stub.base, session: Self.v1Session(stub), transport: stub)
                .removeChartFlowSongs(playlistId: "pl-9", jobIds: ["job-0"])
        }
        await #expect(throws: AurralError.aurralChanged) {
            _ = try await AurralClient(base: stub.base, session: Self.v1Session(stub), transport: stub)
                .appendChartFlowSongs(playlistId: "pl-9", tracks: Self.songs)
        }
        // Now on the right spelling, it really goes; a second delete's 404 is gone.
        #expect(try await client.deleteSharedPlaylist("pl-9") == .queued(operationId: "op-delete"))
        _ = try await client.status(); _ = try await client.status()
        #expect(try await client.deleteSharedPlaylist("pl-9") == .alreadyGone)
    }

    /// A genuine 404 (same contract, the item not in a fresh status) is still gone, for the chart flow sends too.
    @Test func notFound_sameContractAndUnlisted_isGone() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let client = try await Self.v3Client(stub)
        #expect(try await client.deleteSharedPlaylist("nope") == .alreadyGone)
        await #expect(throws: AurralError.notFound) {
            _ = try await client.appendChartFlowSongs(playlistId: "nope", tracks: Self.songs)
        }
        let asked = stub.asked
        #expect(asked.filter { $0 == "GET /api/health/bootstrap" }.count == 3, "one bootstrap read per 404, plus the first")
    }

    /// A session seeded with 2.13's contract (as the app's is, from a bootstrap it read before).
    static func v1Session(_ stub: StubAurral) -> AurralSession {
        AurralSession(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword,
                      login: AurralLogin(token: stub.issueToken(), expiresAt: nil, user: StubAurral.defaultUser),
                      contract: .v1_213)
    }

    @Test func route_v1SpellingRefusedOnV2Server() async throws {
        for (method, path) in Self.v1Spelled {
            #expect(!AurralRoute.isAllowed(method: method, path: path, contract: .v2_3x), "\(method) \(path)")
        }
        for (method, path, _) in Self.v2Routes {
            #expect(AurralRoute.isAllowed(method: method, path: path, contract: .v2_3x), "\(method) \(path)")
        }
        #expect(AurralRoute.isAllowed(method: "GET", path: "api/playlists/status", contract: .v2_3x), "unrenamed: both")
        let stub = StubAurral()
        stub.useAurral3()
        let client = try await Self.v3Client(stub)
        let sent = stub.requests.count
        for (method, path) in Self.v1Spelled {
            await #expect(throws: AurralError.forbidden("\(method) \(path)")) { _ = try await client.ok(method: method, path: path) }
        }
        #expect(stub.requests.count == sent, "nothing was sent")
    }

    /// The v3 stub refuses the v1 spellings itself too (404, whatever the verb: refused before the route is served),
    /// as Aurral 3.0.1 does, and the browse providers Magpie never names.
    @Test func stubV3Answers404ToV1Spellings() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let token = stub.issueToken()
        let paths = Self.v1Spelled.map(\.1) + ["api/discover/playlists/community/abc", "api/discover/playlists/mix/m-1",
                                               "api/discover/playlists/made-for-you"]
        for path in paths {
            var request = URLRequest(url: stub.base.appending(path: path))
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (_, response) = try await stub.send(request)
            #expect(response.statusCode == 404, "\(path)")
        }
        #expect(StubAurral.servedPath("/api/playlists/static-playlists/p/tracks", contract: 2) == "/api/playlists/shared-playlists/p/tracks")
        #expect(StubAurral.servedPath("/api/playlists/static-playlists", contract: 1) == "/api/playlists/static-playlists",
                "2.13 serves no such route (404 later)")
    }

    static func v3Client(_ stub: StubAurral) async throws -> AurralClient {
        let client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        _ = try await client.bootstrap()
        return client
    }

    static let songs = [ChartFlowTrack(artistName: "Stub Arrows", trackName: "Harbour Lights", albumName: nil, durationMs: 180_000),
                        ChartFlowTrack(artistName: "Low Tide Club", trackName: "Night Drive", albumName: nil, durationMs: nil)]

    @Test func chartFlow_createOnV3SendsStaticPlaylists() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        stub.setSyncedCreationDelay(reads: 0)
        let client = try await Self.v3Client(stub)
        let created = try await client.createChartFlow(name: "Top Australia 2", tracks: Self.songs)
        let id = created.playlistId
        #expect(stub.asked.last == "POST /api/playlists/static-playlists")
        let status = try await client.status()
        #expect(status.sharedPlaylists.map(\.id) == [id], "read back from staticPlaylists")
        #expect(status.sharedPlaylists.first?.sourceName == "Charts")
        _ = try await client.appendChartFlowSongs(playlistId: id, tracks: [ChartFlowTrack(artistName: "Mallee Fowl",
            trackName: "Southerly", albumName: nil, durationMs: nil)])
        #expect(stub.asked.last == "POST /api/playlists/static-playlists/\(id)/tracks")
        let jobs = try #require(try await client.playlistJobs(id))
        _ = try await client.removeChartFlowSongs(playlistId: id, jobIds: [jobs[0].id])
        #expect(stub.asked.last == "POST /api/playlists/static-playlists/\(id)/track-removals")
        try await client.deleteChartFlow(playlistId: id)
        #expect(stub.asked.last == "DELETE /api/playlists/static-playlists/\(id)")
        #expect(!stub.asked.contains { $0.contains("shared-playlists") })
    }

    @Test func addFlow_v3UsesBrowseAdd() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let client = try await Self.v3Client(stub)
        let added = try await client.addEditorialPlaylist("908622995")
        #expect(stub.asked.last == "POST /api/discover/playlists/deezer/908622995/library")
        #expect(added.playlistId == StubAurral.syncedId("908622995") && !added.alreadyAdded && added.tracksQueued == 4)
        let again = try await client.addEditorialPlaylist("908622995")
        #expect(again.alreadyAdded)
    }

    /// A country's chart is its Deezer playlist: `browseDetail(provider: "deezer")` on v3. Each song's `owned` (the
    /// library's copy, with a `streamPath` Magpie never uses) is ignored; a preview is kept only in D83's shape.
    @Test func chartCountry_v3ReadsBrowseDetail() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let client = try await Self.v3Client(stub)
        let page = try await client.editorialPlaylist("1313616925")
        #expect(stub.asked.last == "GET /api/discover/playlists/deezer/1313616925")
        #expect(page.name == "Top Australia" && page.tracks.count == 4)
        #expect(page.tracks.first?.preview?.trackId == "3135556")
        #expect(page.tracks.allSatisfy { $0.artwork?.raw.contains("stream") != true })
    }

    @Test func detail_v3TrackShapes() throws {
        let json = #"""
            {"provider":"deezer","id":"1","name":"Top","tracks":[
              {"artistName":"A","trackName":"One","preview_url":"/api/deezer/preview/11.mp3",
               "owned":{"libraryTrackId":4,"libraryAlbumId":2,"streamPath":"/api/library/tracks/4/stream?token=x"}},
              {"artistName":"B","trackName":"Two","preview_url":"/api/deezer/preview?artist=B&track=Two","owned":null}],
             "libraryPlaylistId":null}
            """#
        let page = try AurralEditorialPlaylist.decode(Data(json.utf8))
        #expect(page.tracks.map(\.trackName) == ["One", "Two"])
        #expect(page.tracks[0].preview?.trackId == "11")
        #expect(page.tracks[1].preview == nil, "a search-style preview is not D83's shape")
    }

    @Test func retry_v3UsesStaticResearch() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        stub.setSyncedCreationDelay(reads: 0)
        let client = try await Self.v3Client(stub)
        stub.setSyncedJobStatuses(["done", "done", "done", "failed"])
        let added = try await client.addEditorialPlaylist("908622995")
        let jobs = try #require(try await client.playlistJobs(added.playlistId))
        let failed = try #require(jobs.first { $0.status == "failed" })
        _ = try await client.retrySong(playlistId: added.playlistId, jobId: failed.id)
        #expect(stub.asked.last == "POST /api/playlists/static-playlists/\(added.playlistId)/tracks/\(failed.id)/research")
    }

    @Test func delete_v3Spelling() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        stub.addSharedPlaylist(id: "pl-9", name: "Road Trip", provider: nil, songs: [("One", "A", 1_000)])
        let client = try await Self.v3Client(stub)
        let result = try await client.deleteSharedPlaylist("pl-9")
        #expect(stub.asked.last == "DELETE /api/playlists/static-playlists/pl-9")
        #expect(result == .queued(operationId: "op-delete"))
        #expect(try await client.deleteSharedPlaylist("nope") == .alreadyGone)
    }

    /// For you and Browse more on v3: `forYou`, then `categories` (`genre-<id>`, moods, decades) read as the shelves;
    /// Popular (`genre-0`) keeps id 0; only Deezer's playlists are kept (the only ones Add flow and a page can open).
    @Test func shelf_v3ReadsCategories() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let client = try await Self.v3Client(stub)
        let shelf = try await client.editorialShelf()
        #expect(stub.asked.last == "GET /api/discover/playlists")
        #expect(shelf.forYou.map(\.id) == ["908622995", "1479458365"])
        #expect(shelf.genres.map(\.name) == ["Popular", "Pop", "Chill"])
        #expect(shelf.genres.first?.id == 0 && shelf.genres[1].id == 132)
        #expect(Set(shelf.genres.map(\.id)).count == 3, "every shelf its own id")
        let odd = try AurralEditorialShelf.decode(Data(#"""
            {"forYou":[{"provider":"deezer","id":"1","name":"A"},{"provider":"community","id":"x","name":"B"},
                       {"provider":"mix","id":"m","name":"C"},{"id":"2","name":"No provider"}],
             "categories":[{"id":"genre-x","name":"Odd","playlists":[{"provider":"deezer","id":"3","name":"D"}]}]}
            """#.utf8))
        #expect(odd.forYou.map(\.id) == ["1", "2"])
        #expect(odd.genres.count == 1 && odd.genres[0].id >= 1_000_000)
    }

    @Test func links_v3() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let client = try await Self.v3Client(stub)
        let links = try await client.editorialLinks(artist: "Stub Arrows", album: "Wide Open", deezerAlbumId: "1001")
        #expect(stub.asked.last == "GET /api/discover/playlists/links")
        #expect(links.artistMBID != nil && links.albumMBID != nil)
    }

    /// The v3 stub's status and permissions: `staticPlaylists` with owners and dates, `accessPlaylists`.
    @Test func stubV3StatusAndPermissions() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        stub.addUser(id: 2, username: "sam", password: "pw-sam")
        stub.setPermissions(AurralPermissions(accessFlow: true, addArtist: true, addAlbum: true), for: "sam")
        stub.addSharedPlaylist(id: "pl-9", name: "Indie Picks", provider: nil, owner: 2, songs: [("One", "A", 1_000)])
        let login = try await AurralClient.signIn(base: stub.base, username: "sam", password: "pw-sam", transport: stub)
        #expect(login.user.canAddFlow, "accessPlaylists")
        let session = AurralSession(username: "sam", password: "pw-sam", login: login)
        let client = AurralClient(base: stub.base, session: session, transport: stub)
        let status = try await client.status()
        #expect(status.sharedPlaylists.map(\.id) == ["pl-9"])
        #expect(status.sharedPlaylists.first?.createdAt != nil && status.sharedPlaylists.first?.ownerUsername == "sam")
        var request = URLRequest(url: stub.base.appending(path: "api/playlists/status"))
        request.setValue("Bearer " + login.token, forHTTPHeaderField: "Authorization")
        let (data, _) = try await stub.send(request)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["staticPlaylists"] != nil && body["sharedPlaylists"] == nil, "Aurral 3's key only")
        var me = URLRequest(url: stub.base.appending(path: "api/auth/me"))
        me.setValue("Bearer " + login.token, forHTTPHeaderField: "Authorization")
        let user = try #require(try JSONSerialization.jsonObject(with: try await stub.send(me).0) as? [String: Any])
        let permissions = try #require((user["user"] as? [String: Any])?["permissions"] as? [String: Any])
        #expect(permissions["accessPlaylists"] as? Bool == true && permissions["accessFlow"] == nil)
    }
}
