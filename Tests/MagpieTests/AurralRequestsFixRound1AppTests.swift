import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import Search
import Testing
@testable import Magpie

/// Round 29 E4 fix round 1 (task review I1, I2, M1–M11): never another person's request as the user's own; the words;
/// what shows before Aurral is read, offline and after a relaunch; an answer for another account is dropped.
@MainActor @Suite(.serialized) final class AurralRequestsFixRound1AppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    static let album = AurralRequestsAppTests.album
    static let song = AurralRequestsAppTests.song
    var aurralWrites: [String] { f.aurral.asked.filter { !$0.hasPrefix("GET ") && !$0.hasSuffix("/auth/login") } }

    func own(_ model: AppModel) throws -> AurralOwnRequests {
        let connection = try #require(model.discover.connection)
        guard let data = f.defaults.data(forKey: AppModel.aurralOwnRequestsKeyPrefix + AppModel.aurralAccountKey(connection)) else {
            return AurralOwnRequests()
        }
        return try JSONDecoder().decode(AurralOwnRequests.self, from: data)
    }

    // MARK: - I1

    @Test func requests_alreadyQueuedIsNotOwn() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.aurral.setSongAnswer(.alreadyQueued)
        await model.getAurralSong(Self.song)
        #expect(try own(model).jobIds.isEmpty, "a song already on its way may be someone else's")
        f.aurral.setRole("user", for: StubAurral.defaultUsername)   // Aurral names sam as the requester
        f.aurral.setActivity([StubAurral.activity(id: "q", kind: "track_download", status: "processing", track: "Low Tide",
                                                  jobId: "job-q1", requestedBy: 2)])
        await model.loadAurralActivity()
        let item = try #require(model.aurralGetting.activity?.first)
        #expect(!model.canStopAurralRequest(item))
        #expect(await model.stopAurralRequest(item) == nil)
        #expect(aurralWrites == ["POST /api/library/downloads/track"], "never a stop for sam's job")
    }

    @Test func requests_existingAlbumIsNotOwn() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.aurral.setAlbumAlreadyRequested(true)
        _ = await model.getAurralAlbum(Self.album)
        let saved = try own(model)
        #expect(saved.albumIds.isEmpty && saved.jobIds.isEmpty, "an album Aurral already had isn't the user's request")
        f.aurral.setActivity([
            StubAurral.activity(id: "a", kind: "album_requested", status: "requested", track: nil, albumId: "7", requestedBy: 2),
            StubAurral.activity(id: "t", kind: "track_download", status: "failed", track: "Low Tide", jobId: "job-sam1"),
        ])
        await model.loadAurralActivity()
        for item in model.aurralGetting.activity ?? [] {
            #expect(!model.canStopAurralRequest(item) && !model.canTryAurralRequestAgain(item), "\(item.id)")
            _ = await model.stopAurralRequest(item)
            _ = await model.tryAurralRequestAgain(item)
        }
        _ = await model.tryAurralAlbumAgain(try #require(Self.album.mbid))
        #expect(aurralWrites == ["POST /api/library/albums/request"], "never a stop or try again for sam's album or song")
        #expect(model.aurralRequestRows.isEmpty)
    }

    // MARK: - I2, M1, M7

    @Test func copy_fixRound1() {
        #expect(TryAvailability.aurralOnly.message == "Use Get this song instead.")
        #expect(AurralRequestCopy.phase(.cantGetYet).text == "Can\u{2019}t get this album yet")
        #expect(AurralRequestCopy.nothingYetDetail == "Songs and albums you ask for show up here.")
    }

    // MARK: - M3

    @Test func answerForAnotherAccountIsDropped() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.aurral.setRequestsDelay(.milliseconds(300))
        let asking = Task { await model.getAurralAlbum(Self.album) }
        #expect(await eventually { self.f.aurral.asked.contains("POST /api/library/albums/request") })
        let key = AppModel.aurralOwnRequestsKeyPrefix + AppModel.aurralAccountKey(try #require(model.discover.connection))
        model.disconnectAurral()
        _ = await asking.value
        #expect(f.defaults.data(forKey: key) == nil, "nothing saved for an account that left meanwhile")
        #expect(model.aurralGetting.albums.isEmpty)
    }

    // MARK: - M4

    @Test func tryAgain_hiddenWhenNothingToRetry() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let group = try #require(Self.album.mbid)
        _ = await model.getAurralAlbum(Self.album)
        f.aurral.setAlbumProgress("7", status: "partial", total: 2, available: 1, failed: 1)
        await model.refreshAurralAlbum(group)
        #expect(!model.aurralAlbumRetryable(group), "no failed song of this album in the activity")
        _ = await model.tryAurralAlbumAgain(group)
        #expect(model.aurralAlbumControl(Self.album) == .asked(.couldntGet(1)), "the phase is left alone")
        f.aurral.setActivity([StubAurral.activity(id: "t", kind: "track_download", status: "failed", track: "Low Tide",
                                                  jobId: "job-a2", albumId: "7")])
        await model.loadAurralActivity()
        #expect(model.aurralAlbumRetryable(group))
    }

    // MARK: - M5

    @Test func noPermissionClaimBeforeTheBootstrap() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.discover.bootstrap = nil
        #expect(model.aurralGettingFooter == nil, "nothing said before Aurral is read")
    }

    // MARK: - M6

    @Test func albumProgressRestoredAfterRelaunch() async throws {
        let model = try await f.aurralOnly()
        _ = await model.getAurralAlbum(Self.album)
        let group = try #require(Self.album.mbid)
        let next = await f.relaunch()
        defer { next.signOut() }
        #expect(next.aurralAlbumControl(Self.album) == .asked(.asked), "not offered again")
        f.aurral.setAlbumProgress("7", status: "downloading", total: 2, available: 1)
        await next.refreshAurralCapabilities(force: true)   // as at launch: the session learns Aurral 3's contract
        await next.restoreAurralAlbum(group)
        #expect(next.aurralAlbumControl(Self.album) == .asked(.gettingSongs(done: 1, of: 2)))
    }

    // MARK: - M7, M8

    @Test func offlineWords() async throws {
        let model = try await f.aurralOnly()
        defer { model.setOfflineMode(on: false); model.signOut() }
        model.setOfflineMode(on: true)
        #expect(model.aurralRequestsEmptyTitle == AppModel.offlineCopy, "offline before the first read")
        #expect(model.aurralNotYetRow == .offline)
        model.setOfflineMode(on: false)
        #expect(await eventually { !model.isOffline })
        await model.loadAurralActivity()
        #expect(model.aurralRequestsEmptyTitle == AurralRequestCopy.nothingYet)
        #expect(model.aurralNotYetRow == .getSong)
    }

    // MARK: - M9

    /// A launch before the session is back (waiting for unlock, finishing a switch): Aurral only as saved still holds.
    @Test func lidarrStepsAsideWithoutASession() async throws {
        try f.lidarrStore.save(AurralRequestsAppTests.lidarr)
        let first = try await f.aurralOnly()
        defer { first.signOut() }
        let cold = f.makeModel()
        #expect(cold.session == nil && cold.lidarr != nil)
        #expect(cold.lidarrStepsAside && cold.slskdStepsAside && cold.lidarrClient == nil)
    }

    // MARK: - M10

    @Test func sources_real409FromDownloadSongs() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.aurral.setFlows([.init(id: "flow-1", name: "Weekly")])
        f.aurral.setDownloadSources(configured: false)
        await #expect(throws: AurralError.noDownloader) { try await model.downloadFlowSongs(flowId: "flow-1") }
        #expect(model.aurralGetting.sources == .no && !model.aurralGettingShown)
    }

    // MARK: - M11

    @Test func stepsAside_keepsDisconnect() async throws {
        try f.lidarrStore.save(AurralRequestsAppTests.lidarr)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(AurralRequestCopy.notUsed == "Not used while your library plays from Aurral.")
        model.disconnectLidarr()
        #expect(model.lidarr == nil && f.lidarrStore.load() == nil)
        #expect(!f.transport.navidrome.requests.contains { $0.url?.port == 8686 }, "forgetting sends nothing")
    }

    // MARK: - Fix round 2: signing out of Aurral forgets what this phone asked it for

    @Test func signOut_forgetsTheRequestsSentFromHere() async throws {
        let model = try await f.aurralOnly()
        _ = await model.getAurralAlbum(Self.album)
        let connection = try #require(model.discover.connection)
        let key = AppModel.aurralOwnRequestsKeyPrefix + AppModel.aurralAccountKey(connection)
        #expect(f.defaults.data(forKey: key) != nil)
        model.signOut()
        #expect(f.defaults.data(forKey: key) == nil, "a sign-out keeps no list of this account's requests")
        let again = try await f.aurralOnly()
        defer { again.signOut() }
        #expect(again.aurralAlbumControl(Self.album) == .offer)
    }

    // MARK: - Fix round 2 (R1)

    /// After a relaunch an album's Try again reaches only that album's own songs: one own album plus one own failed song
    /// from another album: the album isn't retryable and no retry is sent.
    @Test func relaunch_albumRetryOnlyItsOwnSongs() async throws {
        let model = try await f.aurralOnly()
        _ = await model.getAurralAlbum(Self.album)
        await model.getAurralSong(Self.song)   // job-s1, the user's own, on another album
        let group = try #require(Self.album.mbid)
        let next = await f.relaunch()
        defer { next.signOut() }
        await next.refreshAurralCapabilities(force: true)
        f.aurral.setAlbumProgress("7", status: "partial", total: 2, available: 1, failed: 1)
        f.aurral.setActivity([StubAurral.activity(id: "other", kind: "track_download", status: "failed", track: "Low Tide",
                                                  jobId: "job-s1", albumId: "99")])
        await next.restoreAurralAlbum(group)
        #expect(next.aurralAlbumControl(Self.album) == .asked(.couldntGet(1)))
        #expect(!next.aurralAlbumRetryable(group), "another album's failed song is never this album's")
        let before = aurralWrites.count
        _ = await next.tryAurralAlbumAgain(group)
        #expect(aurralWrites.count == before, "no retry sent")
        let saved = try own(next)
        #expect(saved.albumJobs["7"] == ["job-a1", "job-a2"] && saved.jobIds.contains("job-s1"),
                "each own album keeps its own songs; the other song stays the user's own, but not this album's")
        // The album's own failed song is retryable, once.
        f.aurral.setActivity([StubAurral.activity(id: "mine", kind: "track_download", status: "failed", track: "Low Tide",
                                                  jobId: "job-a2", albumId: "7")])
        await next.loadAurralActivity()
        #expect(next.aurralAlbumRetryable(group))
        _ = await next.tryAurralAlbumAgain(group)
        #expect(Array(aurralWrites.dropFirst(before)) == ["POST /api/playlists/jobs/job-a2/retry"])
    }
}
