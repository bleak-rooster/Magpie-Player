import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import Search
import Testing
@testable import Magpie

/// Round 29 E4 (owner, 2026-11-23, Q10; D391, D393–D395): getting music through Aurral in Aurral only. Lidarr's and
/// Soulseek's own screens step aside and are sent nothing; Get this album and Get this song are sent once on the tap;
/// Library › Requests lists the user's own requests, with Stop (after its confirmation) and Try again only on them.
@MainActor @Suite(.serialized) final class AurralRequestsAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    static let lidarr = LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")
    static let slskd = SlskdConnection(base: URL(string: "http://192.168.1.2:5030")!, apiKey: "test-key")
    static let album = NotYetAlbum(title: "Blue Hour", artist: "Jordan & the Hum",
                                   mbid: MBID("1dc4c347-a1db-32aa-b14f-bc9cc507b843"),
                                   artistMBID: MBID("a74b1b7f-71a5-4011-9441-d0b5e4122711"))
    static let song = OutsideSong(title: "Low Tide", artist: "Jordan & the Hum", album: "Blue Hour", duration: 201)

    /// Requests to Lidarr's (8686) or slskd's (5030) address.
    var lidarrOrSlskdAsked: [URLRequest] { f.transport.navidrome.requests.filter { [8686, 5030].contains($0.url?.port) } }
    var aurralWrites: [String] { f.aurral.asked.filter { !$0.hasPrefix("GET ") && !$0.hasSuffix("/auth/login") } }

    // MARK: - Lidarr and Soulseek step aside (D391)

    @Test func aurralOnly_lidarrScreensHidden() async throws {
        try f.lidarrStore.save(Self.lidarr)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(model.lidarr != nil, "still connected (E1's choice is unaffected)")
        #expect(!model.lidarrInUse && model.lidarrStepsAside)
        #expect(model.lidarrClient == nil, "nothing can be sent to Lidarr")
        #expect(!model.outsideSongMenuAvailable && model.libraryActions == .hidden, "no Try, Add to library or Add artist")
        #expect(ArtistLidarrModel(model: model, name: "Sam", mbid: nil).presentation == nil, "no Add artist or monitoring line")
        #expect(!model.showsFinishSettingUp, "Home's Lidarr set-up card steps aside")
        #expect(model.libraryRows.contains(.requests), "Library › Requests is Aurral's")
        #expect(OutsideSongMenu.isAvailable(model), "the ⋯ menu holds Get this song")
        #expect(model.runner == nil, "Lidarr's request runner isn't built")
    }

    @Test func aurralOnly_slskdPagesHidden() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.slskd = Self.slskd
        #expect(model.slskdStepsAside && model.slskdAccess == nil)
        #expect(await model.readSlskdServerState() == nil)
        #expect(AurralRequestCopy.footerHidden
                == "Lidarr and Soulseek pages in Magpie are hidden while your library plays from Aurral only.")
    }

    @Test func aurralOnly_nothingToLidarrOrSlskd() async throws {
        try f.lidarrStore.save(Self.lidarr)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.slskd = Self.slskd
        _ = await model.lidarrAudit()
        await model.refreshSlskdState()
        model.rebuildRunner()
        model.pollRequests()
        _ = try? await model.artistLidarrState(name: "Sam", mbid: nil)
        await model.getAurralSong(Self.song)
        #expect(lidarrOrSlskdAsked.isEmpty, "Lidarr and slskd heard nothing: \(lidarrOrSlskdAsked.compactMap(\.url?.path))")
    }

    /// Controller ruling (2026-11-24, option A; D391): in Aurral only, Try is unavailable and every Try, Add to library
    /// and Add artist path (Search's and Made for you's not-yet rows, the outside album page and its tracks, the ⋯ menus)
    /// sends nothing to Lidarr or slskd, even with both saved; Get this song takes their place.
    @Test func ruling_tryNeverReachesLidarrOrSlskd() async throws {
        try f.lidarrStore.save(Self.lidarr)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.slskd = Self.slskd
        #expect(model.tryAvailability == .aurralOnly && model.tryAvailability.message == "Use Get this song instead.")
        #expect(!model.showsFinishSettingUp)
        let recording = ExternalRecording(recordingMBID: MBID("0383dadf-2a4e-4d10-a46a-e9e041da8eb3"), title: "Low Tide",
                                          artist: "Jordan & the Hum", source: .lidarr)
        await #expect(throws: (any Error).self) { _ = try await model.tryRecording(recording) }
        await model.tryOutside(Self.song)
        await model.tryOutsideAlbum(OutsideAlbumRef(Self.album))
        await model.addToLibrary(Self.song)
        await model.addAlbumToLibrary(OutsideAlbumRef(Self.album))
        await model.addArtist(of: Self.song)
        #expect(lidarrOrSlskdAsked.isEmpty, "Lidarr and slskd heard nothing")
        #expect(model.aurralGettingShown, "Get this song is offered in their place")
    }

    @Test func navidromeMode_tryUnchanged() async throws {
        try f.lidarrStore.save(Self.lidarr)
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        #expect(model.tryAvailability != .aurralOnly)
    }

    @Test func navidromeMode_lidarrUnchanged() async throws {
        try f.lidarrStore.save(Self.lidarr)
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        #expect(model.lidarrInUse && !model.lidarrStepsAside && model.lidarrClient != nil)
        #expect(model.outsideSongMenuAvailable)
        #expect(!model.aurralGettingShown && model.aurralAlbumControl(Self.album) == .hidden)
        #expect(model.aurralGettingFooter == nil, "Settings' Getting new music shows only in Aurral only")
        await model.getAurralSong(Self.song)
        #expect(aurralWrites.isEmpty, "nothing asked of Aurral outside Aurral only")
    }

    /// Back to Navidrome (with Aurral): Lidarr's client and runner come back.
    @Test func switchBack_lidarrReturns() async throws {
        try f.lidarrStore.save(Self.lidarr)
        let model = try await f.aurralOnlyBesideNavidrome()
        defer { model.signOut() }
        #expect(model.lidarrClient == nil && model.runner == nil)
        #expect(await model.switchLibrary(to: .navidrome) == .switched)
        #expect(model.lidarrClient != nil && model.lidarrInUse)
        #expect(model.runner != nil, "the runner is built again")
    }

    // MARK: - Get this album (D394)

    @Test func albumRequest_onTapOnce() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(model.aurralAlbumControl(Self.album) == .offer)
        async let first = model.getAurralAlbum(Self.album)
        async let second = model.getAurralAlbum(Self.album)
        _ = await (first, second)
        _ = await model.getAurralAlbum(Self.album)   // a third tap after it was asked: nothing
        #expect(aurralWrites == ["POST /api/library/albums/request"], "sent once")
        #expect(model.aurralAlbumControl(Self.album) == .asked(.gettingSongs(done: 0, of: 2)))
        let connection = try #require(model.discover.connection)
        let saved = try #require(f.defaults.data(forKey: AppModel.aurralOwnRequestsKeyPrefix + AppModel.aurralAccountKey(connection)))
        let own = try JSONDecoder().decode(AurralOwnRequests.self, from: saved)
        #expect(own.albumIds == ["7"] && own.jobIds == ["job-a1", "job-a2"], "kept as the user's own")
    }

    @Test func albumRequest_progressStates() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let group = try #require(Self.album.mbid)
        _ = await model.getAurralAlbum(Self.album)
        #expect(model.aurralAlbumStillMoving(group))
        f.aurral.setAlbumProgress("7", status: "downloading", total: 10, available: 3)
        await model.refreshAurralAlbum(group)
        #expect(model.aurralAlbumControl(Self.album) == .asked(.gettingSongs(done: 3, of: 10)))
        #expect(AurralRequestCopy.phase(.gettingSongs(done: 3, of: 10)).text == "Getting songs: 3 of 10")
        f.aurral.setAlbumProgress("7", status: "partial", total: 10, available: 9, failed: 1)
        await model.refreshAurralAlbum(group)
        #expect(model.aurralAlbumControl(Self.album) == .asked(.couldntGet(1)))
        #expect(AurralRequestCopy.phase(.couldntGet(1)).text == "Couldn\u{2019}t get 1 song")
        #expect(AurralRequestCopy.phase(.couldntGet(2)).text == "Couldn\u{2019}t get 2 songs")
        #expect(!model.aurralAlbumStillMoving(group), "reading stops")
        f.aurral.setActivity([StubAurral.activity(id: "t1", kind: "track_download", status: "failed", track: "Low Tide",
                                                  jobId: "job-a2", albumId: "7")])
        _ = await model.tryAurralAlbumAgain(group)
        #expect(aurralWrites == ["POST /api/library/albums/request", "POST /api/playlists/jobs/job-a2/retry"],
                "only the album's own failed song is tried again, once")
        f.aurral.setAlbumProgress("7", status: "complete", total: 10, available: 10)
        await model.refreshAurralAlbum(group)
        #expect(model.aurralAlbumControl(Self.album) == .asked(.inLibrary))
        #expect(AurralRequestCopy.phase(.inLibrary).text == "In your library")
    }

    @Test func albumRequest_tenMinutesAtMost() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let group = try #require(Self.album.mbid)
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        model.discover.now = { now }
        _ = await model.getAurralAlbum(Self.album)
        now += 9 * 60
        #expect(model.aurralAlbumStillMoving(group))
        now += 2 * 60
        #expect(!model.aurralAlbumStillMoving(group), "the page stops reading after 10 minutes")
    }

    // MARK: - Get this song (D394)

    @Test func trackRequest_answersSaid() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.getAurralSong(Self.song)
        #expect(model.libraryEdits.notice?.text == "Asked for")
        let sent = try #require(f.aurral.requests.last?.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(body["durationMs"] as? Int == 201_000 && body["albumName"] as? String == "Blue Hour")
        f.aurral.setSongAnswer(.alreadyOwned)
        await model.getAurralSong(Self.song)
        #expect(model.libraryEdits.notice?.text == "Already in your library")
        f.aurral.setSongAnswer(.alreadyQueued)
        await model.getAurralSong(Self.song)
        #expect(model.libraryEdits.notice?.text == "Already on the way")
        #expect(aurralWrites.count == 3, "one send per tap")
    }

    // MARK: - Library › Requests (D394)

    func activity() {
        f.aurral.setActivity([
            StubAurral.activity(id: "mine-song", kind: "track_download", status: "processing", track: "Low Tide", jobId: "job-s1"),
            StubAurral.activity(id: "named-mine", kind: "track_download", status: "failed", track: "Morning", jobId: "job-x",
                                requestedBy: 1),
            StubAurral.activity(id: "sams", kind: "track_download", status: "processing", track: "Gym", jobId: "job-sam",
                                requestedBy: 2),
            StubAurral.activity(id: "sams-album", kind: "album_requested", status: "requested", track: nil, albumId: "99",
                                requestedBy: 2),
            StubAurral.activity(id: "mine-album", kind: "album_requested", status: "requested", track: nil, albumId: "7"),
        ])
    }

    @Test func requests_listOwnOnly() async throws {
        let model = try await f.aurralOnly()   // the stub's user is an admin: Aurral shows them everyone's
        defer { model.signOut() }
        _ = await model.getAurralAlbum(Self.album)
        await model.getAurralSong(Self.song)
        activity()
        await model.loadAurralActivity()
        #expect(model.aurralRequestRows.map(\.id) == ["mine-song", "named-mine", "mine-album"])
        #expect(model.aurralOnTheirWay == 2)
        #expect(model.libraryRows.contains(.requests))
    }

    @Test func requests_stopConfirmsThenOnce() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.getAurralSong(Self.song)
        _ = await model.getAurralAlbum(Self.album)
        activity()
        await model.loadAurralActivity()
        let rows = model.aurralRequestRows
        let song = try #require(rows.first { $0.id == "mine-song" })
        let album = try #require(rows.first { $0.id == "mine-album" })
        #expect(model.canStopAurralRequest(song) && model.canStopAurralRequest(album))
        let before = aurralWrites.count
        #expect(await model.stopAurralRequest(song) == nil)
        #expect(await model.stopAurralRequest(song) == nil, "a second tap after it stopped sends nothing")
        #expect(await model.stopAurralRequest(album) == nil)
        #expect(Array(aurralWrites.dropFirst(before)) == ["POST /api/playlists/jobs/job-s1/cancel", "POST /api/library/albums/7/cancel"])
        #expect(model.aurralRequestState(song) == .stopped)
        #expect(AurralRequestCopy.stopSongTitle == "Stop getting this song?" && AurralRequestCopy.stopAlbumTitle == "Stop getting this album?")
        #expect(AurralRequestCopy.stopMessage == "Songs already in your library stay.")
        #expect(AurralRequestCopy.stop == "Stop" && AurralRequestCopy.keepGoing == "Keep going")
    }

    @Test func requests_retryOwnFailedOnly() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.getAurralSong(Self.song)
        activity()
        await model.loadAurralActivity()
        let all = model.aurralGetting.activity ?? []
        let failedMine = try #require(all.first { $0.id == "named-mine" })
        let onItsWay = try #require(all.first { $0.id == "mine-song" })
        #expect(model.canTryAurralRequestAgain(failedMine))
        #expect(!model.canTryAurralRequestAgain(onItsWay), "only a song that failed or was stopped")
        let before = aurralWrites.count
        #expect(await model.tryAurralRequestAgain(failedMine) == nil)
        #expect(await model.tryAurralRequestAgain(onItsWay) == nil)
        #expect(Array(aurralWrites.dropFirst(before)) == ["POST /api/playlists/jobs/job-x/retry"])
    }

    @Test func requests_adminCantStopOthers() async throws {
        let model = try await f.aurralOnly()   // an Aurral admin
        defer { model.signOut() }
        activity()
        await model.loadAurralActivity()
        let all = model.aurralGetting.activity ?? []
        for id in ["sams", "sams-album"] {
            let item = try #require(all.first { $0.id == id })
            #expect(!model.canStopAurralRequest(item) && !model.canTryAurralRequestAgain(item), "\(id)")
            #expect(await model.stopAurralRequest(item) == nil)
            #expect(await model.tryAurralRequestAgain(item) == nil)
        }
        #expect(aurralWrites.isEmpty, "nothing sent for another person's download")
    }

    // MARK: - Hidden, never dead (D395)

    @Test func noAddAlbum_hiddenAnd403Explained() async throws {
        f.aurral.setRole("user", for: StubAurral.defaultUsername)
        f.aurral.setPermissions(.init(accessFlow: true, addArtist: true, addAlbum: false), for: StubAurral.defaultUsername)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.refreshAurralCapabilities(force: true)
        #expect(!model.aurralGettingShown && model.aurralAlbumControl(Self.album) == .hidden)
        #expect(!OutsideSongMenu.isAvailable(model))
        #expect(model.aurralGettingFooter == .noPermission)
        #expect(model.aurralGettingFooter?.text == "Your Aurral account can\u{2019}t add music. Whoever runs your Aurral can turn it on.")
        await model.getAurralSong(Self.song)
        #expect(aurralWrites.isEmpty, "hidden: nothing sent")
        #expect(model.aurralRequestMessage(AurralError.notPermitted) == "Your Aurral account can\u{2019}t add music.")
    }

    @Test func noAddArtistInAurralOnly() async throws {
        try f.lidarrStore.save(Self.lidarr)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(ArtistLidarrModel(model: model, name: "Sam", mbid: nil).presentation == nil)
        #expect(!OutsideSongMenu.items(onItsWay: false).isEmpty, "Lidarr's menu items exist, but not in Aurral only")
        #expect(!model.outsideSongMenuAvailable)
        #expect(!AurralRoute.isAllowed(method: "POST", path: "api/library/artists"), "Aurral's artist add is never sent")
    }

    @Test func offline_requestsHidden() async throws {
        let model = try await f.aurralOnly()
        defer { model.setOfflineMode(on: false); model.signOut() }
        model.setOfflineMode(on: true)
        #expect(model.aurralAlbumControl(Self.album) == .offline)
        let asked = f.aurral.requests.count
        _ = await model.getAurralAlbum(Self.album)
        await model.getAurralSong(Self.song)
        await model.loadAurralActivity()
        #expect(f.aurral.requests.count == asked, "nothing is asked offline")
    }

    /// The round's four setups (Navidrome alone; + Lidarr; + Aurral; all): Aurral's requests never show, nothing of this
    /// is sent, Lidarr's Requests row only with Lidarr.
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func fourSetups_requests(_ lidarr: Bool, _ aurral: Bool) async throws {
        if lidarr { try f.lidarrStore.save(Self.lidarr) }
        let model = f.makeModel()
        try await model.signIn(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        defer { model.signOut() }
        if aurral {
            _ = try await model.connectAurral(base: f.aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
        }
        #expect(!model.aurralGettingShown && model.aurralGettingFooter == nil)
        #expect(model.lidarrInUse == lidarr && (model.lidarrClient != nil) == lidarr)
        #expect(model.libraryRows.contains(.requests) == lidarr)
        await model.getAurralSong(Self.song)
        _ = await model.getAurralAlbum(Self.album)
        await model.loadAurralActivity()
        #expect(!f.aurral.asked.contains { $0.contains("/api/requests") || $0.contains("/api/library/albums")
            || $0.contains("/api/library/downloads") })
    }
}

