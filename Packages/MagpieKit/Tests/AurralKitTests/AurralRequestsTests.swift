import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import AurralKit

/// Round 29 E4 (owner, 2026-11-23, Q10; D391–D395): getting music through Aurral 3 in Aurral only. Seven routes (53 in
/// all): the album request, the song request, an album's progress, the user's activity, a song's stop and try again, and
/// an album's stop. Each write has its exact body and is sent once; ids are checked before anything is built. Shapes from
/// Aurral 3.0.1 (`routes/library/handlers/albums.ts`, `downloads.ts`, `routes/requests.ts`,
/// `routes/playlists/handlers/jobs.ts`, `services/albumJobs.ts` `summarizeAlbum`, `services/aurralHistoryRequests.ts`).
@Suite struct AurralRequestsTests {
    let stub: StubAurral
    let client: AurralClient

    static let album = MBID("1dc4c347-a1db-32aa-b14f-bc9cc507b843")!
    static let artist = MBID("a74b1b7f-71a5-4011-9441-d0b5e4122711")!
    static let track = MBID("0383dadf-2a4e-4d10-a46a-e9e041da8eb3")!

    init() {
        stub = StubAurral()
        stub.useAurral3()
        client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
    }

    static var albumAsk: AurralAlbumAsk {
        AurralAlbumAsk(albumMbid: album, albumName: "Blue Hour", artistMbid: artist, artistName: "Jordan & the Hum")
    }

