import DesignSystem
import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
import Requests
import Testing
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":true,"name":"Admin","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"admin"}
"""#.utf8)
private let home = URL(string: "http://192.168.1.2:4533")!
private let lidarrBase = URL(string: "http://192.168.1.2:8686")!
private let day: TimeInterval = 24 * 3600
private let t0 = Date(timeIntervalSince1970: 1_900_000_000)

/// Task 6.2a: the Finds shelf (songs of the Finds library + finds on their way), days left, New finds,
/// Finds-mode Try set-up, and finds never scrobbled (D29).
@MainActor
@Suite(.serialized) struct FindsShelfTests {
    let transport = HostSwitchTransport()
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let lidarrStore = MemoryLidarrStore()
    let gateSuite = "magpie-tests-gate-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: "magpie-tests-\(UUID().uuidString)")!
    /// `/api/song` answers 503 (offline launch, server busy).
    let songsFail = OSAllocatedUnfairLock(initialState: false)
    /// `/api/v1/tag` lists `magpie-find` (id 2).
    let hasFindTag = OSAllocatedUnfairLock(initialState: false)
    /// A second song the Finds library lists (a find that landed since the last read).
    let laterFind = OSAllocatedUnfairLock<String?>(initialState: nil)

    init() {
        let t = transport.inner
        t.stub(pathSuffix: "/rest/ping", body: ok)
        t.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        t.stub(pathSuffix: "/rest/scrobble", body: ok)
        // Library 2 (the Finds library) holds one find; the whole library (match index) is empty here.
        let songsFail = self.songsFail, hasFindTag = self.hasFindTag, laterFind = self.laterFind
        t.stub(pathSuffix: "/api/v1/tag") { _ in
            let rows = hasFindTag.withLock { $0 } ? #"[{"id":1,"label":"magpie"},{"id":2,"label":"magpie-find"}]"# : "[]"
            return MockTransport.Response(status: 200, body: Data(rows.utf8))
        }
        t.stub(pathSuffix: "/api/song") { req in
            if songsFail.withLock({ $0 }) { return MockTransport.Response(status: 503) }
            let library = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "library_id" }?.value
            let later = laterFind.withLock { $0 }.map {
                #",{"id":"\#($0)","title":"Later","artist":"Aurora Field","album":"Lowlands","duration":200,"libraryId":2}"#
            } ?? ""
            let rows = library == "2"
                ? #"[{"id":"find-1","title":"Paper Planes","artist":"Aurora Field","album":"Lowlands","duration":200,"#
                    + #""libraryId":2,"createdAt":"2026-10-26T15:00:19.667867Z"}"# + later + "]"
                : "[]"
            let count = library == "2" ? (later.isEmpty ? "1" : "2") : "0"
            return MockTransport.Response(status: 200, body: Data(rows.utf8), headers: ["X-Total-Count": count])
        }
        t.stub(pathSuffix: "/api/v1/system/status", body: Data(#"{"version":"3.2.0","instanceName":"Lidarr","authentication":"forms"}"#.utf8))
        t.stub(pathSuffix: "/api/v1/rootfolder", body: Data(#"[{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"}]"#.utf8))
        t.stub(pathSuffix: "/api/library", body: Data(#"[{"id":1,"name":"Music","path":"/music/library"},{"id":2,"name":"Samples","path":"/music/samples"}]"#.utf8))
        t.stub(pathSuffix: "/api/v1/config/mediamanagement", body: Data(#"{"recycleBin":"/trash"}"#.utf8))
        t.stub(pathSuffix: "/api/v1/qualityprofile",
               body: Data(#"[{"id":4,"name":"Magpie Fast Start"},{"id":9,"name":"Magpie Lossless"}]"#.utf8))
    }

    func makeModel() -> AppModel {
        AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(), matchIndexDirectory: nil,
                 dataDirectory: nil, gateDefaultsSuite: gateSuite, transport: transport, probeTransport: transport,
                 engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false)
    }

    /// Signed in, Lidarr connected and provisioned (ids as `Provisioner` would store them), main root chosen.
    func connected() async throws -> AppModel {
        let model = makeModel()
        try await model.signIn(urls: [home], username: "admin", password: "pw")
        _ = try await model.connectLidarr(base: lidarrBase, apiKey: "key")
        model.chooseRoot("/music/library")
        model.lidarrSetup?.fastStartProfileId = 4
        model.lidarrSetup?.findsMetadataProfileId = 3
        model.lidarrSetup?.magpieTagId = 1
        model.lidarrSetup?.findTagId = 2
        return model
    }

    /// Finds folder confirmed, its library chosen, and "Use a Finds folder" on.
    func findsSetUp(_ model: AppModel, on: Bool = true) async throws {
        let libraries = try await model.navidromeLibraries()
        try model.confirmFindsRoot("/music/samples")
        try model.chooseFindsLibrary(libraries[1], among: libraries, mapping: nil)
        model.setUseFindsFolder(on)
    }

    func cleanUp(_ model: AppModel) {
        model.signOut()
        UserDefaults(suiteName: gateSuite)?.removePersistentDomain(forName: gateSuite)
    }

    static func song(_ id: String, created: Date?, libraryId: Int? = 2) -> Song {
        Song(id: id, title: "T\(id)", artist: "A", album: "B", duration: 200, libraryId: libraryId, createdAt: created)
    }

    // MARK: - The shelf

    /// Days left = 7 − whole days since the find arrived; never below 0, and nothing leaves by itself (D10).
    @Test func daysLeftCountsDownFromSeven() {
        #expect(FindsShelf.daysLeft(since: t0, now: t0) == 7)
        #expect(FindsShelf.daysLeft(since: t0, now: t0.addingTimeInterval(day - 1)) == 7)
        #expect(FindsShelf.daysLeft(since: t0, now: t0.addingTimeInterval(day)) == 6)
        #expect(FindsShelf.daysLeft(since: t0, now: t0.addingTimeInterval(6.5 * day)) == 1)
        #expect(FindsShelf.daysLeft(since: t0, now: t0.addingTimeInterval(7 * day)) == 0)
        #expect(FindsShelf.daysLeft(since: t0, now: t0.addingTimeInterval(30 * day)) == 0)
        #expect(FindsShelf.daysLeft(since: t0.addingTimeInterval(day), now: t0) == 7, "a clock behind the server")

        let old = FindsShelf(songs: [Self.song("old", created: t0)], requests: [], played: ["old"],
                             now: t0.addingTimeInterval(30 * day))
        #expect(old.finds.map(\.song.id) == ["old"], "no automatic expiry (D10)")
        #expect(old.finds.first?.state == .find(daysLeft: 0))
    }

    /// New finds = ready (in the Finds library) and not played yet. Played finds show their days left.
    @Test func newFindsAreReadyAndUnplayed() {
        let songs = [Self.song("a", created: t0), Self.song("b", created: t0.addingTimeInterval(day)),
                     Self.song("c", created: nil)]
        let shelf = FindsShelf(songs: songs, requests: [], played: ["a"], now: t0.addingTimeInterval(2 * day))
        #expect(shelf.newFinds.map(\.song.id) == ["b", "c"], "newest first; an unknown date last")
        #expect(shelf.newFinds.allSatisfy { $0.state == .newFind })
        #expect(shelf.finds.map(\.song.id) == ["a"])
        #expect(shelf.finds.first?.state == .find(daysLeft: 5))
        #expect(shelf.newFinds.first { $0.song.id == "c" }?.daysLeft == 7)
        #expect(!shelf.isEmpty)
        // Every find row is a record with a text status and a symbol (D3) and the Sample hallmark.
        for item in shelf.newFinds + shelf.finds {
            #expect(item.state.isRecord)
            #expect(!item.state.statusText.isEmpty && item.state.statusSymbol != nil)
            #expect(item.quality == .sample && Hallmark.text(for: item.quality) == "Sample")
        }
    }

    /// Finds on their way: active Finds-mode requests only. Library-bound requests aren't finds.
    @Test func onTheirWayAreActiveFindsRequests() {
        func request(_ mode: LedgerMode, _ state: RequestState) -> MagpieRequest {
            var r = MagpieRequest(recording: ExternalRecording(recordingMBID: nil, title: "S", artist: "A",
                                                               source: .listenBrainz),
                                  tier: .standard, createdAt: t0)
            r.state = state
            r.plan = Plan(recordingMBID: MBID("00000000-0000-0000-0000-000000000100")!,
                          releaseGroupMBID: MBID("00000000-0000-0000-0000-000000000010")!,
                          artistMBID: MBID("00000000-0000-0000-0000-000000000001")!, lidarrArtistId: nil, mode: mode)
            return r
        }
        let coming = request(.finds, .searching)
        let requests = [coming, request(.fallback, .searching), request(.finds, .ready), request(.finds, .cancelled)]
        let shelf = FindsShelf(songs: [], requests: requests, played: [], now: t0)
        #expect(shelf.onTheirWay.map(\.id) == [coming.id])
        #expect(FindsShelf(songs: [], requests: [], played: [], now: t0).isEmpty)
    }

    @Test func findStatusNeverPromisesAnExpiry() {
        // D10: nothing expires in v1, so the last day doesn't say it "leaves".
        #expect(RowState.find(daysLeft: 0).statusText == "Find · time to decide")
        #expect(RowState.find(daysLeft: 0).voiceOverValue == "Find, time to decide")
    }

    // MARK: - Finds-mode Try

    /// Finds mode only with "Use a Finds folder" on, the setup complete and the find tag known.
    @Test func runnerSetupUsesFindsOnlyWhenComplete() async throws {
        let model = try await connected()
        #expect(model.runnerSetup?.finds == nil)
        #expect(!model.triesGoIntoFinds)
        try await findsSetUp(model, on: false)
        #expect(model.runnerSetup?.finds == nil, "switched off: fallback")
        model.setUseFindsFolder(true)
        let setup = try #require(model.runnerSetup)
        #expect(setup.rootFolderPath == "/music/library" && setup.tagIds == [1])
        #expect(setup.finds == RequestRunner.Setup.Finds(rootFolderPath: "/music/samples", tagIds: [1, 2]))
        #expect(model.triesGoIntoFinds)
        model.lidarrSetup?.findTagId = nil   // set up before Task 6.2a: the find tag isn't known yet
        #expect(model.runnerSetup?.finds == nil)
        #expect(model.runnerSetup?.tagIds == [1], "fallback still works")
        cleanUp(model)
    }

    @Test func tryCopySaysWhereItGoes() async throws {
        let model = try await connected()
        #expect(model.tryNote == TryCopy.fallbackNote, "B8")
        try await findsSetUp(model)
        #expect(model.tryNote == TryCopy.findsNote)
        #expect(TryCopy.findsNote == "New artists go into your Finds first, so you can try them before they join your library. Songs by artists you have go straight into your library.")
        #expect(TryCopy.findsUnavailable.contains("straight into your library"))
        cleanUp(model)
    }

    @Test func findRequestCopyNamesFinds() {
        var r = MagpieRequest(recording: ExternalRecording(recordingMBID: nil, title: "S", artist: "A", source: .listenBrainz),
                              tier: .standard, createdAt: t0)
        r.state = .ready
        #expect(RequestCopy.status(r) == "Ready · in your library")
        r.plan = Plan(recordingMBID: MBID("00000000-0000-0000-0000-000000000100")!,
                      releaseGroupMBID: MBID("00000000-0000-0000-0000-000000000010")!,
                      artistMBID: MBID("00000000-0000-0000-0000-000000000001")!, lidarrArtistId: nil, mode: .finds)
        #expect(RequestCopy.status(r) == "Ready · in your Finds")
    }

    // MARK: - D29: finds are never scrobbled

    @Test func findsAreNeverScrobbled() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()
        #expect(model.findSongs.map(\.id) == ["find-1"])

        func scrobbles() -> [String] {
            transport.inner.requests.filter { $0.url?.path.hasSuffix("/rest/scrobble") == true }.compactMap {
                URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
            }
        }
        // By library id (native API songs), and by id for songs from album views (Subsonic has no library id).
        model.play([Self.song("other-find", created: nil, libraryId: 2)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        model.play([Self.song("find-1", created: nil, libraryId: nil)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbles().isEmpty)
        model.play([Self.song("kept", created: nil, libraryId: 1)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbles() == ["kept"])
        cleanUp(model)
    }

    func scrobbledIds() -> [String] {
        transport.inner.requests.filter { $0.url?.path.hasSuffix("/rest/scrobble") == true }.compactMap {
            URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
        }
    }

    /// Fix 6.2a-1: D29 fails closed. With a Finds library set but its songs never read (offline launch), a
    /// song without a library id (album, artist, search and playlist views) is treated as a find.
    @Test func unknownFindsFailClosed() async throws {
        let model = try await connected()
        songsFail.withLock { $0 = true }
        try await findsSetUp(model)
        await model.refreshFinds()
        model.play([Self.song("maybe-a-find", created: nil, libraryId: nil)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty, "no now-playing, no scrobble")
        model.play([Self.song("library", created: nil, libraryId: 1)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds() == ["library"], "a song known to be in another library still counts")
        cleanUp(model)
    }

    /// The Finds songs last read are kept per account and library, so a cold start knows them at once.
    @Test func savedFindIdsBlockAFindOnColdStart() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()   // reads and saves ["find-1"]
        songsFail.withLock { $0 = true }
        let restored = makeModel()
        restored.resumeSavedSession()
        await restored.refreshFinds()   // fails: the saved ids stand
        #expect(restored.findSongs.isEmpty)
        restored.play([Self.song("find-1", created: nil, libraryId: nil)], startAt: 0)
        await restored.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty)
        restored.play([Self.song("not-a-find", created: nil, libraryId: nil)], startAt: 0)
        await restored.player.waitForPendingScrobbles()
        #expect(scrobbledIds() == ["not-a-find"], "known ids: other songs scrobble as usual")
        cleanUp(restored)
        #expect(!defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix(AppModel.findSongIdsKeyPrefix) },
                "sign-out forgets them")
    }

    // MARK: - Security FM2: D29 fails closed

    /// A Finds-mode Try that turns ready while its wait screen shows plays at once (D6). Its song isn't in the last
    /// read of the Finds library yet (that refresh runs next to the landing), but it is never sent as now playing:
    /// a ready find's song counts as a find from the ready callback on, and from the request list.
    @Test func aFindThatJustLandedIsNeverNowPlaying() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()   // ["find-1"]: the new song isn't listed yet
        transport.inner.stub(pathSuffix: "/rest/getSong", body: Data(#"""
        {"subsonic-response":{"status":"ok","version":"1.16.1","song":{"id":"fresh-find","title":"New","artist":"A","album":"B","duration":200}}}
        """#.utf8))
        let request = Self.readyFindRequest(songId: "fresh-find")
        model.waitScreens[request.id] = 1   // the wait screen is showing: it plays at once
        model.requestBecameReady(request)
        for _ in 0..<200 where model.player.queue.current?.song.id != "fresh-find" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.player.queue.current?.song.id == "fresh-find", "it landed")
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty, "no now playing for a find")

        // From the request list alone (a relaunch: the runner publishes its ready finds).
        model.requests = [Self.readyFindRequest(songId: "listed-find")]
        model.play([Self.song("listed-find", created: nil, libraryId: nil)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty)
        model.play([Self.song("not-a-find", created: nil, libraryId: nil)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds() == ["not-a-find"])
        cleanUp(model)
    }

    /// Final fix 2 A-I1 (belt and braces): a request that isn't a Finds-mode one can still land in the Finds library
    /// (another song by a find artist, from before the runner knew). With a Finds library, the library is read again
    /// before it lands, so it never plays as now playing.
    @Test func aNonFindRequestLandingInTheFindsLibraryIsNeverNowPlaying() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()   // ["find-1"]
        laterFind.withLock { $0 = "second-find" }   // the library lists it now; the last read didn't
        transport.inner.stub(pathSuffix: "/rest/getSong", body: Data(#"""
        {"subsonic-response":{"status":"ok","version":"1.16.1","song":{"id":"second-find","title":"Later","artist":"A","album":"B","duration":200}}}
        """#.utf8))
        var request = Self.readyFindRequest(songId: "second-find")
        request.plan?.mode = .fallback
        model.waitScreens[request.id] = 1
        model.requestBecameReady(request)
        for _ in 0..<200 where model.player.queue.current?.song.id != "second-find" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.player.queue.current?.song.id == "second-find", "it landed")
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty, "no now playing for a song in the Finds library")
        cleanUp(model)
    }

    /// The Finds library is a Navidrome fact: its identity is kept per Navidrome account, so a Lidarr disconnect, a
    /// new API key or address (a new Lidarr scope) or a launch without Lidarr still knows what's a find.
    @Test func findsIdentitySurvivesLidarrDisconnect() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()
        model.disconnectLidarr()
        #expect(model.findsSetup == nil)
        for song in [Self.song("find-1", created: nil, libraryId: nil), Self.song("any", created: nil, libraryId: 2)] {
            model.play([song], startAt: 0)
            await model.player.waitForPendingScrobbles()
        }
        #expect(scrobbledIds().isEmpty, "still finds without Lidarr")

        // A cold start without Lidarr, then another Lidarr scope (a new key).
        let restored = makeModel()
        restored.resumeSavedSession()
        restored.play([Self.song("find-1", created: nil, libraryId: nil)], startAt: 0)
        await restored.player.waitForPendingScrobbles()
        _ = try await restored.connectLidarr(base: lidarrBase, apiKey: "rotated-key")
        #expect(restored.findsSetup?.library == nil, "the new Lidarr scope has no Finds setup")
        restored.play([Self.song("find-1", created: nil, libraryId: nil)], startAt: 0)
        await restored.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty)
        restored.play([Self.song("library", created: nil, libraryId: nil)], startAt: 0)
        await restored.player.waitForPendingScrobbles()
        #expect(scrobbledIds() == ["library"], "known ids: other songs scrobble")
        cleanUp(restored)
        #expect(!defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix(AppModel.findsLibraryKeyPrefix) },
                "sign-out forgets it")
    }

    /// A Finds library read that stopped at the page limit isn't a list of every find: unknown songs fail closed.
    @Test func aPartialFindsReadFailsClosed() {
        let songs = [Self.song("a", created: nil), Self.song("b", created: nil)]
        #expect(AppModel.findIds(NavidromeClient.LibrarySongs(songs: songs, complete: true)) == ["a", "b"])
        #expect(AppModel.findIds(NavidromeClient.LibrarySongs(songs: songs, complete: false)) == nil)
        let identity = FindsIdentity()
        identity.set(libraryId: 2, songIds: AppModel.findIds(NavidromeClient.LibrarySongs(songs: songs, complete: false)))
        #expect(identity.isFind(Self.song("past-the-limit", created: nil, libraryId: nil)))
    }

    /// The seed alone (written before any read this launch) blocks a find.
    @Test func seedAloneBlocksAFind() async throws {
        let model = try await connected()
        songsFail.withLock { $0 = true }
        let scope = try #require(model.navidromeScope)
        defaults.set(["seeded-find"], forKey: AppModel.findSongIdsKey(scope, libraryId: 2))
        try await findsSetUp(model)
        model.play([Self.song("seeded-find", created: nil, libraryId: nil)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty)
        model.play([Self.song("other", created: nil, libraryId: nil)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds() == ["other"])
        cleanUp(model)
    }

    // MARK: - Fix 6.2a-2: a Lidarr set up in M5 (no magpie-find id)

    /// The audit finds the tag by name (read-only) and saves its id.
    @Test func auditAdoptsFindTag() async throws {
        hasFindTag.withLock { $0 = true }
        let model = try await connected()
        model.lidarrSetup?.findTagId = nil
        _ = await model.lidarrAudit()
        #expect(model.lidarrSetup?.findTagId == 2)
        #expect(transport.inner.requests.filter { $0.url?.port == 8686 }.allSatisfy { ($0.httpMethod ?? "GET") == "GET" })
        try await findsSetUp(model)
        #expect(model.findsStatus == .on)
        #expect(model.triesGoIntoFinds)
        cleanUp(model)
    }

    /// No tag yet: Finds says it isn't finished and how to finish it; fallback Try keeps working.
    /// Final fix 2 A-M4: an audit of one Lidarr that answers after another Lidarr was connected adopts nothing
    /// into the new one's setup (its ids belong to the Lidarr it read).
    @Test func aLateAuditAdoptsNothingIntoAnotherLidarr() async throws {
        let model = try await connected()
        let (arrived, arrivedNow) = AsyncStream<Void>.makeStream()
        let (release, releaseNow) = AsyncStream<Void>.makeStream()
        transport.setHook { request in
            guard request.url?.path.hasSuffix("/api/v1/tag") == true else { return }
            arrivedNow.yield()
            for await _ in release { break }
        }
        let audit = Task { await model.lidarrAudit() }
        for await _ in arrived { break }   // the first Lidarr's audit is waiting on its tag read
        transport.setHook(nil)
        _ = try await model.connectLidarr(base: lidarrBase, apiKey: "another-key")   // no magpie-find there
        model.chooseRoot("/music/library")
        #expect(model.lidarrSetup?.findTagId == nil)
        hasFindTag.withLock { $0 = true }   // what the late audit reads
        releaseNow.yield()
        _ = await audit.value
        #expect(model.lidarrSetup?.findTagId == nil, "the first Lidarr's tag id never lands in the second's setup")
        cleanUp(model)
    }

    /// Final fix 2 B-M2: Home's "Finish setting up" card shows until Try works and Finds isn't half set up.
    @Test func finishSettingUpCardOnlyWhileSomethingIsLeft() async throws {
        let signedIn = makeModel()
        try await signedIn.signIn(urls: [home], username: "admin", password: "pw")
        #expect(signedIn.showsFinishSettingUp, "no Lidarr yet")
        cleanUp(signedIn)

        let model = try await connected()
        #expect(model.showsFinishSettingUp, "changes are off")
        await model.setChangesAllowed(true)
        #expect(!model.showsFinishSettingUp, "Try works; Finds off is a choice, not a step left")
        let libraries = try await model.navidromeLibraries()
        try model.confirmFindsRoot("/music/samples")
        model.setUseFindsFolder(true)
        #expect(model.findsStatus == .notFinished && model.showsFinishSettingUp)
        try model.chooseFindsLibrary(libraries[1], among: libraries, mapping: nil)
        #expect(model.findsStatus == .on && !model.showsFinishSettingUp)
        model.lidarrSetup?.findTagId = nil
        #expect(model.findsStatus == .needsSetUpAgain && model.showsFinishSettingUp)
        cleanUp(model)
    }

    @Test func missingFindTagSaysSetUpAgain() async throws {
        let model = try await connected()
        model.lidarrSetup?.findTagId = nil
        _ = await model.lidarrAudit()
        #expect(model.findsStatus == .off)
        try await findsSetUp(model)
        #expect(model.findsSetup?.isComplete == true)
        #expect(model.findsStatus == .needsSetUpAgain)
        #expect(model.findsStatus.summary == "Not finished")
        #expect(model.findsStatus.footer == FindsCopy.setUpAgain)
        // Round 34 L1 (D542): the line names both steps, and where (was "Tap 'Set up Magpie in Lidarr' again…").
        #expect(FindsCopy.setUpAgain == FindsCopy.setUpHere(changesAllowed: false))
        #expect(model.findsFooter == FindsCopy.setUpHere(changesAllowed: model.changesAllowed))
        #expect(model.lidarrSetup?.isProvisioned == true, "fallback Try isn't blocked")
        #expect(model.runnerSetup != nil && !model.triesGoIntoFinds)
        model.setUseFindsFolder(false)
        #expect(model.findsStatus == .off && model.findsStatus.summary == "Off")
        cleanUp(model)
    }

    /// Playing a find makes it no longer new; the played set survives a relaunch.
    @Test func playingAFindMarksItPlayed() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()
        #expect(model.findsShelf().newFinds.map(\.song.id) == ["find-1"])
        model.play(model.findSongs, startAt: 0)
        // The played set is written by an observation of the queue: wait for it (up to 2 s), not a fixed time.
        for _ in 0..<200 where !model.findsShelf().newFinds.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.findsShelf().newFinds.isEmpty)
        #expect(model.findsShelf().finds.map(\.song.id) == ["find-1"])
        let restored = makeModel()
        restored.resumeSavedSession()
        #expect(restored.playedFinds.contains("find-1"))
        cleanUp(model)
        #expect(!defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix(AppModel.playedFindsKeyPrefix) },
                "sign-out forgets which finds were played")
    }

    // MARK: - Keep (Task 6.2b)

    static func readyFindRequest(songId: String, artistId: Int? = 42) -> MagpieRequest {
        var r = MagpieRequest(recording: ExternalRecording(recordingMBID: MBID("00000000-0000-0000-0000-000000000100")!,
                                                           title: "S", artist: "A", source: .listenBrainz),
                              tier: .standard, createdAt: t0)
        r.state = .ready
        r.songId = songId
        r.lidarrArtistId = artistId
        r.plan = Plan(recordingMBID: MBID("00000000-0000-0000-0000-000000000100")!,
                      releaseGroupMBID: MBID("00000000-0000-0000-0000-000000000010")!,
                      artistMBID: MBID("00000000-0000-0000-0000-000000000001")!, lidarrArtistId: nil, mode: .finds)
        return r
    }

    /// Keep is offered (and named for VoiceOver) only on a find with a ready request and no Keep under way.
    @Test func keepIsOfferedOnlyWithAReadyRequest() {
        let ready = Self.readyFindRequest(songId: "a")
        var moving = Self.readyFindRequest(songId: "b")
        moving.keep = KeepProgress(phase: .moving, startedAt: t0, artistId: 42, fromPath: "/music/samples/A",
                                   findsRoot: "/music/samples", mainRoot: "/music/library", findTagId: 2,
                                   priorQualityProfileId: 4, commandBaseline: 0)
        let songs = [Self.song("a", created: t0), Self.song("b", created: t0), Self.song("c", created: t0)]
        let shelf = FindsShelf(songs: songs, requests: [ready, moving], played: [], now: t0)
        let byId = Dictionary(uniqueKeysWithValues: shelf.newFinds.map { ($0.song.id, $0.keepRequest) })
        #expect(byId["a"] == .some(ready.id))
        #expect(byId["b"] == .some(nil), "a Keep is under way")
        #expect(byId["c"] == .some(nil), "no request: nothing to keep through")
    }

    /// Keep needs the confirmed Finds root, the main root, "Magpie Lossless" and magpie-find; an older setup
    /// adopts the lossless profile from the audit (a read).
    @Test func keepSetupAndLosslessAdoption() async throws {
        let model = try await connected()
        try await findsSetUp(model, on: false)
        #expect(model.lidarrSetup?.losslessProfileId == 9, "adopted by name when Lidarr was connected")
        let setup = try #require(model.keepSetup, "finds already in the folder can be kept with Finds mode off")
        #expect(setup == RequestRunner.KeepSetup(findsRoot: "/music/samples", mainRoot: "/music/library",
                                                 losslessProfileId: 9, findTagId: 2))
        model.lidarrSetup?.losslessProfileId = nil
        #expect(model.keepSetup == nil)
        _ = await model.lidarrAudit()
        #expect(model.lidarrSetup?.losslessProfileId == 9)
        #expect(transport.inner.requests.filter { $0.url?.port == 8686 }.allSatisfy { ($0.httpMethod ?? "GET") == "GET" })
        cleanUp(model)
    }

    /// After Keep the queue holds the library song and the finds identity lets it scrobble, though Navidrome kept
    /// its id and the saved Finds ids still listed it.
    @Test func keptSongIsNoLongerAFind() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()   // find-1 is a known find
        model.play([Self.song("find-1", created: nil, libraryId: 2), Self.song("next", created: nil, libraryId: 1)],
                   startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds().isEmpty)

        var request = Self.readyFindRequest(songId: "find-1")
        request.state = .kept
        model.requests = [request]
        songsFail.withLock { $0 = true }   // the next Finds read fails: the release must not depend on it
        model.keptSongRelinked(request, before: "find-1",
                               song: Self.song("find-1", created: nil, libraryId: 1))
        #expect(model.player.queue.current?.song.libraryId == 1)
        #expect(model.findSongs.isEmpty)
        let scope = try #require(model.navidromeScope)
        #expect(defaults.stringArray(forKey: AppModel.findSongIdsKey(scope, libraryId: 2)) == [])
        // A Subsonic copy (no library id) from an album view scrobbles too.
        model.play([Self.song("find-1", created: nil, libraryId: nil)], startAt: 0)
        await model.player.waitForPendingScrobbles()
        #expect(scrobbledIds() == ["find-1"])
        cleanUp(model)
    }

    /// "Lossless soon" on a kept song until its file is lossless.
    @Test func keptSongsAreLosslessSoon() async throws {
        let model = try await connected()
        var request = Self.readyFindRequest(songId: "lib-1")
        request.state = .kept
        request.relinkPending = false
        request.songSuffix = "mp3"
        model.requests = [request]
        var song = Self.song("lib-1", created: nil, libraryId: 1)
        song.suffix = "mp3"
        #expect(model.quality(of: song) == .losslessSoon)
        #expect(RequestCopy.status(request) == "Kept · lossless soon")
        song.suffix = "flac"
        request.songSuffix = "flac"
        model.requests = [request]
        #expect(model.quality(of: song) == .lossless)
        #expect(RequestCopy.status(request) == "Kept · lossless")
        var other = Self.song("other", created: nil, libraryId: 1)
        other.suffix = "mp3"
        #expect(model.quality(of: other) == .standard)
        cleanUp(model)
    }

    @Test func keepCopy() {
        #expect(KeepCopy.keptInPlace == "Kept. It'll stay in your Finds folder for now.", "G4, verbatim")
        #expect(KeepCopy.message(.moved) == KeepCopy.moved)
        #expect(KeepCopy.message(for: RequestRunner.KeepError.moveFailed).contains("still in your Finds"))
        var request = Self.readyFindRequest(songId: "a")
        request.state = .kept
        request.keptInPlace = true
        #expect(RequestCopy.status(request) == "Kept · in your Finds folder for now")
        for text in [KeepCopy.moved, KeepCopy.keptInPlace, KeepCopy.stillMoving, KeepCopy.moveFailed,
                     KeepCopy.notAFind, KeepCopy.unavailable] {
            #expect(!text.contains("Lidarr") && !text.contains("Navidrome"), "§5: no service names outside Settings")
        }
    }

    /// A12: one quick scan of the Finds library and of the artist's new folder in the library it landed in.
    @Test func keepScanTargets() {
        let finds = NavidromeLibrary(id: 2, name: "Samples", path: "/music/samples")
        let main = NavidromeLibrary(id: 1, name: "Music", path: "/music/library")
        #expect(AppModel.keepScanTargets(to: "/music/library/Aurora Field", findsLibrary: finds, mapping: nil,
                                         libraries: [main, finds]) == ["2:", "1:Aurora Field"])
        let mapped = PathMapping(lidarrPrefix: "/data", navidromePrefix: "/music")
        #expect(AppModel.keepScanTargets(to: "/data/library/Aurora Field", findsLibrary: finds, mapping: mapped,
                                         libraries: [main, finds]) == ["2:", "1:Aurora Field"])
        #expect(AppModel.keepScanTargets(to: "/elsewhere/Aurora Field", findsLibrary: finds, mapping: nil,
                                         libraries: [main, finds]).isEmpty, "unknown: one plain scan")
        #expect(AppModel.keepScanTargets(to: "/data/library/Aurora Field", findsLibrary: finds, mapping: nil,
                                         libraries: [main, finds]).isEmpty, "paths differ, no mapping: plain scan")
    }

    /// Fix 6.2b-5: a Keep that needs attention says so, sits under Needs attention, and isn't offered again.
    @Test func keepNeedingAttention() {
        var r = Self.readyFindRequest(songId: "a")
        r.keepNeedsAttention = true
        r.keepFailed = true
        #expect(RequestCopy.status(r) == "Couldn't finish keeping it · needs a look")
        #expect(RequestCopy.group(r) == .attention)
        let shelf = FindsShelf(songs: [Self.song("a", created: t0)], requests: [r], played: [], now: t0)
        #expect(shelf.newFinds.first?.keepRequest == nil)
        #expect(KeepCopy.message(for: RequestRunner.KeepError.needsAttention) == KeepCopy.needsAttention)
        #expect(!KeepCopy.needsAttention.contains("Lidarr"))
    }

    /// Fix 6.2b-4: the kept song is looked up in the library and folder the artist moved to.
    @Test func keptLocation() {
        let finds = NavidromeLibrary(id: 2, name: "Samples", path: "/music/samples")
        let main = NavidromeLibrary(id: 1, name: "Music", path: "/music/library")
        let hit = AppModel.keptLocation("/data/library/Aurora Field", findsLibrary: finds,
                                        mapping: PathMapping(lidarrPrefix: "/data", navidromePrefix: "/music"),
                                        libraries: [main, finds])
        #expect(hit?.0 == main && hit?.1 == "Aurora Field")
        #expect(AppModel.keptLocation("/music/samples/Aurora Field", findsLibrary: finds, mapping: nil,
                                      libraries: [main, finds]) == nil, "never the Finds library")
    }

    // MARK: - Not for me (Task 6.2c)

    static func letGoRequest(songId: String) -> MagpieRequest {
        var r = readyFindRequest(songId: songId)
        r.albumId = 50
        return r
    }

    /// Not for me is offered only on a ready find (Finds mode: an artist Magpie added; G6: never a fallback request),
    /// with no Keep or Not for me under way or needing a look.
    @Test func notForMeIsOfferedOnlyOnAFindMagpieAdded() {
        let ready = Self.letGoRequest(songId: "a")
        var existing = Self.letGoRequest(songId: "b")
        existing.plan?.lidarrArtistId = 7
        var fallback = Self.letGoRequest(songId: "c")
        fallback.plan?.mode = .fallback
        var going = Self.letGoRequest(songId: "d")
        going.notForMe = NotForMeProgress(phase: .deleting, startedAt: t0, artistId: 42, albumId: 50,
                                          artistPath: "/music/samples/A", findsRoot: "/music/samples",
                                          mainRoot: "/music/library", findTagId: 2, permanentConfirmed: false,
                                          writeBudget: 5)
        var stuck = Self.letGoRequest(songId: "e")
        stuck.notForMeNeedsAttention = true
        var keeping = Self.letGoRequest(songId: "f")
        keeping.keepNeedsAttention = true
        let songs = ["a", "b", "c", "d", "e", "f"].map { Self.song($0, created: t0) }
        let shelf = FindsShelf(songs: songs, requests: [ready, existing, fallback, going, stuck, keeping], played: [],
                               now: t0)
        let offered = Dictionary(uniqueKeysWithValues: shelf.newFinds.map { ($0.song.id, $0.notForMeRequest) })
        #expect(offered["a"] == .some(ready.id))
        // Round 18: a find whose plan named the artist (a second song of a find artist, round 17's next release) too.
        #expect(offered["b"] == .some(existing.id))
        for id in ["c", "d", "e", "f"] { #expect(offered[id] == .some(nil), "\(id)") }
        let keep = Dictionary(uniqueKeysWithValues: shelf.newFinds.map { ($0.song.id, $0.keepRequest) })
        #expect(keep["d"] == .some(nil) && keep["e"] == .some(nil), "no Keep while letting go, or after it stuck")
    }

    // MARK: - Round 18: every downloaded find can be let go; finds as they were asked for

    static func albumSong(_ id: String, album: String, track: Int, created: Date = t0) -> Song {
        Song(id: id, title: "T\(id)", artist: "A", album: "Album \(album)", albumId: album, track: track, duration: 200,
             libraryId: 2, createdAt: created)
    }

    /// The release's other songs (a whole album that came for one song before round 18) go through the song's request:
    /// Not for me lets the whole release go.
    @Test func otherSongsOfTheReleaseGoThroughItsRequest() {
        let r = Self.letGoRequest(songId: "a1")
        let songs = [Self.albumSong("a1", album: "x", track: 1), Self.albumSong("a2", album: "x", track: 2),
                     Self.albumSong("b1", album: "y", track: 1)]
        let shelf = FindsShelf(songs: songs, requests: [r], played: [], now: t0)
        let offered = Dictionary(uniqueKeysWithValues: shelf.newFinds.map { ($0.song.id, $0.notForMeRequest) })
        #expect(offered["a1"] == .some(r.id) && offered["a2"] == .some(r.id))
        #expect(offered["b1"] == .some(nil), "another album: not this request")
        let recover = Dictionary(uniqueKeysWithValues: shelf.newFinds.map { ($0.song.id, $0.needsRecovery) })
        #expect(recover == ["a1": false, "a2": false, "b1": true], "no request on b1's album: put back first")
        #expect(FindsShelf.notForMeRequest(for: songs[1], in: [r]) == nil, "without the library's songs, no sibling")
    }

    /// Something under way on the album (a Keep, a Not for me, a request on its way): no recovery offered.
    @Test func noRecoveryWhileSomethingIsUnderWay() {
        let song = Self.albumSong("a1", album: "x", track: 1)
        var keeping = Self.letGoRequest(songId: "a1")
        keeping.keepNeedsAttention = true
        var arriving = Self.letGoRequest(songId: "a1")
        arriving.state = .importing
        for r in [keeping, arriving] {
            #expect(!FindsShelf.needsRecovery(song, in: [r], songs: [song]))
        }
        var failed = Self.letGoRequest(songId: "a1")
        failed.state = .failed(reason: .unknown)
        #expect(FindsShelf.needsRecovery(song, in: [failed], songs: [song]), "a finished request is no way to let it go")
    }

    /// The request page: a ready find offers Not for me even when its plan named the artist, and never Remove (removing
    /// it from the list left its songs with no way to let them go).
    @Test func requestPageOffersNotForMeNeverRemove() {
        for named in [nil, 42] {
            var r = Self.letGoRequest(songId: "a")
            r.plan?.lidarrArtistId = named
            let actions = RequestPageAction.actions(for: r)
            #expect(actions.contains(.notForMe) && !actions.contains(.remove) && !r.canBeRemoved, "\(String(describing: named))")
        }
    }

    /// Round 19 (D158): a request that failed "Not in this artist's catalogue" offers Include singles; no other does.
    @Test func notInCatalogueOffersIncludeSingles() {
        var r = Self.letGoRequest(songId: "a")
        r.state = .failed(reason: .notInCatalogue)
        #expect(RequestPageAction.actions(for: r).contains(.includeSingles))
        for other in [RequestState.failed(reason: .noRelease), .failed(reason: .notFoundYet), .ready, .searching] {
            r.state = other
            #expect(!RequestPageAction.actions(for: r).contains(.includeSingles), "\(other)")
        }
    }

    /// Round 20: while searching, the request says which release it is looking for, and when it has moved on.
    @Test func searchingSaysWhatItIsLookingFor() {
        var r = Self.letGoRequest(songId: "a")
        r.state = .searching
        r.albumTitle = "Harbour Lights"
        #expect(RequestCopy.status(r) == "Looking for \u{201C}Harbour Lights\u{201D}")
        r.releasesTried = [MBID("00000000-0000-0000-0000-000000000010")!]
        #expect(RequestCopy.status(r) == "Trying \u{201C}Harbour Lights\u{201D} instead")
        r.anyFormat = true
        #expect(RequestCopy.status(r) == "Looking for any copy of \u{201C}Harbour Lights\u{201D}")
        r.albumTitle = nil
        #expect(RequestCopy.status(r) == "Looking for the best copy", "no release name: the plain line")
    }

    /// Owner (round 18): finds show as they were asked for: a song's Try in Songs, Try this album as one album row
    /// (its songs inside, in track order). Every song is still on the shelf for the car and the badge.
    @Test func findsShowAsSongsAndAlbums() {
        let one = Self.letGoRequest(songId: "s1")
        var album = Self.letGoRequest(songId: "a2")
        album.albumTarget = MBID("00000000-0000-0000-0000-000000000010")!
        let songs = [Self.albumSong("s1", album: "single", track: 1),
                     Self.albumSong("a2", album: "x", track: 2, created: t0.addingTimeInterval(60)),
                     Self.albumSong("a1", album: "x", track: 1, created: t0.addingTimeInterval(60))]
        let shelf = FindsShelf(songs: songs, requests: [one, album], played: ["a1"], now: t0)
        #expect(shelf.newSongs.map(\.song.id) == ["s1"] && shelf.songs.isEmpty)
        #expect(shelf.albums.count == 1)
        let group = try? #require(shelf.albums.first)
        #expect(group?.id == "x" && group?.title == "Album x" && group?.items.map(\.song.id) == ["a1", "a2"])
        #expect(group?.notForMeRequest == album.id && group?.isNew == true)
        #expect(Set((shelf.newFinds + shelf.finds).map(\.song.id)) == ["s1", "a1", "a2"], "every song still on the shelf")
        #expect(FindsAlbumCopy.status(group!) == "2 songs · New")
        // Once Not for me let the album go (or before a request has its song), its songs are songs again.
        var gone = album
        gone.state = .dismissed
        #expect(FindsShelf(songs: songs, requests: [one, gone], played: [], now: t0).albums.isEmpty)
    }

    /// G3 / G9: the confirm sheet says "This deletes the files permanently." exactly when the recycle bin is
    /// unset. No service names on the Finds screen (§5).
    @Test func notForMeCopy() {
        let permanent = NotForMeCopy.confirmMessage(album: "Lowlands", permanent: true)
        #expect(permanent.hasSuffix("This deletes the files permanently."))
        #expect(permanent.contains("Lowlands"))
        let recycled = NotForMeCopy.confirmMessage(album: nil, permanent: false)
        #expect(!recycled.contains("permanently"))
        #expect(NotForMeCopy.message(.removed) == NotForMeCopy.removed)
        #expect(NotForMeCopy.message(for: RequestRunner.NotForMeError.confirmAgain) == NotForMeCopy.confirmAgain)
        #expect(NotForMeCopy.message(for: RequestRunner.NotForMeError.needsAttention) == NotForMeCopy.needsAttention)
        for text in [permanent, recycled, NotForMeCopy.removed, NotForMeCopy.stillGoing, NotForMeCopy.failed,
                     NotForMeCopy.notAFind, NotForMeCopy.unavailable, NotForMeCopy.confirmAgain,
                     NotForMeCopy.needsAttention, NotForMeCopy.confirmTitle] {
            #expect(!text.contains("Lidarr") && !text.contains("Navidrome"), "§5: \(text)")
        }
        var r = Self.letGoRequest(songId: "a")
        r.notForMeNeedsAttention = true
        #expect(RequestCopy.status(r) == "Couldn't finish letting it go · needs a look")
        #expect(RequestCopy.group(r) == .attention)
        r.notForMeNeedsAttention = false
        r.notForMe = NotForMeProgress(phase: .unmonitoring, startedAt: t0, artistId: 42, albumId: 50,
                                      artistPath: "/music/samples/A", findsRoot: "/music/samples",
                                      mainRoot: "/music/library", findTagId: 2, permanentConfirmed: true,
                                      writeBudget: 5)
        #expect(RequestCopy.status(r) == "Letting it go")
    }

    /// Ruling 8: a find let go leaves the queue (the one playing gives way) and the Finds shelf, with the other
    /// songs of its release; it stays a find for scrobbling (D29).
    @Test func letGoLeavesTheQueueAndTheShelf() async throws {
        let model = try await connected()
        try await findsSetUp(model)
        await model.refreshFinds()   // find-1 is a known find
        var find = Self.song("find-1", created: t0, libraryId: 2)
        var sibling = Self.song("find-2", created: t0, libraryId: 2)
        var other = Self.song("find-3", created: t0, libraryId: 2)
        (find.albumId, sibling.albumId, other.albumId) = ("al-1", "al-1", "al-2")
        model.findSongs = [find, sibling, other]
        model.play([find, Self.song("lib", created: nil, libraryId: 1), sibling], startAt: 0)

        let request = Self.letGoRequest(songId: "find-1")
        model.findLetGo(model.letGoSongIds(request))

        #expect(model.player.queue.current?.song.id == "lib")
        #expect(model.player.queue.upcoming.isEmpty, "the sibling on the same release left too")
        #expect(model.findSongs.map(\.id) == ["find-3"])
        #expect(model.isFind(find), "still a find: never scrobbled")
        cleanUp(model)
    }
}