/// Round 29 E4 (plan §7.2): E4's cells of the Aurral-only matrix. Each cell runs with Aurral able to get music (Lidarr
/// seen, and not) and unable, and with and without `addAlbum`; Lidarr and slskd receive nothing.
extension AurralOnlyMatrix {
    static var e4Checks: [(name: String, check: Check)] {
        [("getting music through Aurral", { model, f, cell in
            let album = AurralRequestsAppTests.album
            model.slskd = AurralRequestsAppTests.slskd
            // Before the switch (Navidrome with Aurral, ± Lidarr) Lidarr is in use; from here on it hears nothing.
            func toLidarrOrSlskd() -> Int { f.transport.navidrome.requests.filter { [8686, 5030].contains($0.url?.port) }.count }
            let heard = toLidarrOrSlskd()
            for (canAdd, source, lidarrSeen) in [(true, AurralSourceAnswer.unknown, false), (true, .yes, true),
                                                 (true, .no, false), (false, .yes, false)] {
                f.aurral.setRole(canAdd ? "admin" : "user", for: StubAurral.defaultUsername)
                f.aurral.setPermissions(.init(accessFlow: true, addArtist: true, addAlbum: canAdd), for: StubAurral.defaultUsername)
                if !model.isOffline { await model.refreshAurralCapabilities(force: true) }
                // Fix round 1 (task M10): offline nothing is read, so the last read stands: asserted, never skipped.
                let read = model.discover.bootstrap?.user?.canAddAlbum == true
                #expect(model.isOffline ? read : read == canAdd, "\(cell) canAdd=\(canAdd)")
                let canAdd = read
                model.noteAurralSources(source, at: .distantFuture)
                if lidarrSeen {
                    f.aurral.setActivity([StubAurral.activity(id: "l", kind: "album_requested", status: "downloaded",
                                                              track: nil, albumId: "5", requestedBy: 1,
                                                              albumGrabSource: "plugin:lidarr",
                                                              requestedAt: ISO8601DateFormatter().string(from: Date()))])
                    await model.loadAurralActivity()
                }
                let shown = canAdd && source != .no
                #expect(model.aurralGettingShown == shown, "\(cell) canAdd=\(canAdd) source=\(source)")
                #expect(model.aurralAlbumControl(album) == (shown ? (model.isOffline ? .offline : .offer) : .hidden), "\(cell)")
                let footer: AurralGettingFooter = !canAdd ? .noPermission : source == .no ? .noSource
                    : (model.albumsThroughLidarr ? .throughLidarr : .ownSources)
                #expect(model.aurralGettingFooter == footer, "\(cell) canAdd=\(canAdd) source=\(source)")
                if lidarrSeen, !model.isOffline, canAdd { #expect(model.aurralGettingFooter == .throughLidarr, "\(cell)") }
                model.aurralGetting.sourcesReadAt = nil
            }
            #expect(!model.lidarrInUse && model.lidarrClient == nil && model.slskdAccess == nil, "\(cell)")
            // Controller ruling (option A): Try is never available and its every path sends nothing to Lidarr or slskd.
            #expect(model.tryAvailability == (model.isOffline ? .offline : .aurralOnly), "\(cell)")
            await model.tryOutside(AurralRequestsAppTests.song)
            await model.tryOutsideAlbum(OutsideAlbumRef(album))
            await model.addToLibrary(AurralRequestsAppTests.song)
            await model.addAlbumToLibrary(OutsideAlbumRef(album))
            await model.addArtist(of: AurralRequestsAppTests.song)
            #expect(!model.outsideSongMenuAvailable && model.libraryActions == .hidden, "\(cell): no Try or Add")
            #expect(model.libraryRows.contains(.requests) == !model.isOffline, "\(cell): Requests is Aurral's online")
            await model.refreshSlskdState()
            _ = await model.lidarrAudit()
            #expect(toLidarrOrSlskd() == heard, "\(cell): Lidarr and slskd hear nothing")
         })]
    }
}