    func body(_ request: URLRequest?) -> [String: Any] {
        request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    // MARK: - The allow-list (D393)

    @Test func allowList_is53Routes() {
        #expect(AurralRoute.allCases.count == 54, "round 40 A1 adds Update now (D586)")
        let routes: [(String, String, AurralRoute)] = [
            ("POST", "api/library/albums/request", .aurralAlbumRequest),
            ("POST", "api/library/downloads/track", .aurralTrackRequest),
            ("GET", "api/library/albums/123456789012/status", .aurralAlbumStatus),
            ("GET", "api/requests", .aurralRequests),
            ("POST", "api/playlists/jobs/8b2c-41d0_a/cancel", .aurralJobCancel),
            ("POST", "api/playlists/jobs/8b2c-41d0_a/retry", .aurralJobRetry),
            ("POST", "api/library/albums/42/cancel", .aurralAlbumCancel),
        ]
        for (method, path, route) in routes {
            #expect(AurralRoute.route(method: method, path: path) == route, "\(method) \(path)")
            #expect(route.queryNames.isEmpty && route.isAuthorised, "\(route)")
            #expect(route.spelling == .v2_3x, "\(route) goes only to Aurral 3")
            #expect(!AurralRoute.isAllowed(method: method, path: path, contract: .v1_213), "\(route) never to 2.13")
            #expect(!AurralRoute.isAllowed(method: method, path: path, contract: .none), "\(route) never unvouched")
            #expect(AurralRoute.isAllowed(method: method, path: path, contract: .v2_3x), "\(route)")
        }
        let refused: [(String, String)] = [
            ("GET", "api/library/albums/request"), ("PUT", "api/library/albums/request"),
            ("POST", "api/library/albums/request/x"), ("GET", "api/library/downloads/track"),
            ("POST", "api/library/downloads/tracks"), ("POST", "api/library/downloads/tracks/1/research"),
            ("GET", "api/library/albums/1234567890123/status"), ("GET", "api/library/albums/abc/status"),
            ("GET", "api/library/albums/-1/status"), ("POST", "api/library/albums/1/status"),
            ("GET", "api/requests/page"), ("POST", "api/requests"), ("GET", "api/requests/x"),
            ("POST", "api/playlists/jobs/cancel"), ("POST", "api/playlists/jobs/a b/cancel"),
            ("POST", "api/playlists/jobs/../retry"), ("GET", "api/playlists/jobs/job-1/retry"),
            ("POST", "api/playlists/jobs/job-1/manual-search"), ("POST", "api/library/albums/1/cancel/x"),
            ("POST", "api/library/albums/x1/cancel"), ("DELETE", "api/library/albums/1"),
            ("POST", "api/library/artists"), ("GET", "api/plugins"), ("GET", "api/settings"),
            ("GET", "api/library/files/read-only-folders"), ("POST", "api/playlists/research-missing"),
        ]
        for (method, path) in refused { #expect(!AurralRoute.isAllowed(method: method, path: path), "\(method) \(path)") }
    }

    /// The writes: A's twenty-four and E4's five (both requests, the song's stop and try again, the album's stop), and
    /// round 40 A1's Update now (D586).
    @Test func theWritesAreExactlyTwentyNine() {
        let writes = Set(AurralRoute.allCases.filter { $0.method != "GET" })
        #expect(writes.count == 30)
        #expect(writes.isSuperset(of: [.aurralAlbumRequest, .aurralTrackRequest, .aurralJobCancel, .aurralJobRetry,
                                       .aurralAlbumCancel]))
        #expect(AurralRoute.aurralAlbumStatus.method == "GET" && AurralRoute.aurralRequests.method == "GET")
    }

    // MARK: - Get this album (D393, D394)

    @Test func albumRequest_exactBody() async throws {
        let asked = try await client.askForAlbum(Self.albumAsk)
        #expect(stub.asked == ["POST /api/library/albums/request"], "sent once")
        let sent = try #require(stub.requests.last)
        #expect(sent.url?.query == nil)
        let text = String(decoding: sent.httpBody ?? Data(), as: UTF8.self)
        #expect(text == #"{"albumMbid":"1dc4c347-a1db-32aa-b14f-bc9cc507b843","albumName":"Blue Hour","artistMbid":"a74b1b7f-71a5-4011-9441-d0b5e4122711","artistName":"Jordan & the Hum"}"#,
                "exactly the four keys, sorted")
        #expect(asked.albumId == "7")
        #expect(asked.jobIds == ["job-a1", "job-a2"])
        #expect(asked.progress?.phase == .gettingSongs(done: 0, of: 2))
    }

    @Test func albumRequest_namesBoundedAndRefusedUnsent() async throws {
        var long = Self.albumAsk
        long.albumName = String(repeating: "é", count: 251)   // 502 UTF-8 bytes
        await #expect(throws: AurralError.self) { _ = try await client.askForAlbum(long) }
        var blank = Self.albumAsk
        blank.artistName = "   "
        await #expect(throws: AurralError.self) { _ = try await client.askForAlbum(blank) }
        #expect(stub.requests.isEmpty, "nothing was sent")
        var edge = Self.albumAsk
        edge.albumName = String(repeating: "é", count: 250)   // 500 bytes: allowed
        _ = try await client.askForAlbum(edge)
        #expect(stub.requests.count == 1)
    }

    @Test func albumRequest_noPermissionIs403() async throws {
        stub.setPermissions(.init(accessFlow: true, addArtist: true, addAlbum: false), for: StubAurral.defaultUsername)
        stub.setRole("user", for: StubAurral.defaultUsername)
        await #expect(throws: AurralError.notPermitted) { _ = try await client.askForAlbum(Self.albumAsk) }
        #expect(stub.requests.count == 1, "never sent again")
    }

    @Test func albumRequest_progressStates() async throws {
        let asked = try await client.askForAlbum(Self.albumAsk)
        let id = try #require(asked.albumId)
        stub.setAlbumProgress(id, status: "downloading", total: 10, available: 4)
        #expect(try await client.albumProgress(albumId: id).phase == .gettingSongs(done: 4, of: 10))
        stub.setAlbumProgress(id, status: "complete", total: 10, available: 10)
        #expect(try await client.albumProgress(albumId: id).phase == .inLibrary)
        stub.setAlbumProgress(id, status: "partial", total: 10, available: 8, failed: 2)
        #expect(try await client.albumProgress(albumId: id).phase == .couldntGet(2))
        stub.setAlbumProgress(id, status: "failed", total: 1, available: 0, failed: 1)
        #expect(try await client.albumProgress(albumId: id).phase == .couldntGet(1))
        stub.setAlbumProgress(id, status: "cancelled", total: 10, available: 3)
        #expect(try await client.albumProgress(albumId: id).phase == .stopped)
        stub.setAlbumProgress(id, status: "missing", total: 10, available: 0)
        #expect(try await client.albumProgress(albumId: id).phase == .asked)
        #expect(stub.asked.filter { $0.hasSuffix("/status") }.count == 6)
        for bad in ["", "abc", "1/2", "1234567890123", "-4", "../plugins"] {
            await #expect(throws: AurralError.self, "\(bad)") { _ = try await client.albumProgress(albumId: bad) }
        }
    }

    /// Aurral 3.0.1 says "no download source" in an album's status as `recovery.code` `download_source_missing`
    /// (`albumJobs.ts` `selectStatus`); a `sourceConfigured` key, if a later Aurral sends one, decides first.
    @Test func albumStatus_sourceConfiguredReadLeniently() throws {
        func progress(_ json: String) throws -> AurralAlbumProgress { try AurralAlbumProgress.decode(Data(json.utf8)) }
        #expect(try progress(#"{"status":"blocked","counts":{"total":3,"available":0},"recovery":{"code":"download_source_missing","message":"No download source is configured. Configure slskd …"}}"#).sourceConfigured == false)
        #expect(try progress(#"{"status":"partial","counts":{"total":3,"available":1,"failed":2},"recovery":{"code":"source_failed"}}"#).sourceConfigured == true)
        #expect(try progress(#"{"status":"complete","counts":{"total":3,"available":3}}"#).sourceConfigured == nil)
        #expect(try progress(#"{"status":"complete","sourceConfigured":false,"counts":{"total":3,"available":3}}"#).sourceConfigured == false)
        #expect(try progress(#"{"status":"queued","sourceConfigured":true,"counts":{"total":3,"available":0,"pending":3}}"#).sourceConfigured == true)
        #expect(throws: AurralError.self) { try progress("[]") }
        let huge = try progress(#"{"status":"downloading","counts":{"total":1e300,"available":-5}}"#)
        #expect(huge.total == 0 && huge.available == 0, "nonsense counts are dropped")
    }

    // MARK: - Get this song (D393, D394)

    @Test func trackRequest_exactBody() async throws {
        let full = AurralSongAsk(artistName: "Jordan & the Hum", trackName: "Low Tide", albumName: "Blue Hour",
                                 artistMbid: Self.artist, albumMbid: Self.album, trackMbid: Self.track, durationMs: 201_000)
        #expect(try await client.askForSong(full) == .asked(jobId: "job-s1"))
        #expect(stub.asked == ["POST /api/library/downloads/track"])
        let text = String(decoding: stub.requests.last?.httpBody ?? Data(), as: UTF8.self)
        #expect(text == #"{"albumMbid":"1dc4c347-a1db-32aa-b14f-bc9cc507b843","albumName":"Blue Hour","artistMbid":"a74b1b7f-71a5-4011-9441-d0b5e4122711","artistName":"Jordan & the Hum","durationMs":201000,"trackMbid":"0383dadf-2a4e-4d10-a46a-e9e041da8eb3","trackName":"Low Tide"}"#)
        let bare = AurralSongAsk(artistName: "Sam", trackName: "Morning")
        _ = try await client.askForSong(bare)
        #expect(Set(body(stub.requests.last).keys) == ["artistName", "trackName"], "only what is known")
        var silly = bare
        silly.durationMs = -1
        _ = try await client.askForSong(silly)
        #expect(body(stub.requests.last)["durationMs"] == nil, "a duration that isn't one is left out")
    }

    @Test func trackRequest_alreadyOwned() async throws {
        stub.setSongAnswer(.alreadyOwned)
        #expect(try await client.askForSong(AurralSongAsk(artistName: "Sam", trackName: "Morning")) == .alreadyOwned)
    }

    @Test func trackRequest_alreadyQueued() async throws {
        stub.setSongAnswer(.alreadyQueued)
        #expect(try await client.askForSong(AurralSongAsk(artistName: "Sam", trackName: "Morning"))
                == .alreadyOnTheWay(jobId: "job-q1"))
        #expect(stub.requests.count == 1)
    }

    // MARK: - Activity (D392, D394)

    @Test func activity_decodesTheUsersRequests() async throws {
        stub.setActivity([
            StubAurral.activity(id: "a1", kind: "track_download", status: "processing", track: "Low Tide",
                                jobId: "job-s1", requestedBy: 1),
            StubAurral.activity(id: "a2", kind: "album_requested", status: "completed", track: nil, albumId: "7",
                                requestedBy: 2, albumGrabSource: "plugin:lidarr", requestedAt: "2026-11-20T10:00:00.000Z"),
            StubAurral.activity(id: "a3", kind: "track_download", status: "failed", track: "Morning", jobId: "job-f1",
                                actualSource: "slskd"),
        ])
        let items = try await client.activity()
        #expect(stub.asked == ["GET /api/requests"])
        #expect(stub.requests.last?.url?.query == nil, "no query")
        #expect(items.map(\.id) == ["a1", "a2", "a3"])
        #expect(items[0].jobId == "job-s1" && items[0].requestedBy == 1 && items[0].state == .onTheWay)
        #expect(items[1].albumId == "7" && items[1].requestedBy == 2)
        #expect(items[1].isAlbum && items[1].state == .onTheWay, "an album request reads as on its way until Downloaded")
        let done = try AurralActivity.decodeList(Data(#"[{"id":"d","kind":"album_requested","status":"completed","statusLabel":"Downloaded"}]"#.utf8))
        #expect(done.first?.state == .inLibrary)
        #expect(items[1].sourceIds.contains("plugin:lidarr"))
        #expect(items[1].requestedAt != nil)
        #expect(items[2].state == .couldntGet && items[2].sourceIds == ["aurral", "slskd"])
    }

    @Test func activity_boundedAndLenient() throws {
        let many = (0..<3_000).map { #"{"id":"x\#($0)","status":"pending","title":"T"}"# }.joined(separator: ",")
        #expect(try AurralActivity.decodeList(Data("[\(many)]".utf8)).count == 2_000)
        let odd = #"[{"id":"ok","status":"failed","jobId":"a/b","albumId":"12x","requestedBy":{"id":"nine"}},{"status":"x"},7]"#
        let items = try AurralActivity.decodeList(Data(odd.utf8))
        #expect(items.count == 1)
        #expect(items[0].jobId == nil && items[0].albumId == nil && items[0].requestedBy == nil, "ids that couldn't be sent are dropped")
        #expect(throws: AurralError.self) { try AurralActivity.decodeList(Data("{}".utf8)) }
    }

    // MARK: - Stop and try again (D393, D394)

    @Test func stopAndRetry_exactPathsOnceEach() async throws {
        #expect(try await client.stopSong(jobId: "job-s1") == .done)
        #expect(try await client.trySongAgain(jobId: "job-f1") == .done)
        #expect(try await client.stopAlbum(albumId: "7") == .done)
        #expect(stub.asked == ["POST /api/playlists/jobs/job-s1/cancel", "POST /api/playlists/jobs/job-f1/retry",
                               "POST /api/library/albums/7/cancel"])
        for request in stub.requests { #expect(request.httpBody == nil && request.url?.query == nil, "no body, no query") }
        stub.setJobControlStatus(409)
        #expect(try await client.stopSong(jobId: "job-s1") == .finishedAlready)
        #expect(try await client.trySongAgain(jobId: "job-s1") == .finishedAlready)
        stub.setJobControlStatus(404)
        #expect(try await client.stopSong(jobId: "job-s1") == .notFound)
        stub.setJobControlStatus(403)
        await #expect(throws: AurralError.notPermitted) { _ = try await client.stopSong(jobId: "job-s1") }
        #expect(stub.requests.count == 7, "each sent once")
        for bad in ["", "a b", "a/b", "../x", String(repeating: "a", count: 101)] {
            await #expect(throws: AurralError.self) { _ = try await client.stopSong(jobId: bad) }
            await #expect(throws: AurralError.self) { _ = try await client.trySongAgain(jobId: bad) }
            await #expect(throws: AurralError.self) { _ = try await client.stopAlbum(albumId: bad) }
        }
        #expect(stub.requests.count == 7, "nothing more was sent")
    }

    // MARK: - What Magpie knows about Aurral's sources (D392)

    @Test func sources_bootstrapFlags() async throws {
        let (bootstrap, signals) = try await client.bootstrapWithSources()
        #expect(bootstrap.capabilities.contract == .v2_3x)
        #expect(signals.anySource == false, "the stub's flags start false")
        stub.setSourceFlags(prowlarr: false, ytdlp: true, deemix: false)
        #expect(try await client.bootstrapWithSources().1.anySource == true)
        #expect(stub.asked.allSatisfy { $0 == "GET /api/health/bootstrap" }, "one read each, never the plugins")
    }

    @Test func sources_slskdFromStatus() async throws {
        stub.setSlskdConfigured(true)
        #expect(try await client.soulseekConfigured() == true)
        stub.setSlskdConfigured(false)
        #expect(try await client.soulseekConfigured() == false)
        #expect(stub.asked == ["GET /api/playlists/status", "GET /api/playlists/status"])
    }

    /// Aurral 3.0.1 names a plugin source `plugin:<id>` (`pluginStore.ts` `PLUGIN_SOURCE_PREFIX`), and an album a
    /// plugin fetched carries it on its album grab (`albumGrab.source`) and its tracks (`actualDownloadSource`).
    @Test func lidarr_fromActivitySourceIds() throws {
        let json = #"[{"id":"1","status":"completed","title":"T","source":"unknown","albumGrab":{"source":"plugin:lidarr"}},{"id":"2","status":"completed","title":"T","actualDownloadSource":"plugin:lidarr"},{"id":"3","status":"completed","title":"T","source":"lidarr"},{"id":"4","status":"completed","title":"T","children":[{"id":"4a","status":"completed","title":"T","downloadSource":"plugin:lidarr"}]}]"#
        let items = try AurralActivity.decodeList(Data(json.utf8))
        #expect(items[0].cameThroughLidarr && items[1].cameThroughLidarr && items[3].cameThroughLidarr)
        #expect(!items[2].cameThroughLidarr, "Aurral's legacy \"lidarr\" label for any album request isn't the plugin")
    }
}

/// Round 29 E4 fix round 1 (task I1, M1): whether Aurral made the album for this request, and an album Aurral can't get
/// for want of a source.
@Suite struct AurralRequestsFixRound1Tests {
    @Test func albumAsked_createdAlbumRead() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let client = AurralClient(base: stub.base, session: stub.signedInSession(), transport: stub)
        #expect(try await client.askForAlbum(AurralRequestsTests.albumAsk).createdAlbum)
        stub.setAlbumAlreadyRequested(true)
        #expect(try await !client.askForAlbum(AurralRequestsTests.albumAsk).createdAlbum, "an album Aurral already had")
        #expect(try AurralAlbumAsked.decode(Data(#"{"album":{"id":3}}"#.utf8)).createdAlbum == false, "unsaid is not made")
    }

    @Test func albumPhase_blockedNoSourceIsCantGetYet() throws {
        let blocked = try AurralAlbumProgress.decode(Data(#"{"status":"blocked","counts":{"total":3,"available":0},"recovery":{"code":"download_source_missing"}}"#.utf8))
        #expect(blocked.phase == .cantGetYet)
        let review = try AurralAlbumProgress.decode(Data(#"{"status":"blocked","counts":{"total":3,"available":1},"recovery":{"code":"review_required"}}"#.utf8))
        #expect(review.phase == .gettingSongs(done: 1, of: 3))
    }
}
