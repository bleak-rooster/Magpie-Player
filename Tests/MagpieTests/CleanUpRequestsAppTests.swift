import AurralKit
import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import Requests
import Search
import Testing
@testable import Magpie

/// The runner's world for the clean-up's sequence (its steps), so the order, the fresh reads, the permanent rule and what
/// is left listed can be checked without a Lidarr. What each step writes is the per-row path's own (the package's
/// `CleanUpSequenceTests` run those paths against `FakeLidarr`).
@MainActor final class CleanUpWorld {
    var list: [MagpieRequest]
    /// Each call, in order: "stop <title>", "ask <title>", "letGo <title>", "forget <title>".
    var calls: [String] = []
    /// Finds whose ask says they can't be let go right now; stops that don't take.
    var askFails: Set<String> = []
    var stopFails: Set<String> = []
    /// The recycle bin is unset: each ask says the files go for good.
    var permanent = false
    /// A stop whose clean-up hasn't finished (stays `cleanupPending`).
    var stopLeavesCleanup: Set<String> = []
    private(set) var followed: Set<RequestID>?

    init(_ list: [MagpieRequest]) { self.list = list }

    func title(_ id: RequestID) -> String { list.first { $0.id == id }?.recording.title ?? "?" }

    var steps: CleanUpSteps {
        CleanUpSteps(
            requests: { self.list },
            stop: { id in
                let t = self.title(id)
                self.calls.append("stop \(t)")
                guard !self.stopFails.contains(t), let i = self.list.firstIndex(where: { $0.id == id }) else { return }
                self.list[i].state = .cancelled
                self.list[i].cleanupPending = self.stopLeavesCleanup.contains(t)
            },
            ask: { find in
                guard case .request(let id) = find else { return .message("not here") }
                let t = self.title(id)
                self.calls.append("ask \(t)")
                if self.askFails.contains(t) { return .message(NotForMeCopy.unavailable) }
                return .confirm(NotForMeConfirm(request: id, message: "", permanent: self.permanent))
            },
            letGo: { confirm in
                self.calls.append("letGo \(self.title(confirm.request))")
                guard let r = self.list.first(where: { $0.id == confirm.request }) else { return }
                for i in self.list.indices where self.list[i].albumId == r.albumId && self.list[i].state == .ready {
                    self.list[i].state = .dismissed   // the whole release goes (`finishNotForMe`)
                }
            },
            forget: { id in
                self.calls.append("forget \(self.title(id))")
                self.list.removeAll { $0.id == id && $0.canBeRemoved }
            },
            follow: { self.followed = $0 })
    }
}

/// Round 30 E (owner, 2026-11-30, item 9; D420, D421): Clean up Requests and Finds, in the app.
@MainActor @Suite(.serialized) final class CleanUpRequestsAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    static let lidarr = LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")
    static let rg = MBID("1dc4c347-a1db-32aa-b14f-bc9cc507b843")!
    static let artist = MBID("a74b1b7f-71a5-4011-9441-d0b5e4122711")!
    static let track = MBID("0383dadf-2a4e-4d10-a46a-e9e041da8eb3")!

    var scope: String { LidarrClient(base: Self.lidarr.base, apiKey: Self.lidarr.apiKey, transport: f.transport).instanceScope }
    /// Requests to Lidarr's address that aren't reads.
    var lidarrWrites: [URLRequest] {
        f.transport.navidrome.requests.filter { $0.url?.port == 8686 && ($0.httpMethod ?? "GET") != "GET" }
    }

    static func request(_ title: String, _ state: RequestState, find: Bool = false, artist: Int? = nil, album: Int? = nil,
                        song: String? = nil) -> MagpieRequest {
        var r = MagpieRequest(recording: ExternalRecording(title: title, artist: "Jordan & the Hum", duration: 200, source: .lidarr),
                              tier: .standard, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        r.state = state
        if find || artist != nil {
            r.plan = Plan(recordingMBID: track, releaseGroupMBID: rg, artistMBID: Self.artist, lidarrArtistId: nil,
                          mode: find ? .finds : .fallback)
        }
        r.lidarrArtistId = artist
        r.albumId = album
        r.songId = song
        return r
    }

    /// A request on its way that the runner's poll leaves alone (it retries next year).
    static func waiting(_ title: String) -> MagpieRequest {
        request(title, .waiting(reason: WaitReason(.serviceUnavailable, since: Date()), retryAt: Date().addingTimeInterval(365 * 86_400)))
    }

    /// Navidrome with Lidarr (and Aurral unless `aurral` is false), the runner loaded with `requests`.
    func lidarrModel(_ requests: [MagpieRequest], aurral: Bool = true) async throws -> AppModel {
        try f.lidarrStore.save(Self.lidarr)
        try await RequestStore(fileURL: RequestStore.defaultURL(in: f.tmp, instance: scope)).save(requests)
        let model: AppModel
        if aurral {
            model = try await f.navidromeWithAurral()
        } else {
            model = f.makeModel()
            try await model.signIn(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        }
        #expect(await eventually { model.requests.count == requests.count }, "the runner loaded the saved requests")
        return model
    }

    // MARK: - The whole thing (D420)

    @Test func stopsLetsGoAndClears() async throws {
        let model = try await lidarrModel([])
        defer { model.signOut() }
        let a = Self.waiting("On Its Way"), b = Self.request("Downloading", .downloading(progress: 0.4))
        let f1 = Self.request("Harbour Lights", .ready, find: true, artist: 42, album: 50, song: "f1")
        let f1b = Self.request("Harbour Lights II", .ready, find: true, artist: 42, album: 50, song: "f2")
        let f3 = Self.request("Low Tide", .ready, find: true, artist: 43, album: 60, song: "f3")
        let done = Self.request("Stopped Before", .cancelled)
        let world = CleanUpWorld([a, b, f1, f1b, f3, done])
        let plan = CleanUpPlan(kind: .lidarr(changesAllowed: true), stopping: [a.id, b.id],
                               lettingGo: [.request(f1.id), .request(f1b.id), .request(f3.id)], permanent: false)
        let summary = await model.runCleanUp(plan, steps: world.steps)
        #expect(world.calls.prefix(7) == ["stop On Its Way", "stop Downloading", "ask Harbour Lights", "letGo Harbour Lights",
                                          "ask Low Tide", "letGo Low Tide", "forget On Its Way"],
                "one at a time; the second song of a release let go with it isn't asked again: \(world.calls)")
        #expect(world.list.isEmpty, "everything finished leaves the list: \(world.list.map(\.recording.title))")
        #expect(world.followed == nil, "nothing left to follow")
        #expect(summary == "All cleaned up.")
    }

    /// The let-go history and the played marks of finds that are gone are forgotten, and ledgers with nothing open; the
    /// change log stays (D420).
    @Test func clearsHistoryMarksAndClosedLedgers() async throws {
        let model = try await lidarrModel([])
        defer { model.signOut() }
        let open = LedgerEntry(lidarrArtistId: 7, albumId: 70, rgMbid: Self.rg, createdArtist: true, wasMonitoredBefore: false,
                               root: "/music/finds", mode: .finds, instance: "other-open")
        let closed = LedgerEntry(lidarrArtistId: 8, albumId: 80, rgMbid: Self.rg, createdArtist: true, wasMonitoredBefore: false,
                                 root: "/music/finds", mode: .finds, instance: "other-closed", closedAt: Date())
        try await Ledger(fileURL: Ledger.defaultURL(in: f.tmp), instance: "other-open").record(open)
        try await Ledger(fileURL: Ledger.defaultURL(in: f.tmp), instance: "other-closed").record(closed)
        var finished = FindCleanup(requestId: RequestID(), title: "Gone Song", songIds: ["g1"], createdAt: Date())
        finished.finishedAt = Date()
        let unfinished = FindCleanup(requestId: RequestID(), title: "Still Going", songIds: ["g2"], createdAt: Date())
        model.letGo.jobs = [finished, unfinished]
        model.playedFinds = ["g1", "f-stays"]
        model.findSongs = [Song(id: "f-stays", title: "Stays", artist: "Jordan & the Hum", album: "B", duration: 100)]
        let log = LidarrWriteGate.defaultLogURL(in: f.tmp)
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: log)
        _ = await model.runCleanUp(CleanUpPlan(kind: .lidarr(changesAllowed: true)), steps: CleanUpWorld([]).steps)
        #expect(model.letGo.history.isEmpty && model.letGo.jobs.map(\.title) == ["Still Going"], "an unfinished clean-up finishes later")
        #expect(model.playedFinds == ["f-stays"], "a find that stays isn't new again")
        let left = try await Ledger(fileURL: Ledger.defaultURL(in: f.tmp), instance: "other-open").entries
        #expect(left.map(\.albumId) == [70], "a Lidarr with something open keeps its ledger")
        #expect(try await Ledger(fileURL: Ledger.defaultURL(in: f.tmp), instance: "other-closed").entries.isEmpty)
        #expect(try Data(contentsOf: log) == Data("[]".utf8), "the change log is kept")
    }

    @Test func changeLogKept() async throws {
        let model = try await lidarrModel([Self.request("Stopped Before", .cancelled)])
        defer { model.signOut() }
        let log = LidarrWriteGate.defaultLogURL(in: f.tmp)
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        let before = Data(#"[{"note":"kept"}]"#.utf8)
        try before.write(to: log)
        let plan = try #require(await model.cleanUpPlan())
        _ = await model.runCleanUp(plan)
        #expect(try Data(contentsOf: log) == before)
    }

    // MARK: - Changes not allowed (D420)

    @Test func gateOffClearsOnlyFinished() async throws {
        let waiting = Self.waiting("On Its Way")
        let find = Self.request("Harbour Lights", .ready, find: true, artist: 42, album: 50, song: "f1")
        let done = Self.request("Stopped Before", .cancelled)
        let model = try await lidarrModel([waiting, find, done])
        defer { model.signOut() }
        #expect(model.cleanUpOffered == .requestsAndFinds)
        let plan = try #require(await model.cleanUpPlan())
        #expect(plan.kind == .lidarr(changesAllowed: false) && plan.stopping.isEmpty && plan.lettingGo.isEmpty)
        #expect(CleanUpCopy.message(plan)
                == "Your finds stay until changes are allowed in Settings. This clears the requests that are finished.")
        var history = FindCleanup(requestId: RequestID(), title: "Gone Song", songIds: ["g1"], createdAt: Date())
        history.finishedAt = Date()
        model.letGo.jobs = [history]
        model.playedFinds = ["f1"]
        let before = lidarrWrites.count
        #expect(await model.runCleanUp(plan) == "All cleaned up.")
        #expect(model.letGo.history.map(\.title) == ["Gone Song"] && model.playedFinds == ["f1"],
                "the finds stay, with their history and marks: only the finished requests are cleared")
        #expect(await eventually { !model.requests.contains { $0.id == done.id } }, "the finished one goes")
        let left = await model.runner?.requests ?? []
        #expect(Set(left.map(\.id)) == [waiting.id, find.id], "the one on its way and the find stay")
        #expect(left.first { $0.id == waiting.id }.map { RequestCopy.canCancel($0.state) } == true, "not stopped")
        #expect(lidarrWrites.count == before, "nothing is written")
    }

    // MARK: - Kept music, partial failure (D420)

    @Test func keptFindsUntouched() async throws {
        let model = try await lidarrModel([])
        defer { model.signOut() }
        let kept = Self.request("Kept Song", .kept, find: true, artist: 42, album: 50, song: "k1")
        var watching = Self.request("Kept Lossless", .kept, find: true, artist: 44, album: 51, song: "k2")
        watching.lossless = LosslessWatch(albumIds: [51], startedAt: Date(), autoDelete: false, deadline: nil)
        let find = Self.request("Low Tide", .ready, find: true, artist: 43, album: 60, song: "f3")
        let world = CleanUpWorld([kept, watching, find])
        let plan = CleanUpPlan(kind: .lidarr(changesAllowed: true), lettingGo: [.request(find.id)])
        #expect(await model.runCleanUp(plan, steps: world.steps) == "All cleaned up.")
        #expect(!world.calls.contains { $0.hasSuffix("Kept Song") && !$0.hasPrefix("forget") }, "\(world.calls)")
        #expect(!world.calls.contains { $0.hasSuffix("Kept Lossless") }, "a kept find still being followed isn't touched")
        #expect(world.list.map(\.recording.title) == ["Kept Lossless"], "it stays listed until its follow-up ends")
        // The plan itself never offers a kept find.
        let shelf = FindsShelf(songs: [Song(id: "k1", title: "Kept Song", artist: "J", album: "B", albumId: "al-k", duration: 1)],
                               requests: [kept], played: [], now: Date())
        #expect(AppModel.findsToLetGo(shelf: shelf, requests: [kept]).isEmpty)
    }

    @Test func partialFailureStaysListed() async throws {
        let model = try await lidarrModel([])
        defer { model.signOut() }
        let a = Self.waiting("On Its Way"), b = Self.waiting("Won’t Stop")
        let f1 = Self.request("Harbour Lights", .ready, find: true, artist: 42, album: 50, song: "f1")
        let f2 = Self.request("Low Tide", .ready, find: true, artist: 43, album: 60, song: "f3")
        let world = CleanUpWorld([a, b, f1, f2])
        world.stopFails = ["Won’t Stop"]
        world.askFails = ["Low Tide"]
        let plan = CleanUpPlan(kind: .lidarr(changesAllowed: true), stopping: [a.id, b.id],
                               lettingGo: [.request(f1.id), .request(f2.id)])
        let summary = await model.runCleanUp(plan, steps: world.steps)
        #expect(summary == "Cleaned up. 2 couldn\u{2019}t be done right now; they\u{2019}re still listed.")
        #expect(Set(world.list.map(\.recording.title)) == ["Won’t Stop", "Low Tide"])
        #expect(!world.calls.contains("letGo Low Tide"), "nothing is let go that couldn't be checked")
    }

    /// A permanent delete the dialog didn't announce is never done (Not for me's own confirmation, folded in).
    @Test func permanentDeleteNeedsTheDialogsWords() async throws {
        let model = try await lidarrModel([])
        defer { model.signOut() }
        let f1 = Self.request("Harbour Lights", .ready, find: true, artist: 42, album: 50, song: "f1")
        let world = CleanUpWorld([f1])
        world.permanent = true
        let quiet = CleanUpPlan(kind: .lidarr(changesAllowed: true), lettingGo: [.request(f1.id)], permanent: false)
        #expect(await model.runCleanUp(quiet, steps: world.steps)
                == "Cleaned up. 1 couldn\u{2019}t be done right now; they\u{2019}re still listed.")
        #expect(!world.calls.contains("letGo Harbour Lights"))
        let said = CleanUpPlan(kind: .lidarr(changesAllowed: true), lettingGo: [.request(f1.id)], permanent: true)
        #expect(await model.runCleanUp(said, steps: world.steps) == "All cleaned up.")
        #expect(world.calls.contains("letGo Harbour Lights"))
    }

    /// A stopped request whose own clean-up hasn't finished is followed and leaves the list once it has; it isn't counted
    /// as something that couldn't be done.
    @Test func aStopStillFinishingIsFollowed() async throws {
        let model = try await lidarrModel([])
        defer { model.signOut() }
        let a = Self.waiting("On Its Way")
        let world = CleanUpWorld([a])
        world.stopLeavesCleanup = ["On Its Way"]
        let plan = CleanUpPlan(kind: .lidarr(changesAllowed: true), stopping: [a.id])
        #expect(await model.runCleanUp(plan, steps: world.steps) == "All cleaned up.")
        #expect(world.list.map(\.state) == [.cancelled], "listed until its clean-up finishes")
        #expect(world.followed == [a.id])
    }

    /// Once per release, finds on the shelf and ready finds it hasn't listed yet; songs no request is on are put back
    /// first (round 18).
    @Test func findsToLetGoOncePerRelease() {
        let f1 = Self.request("A", .ready, find: true, artist: 42, album: 50, song: "s1")
        let f2 = Self.request("B", .ready, find: true, artist: 42, album: 50, song: "s2")
        let notListed = Self.request("C", .ready, find: true, artist: 45, album: 70, song: "s9")
        let busy = { var r = Self.request("D", .ready, find: true, artist: 46, album: 80, song: "s4"); r.keep = nil
                     r.notForMeNeedsAttention = true; return r }()
        let songs = [Song(id: "s1", title: "A", artist: "J", album: "X", albumId: "al-x", duration: 1),
                     Song(id: "s2", title: "B", artist: "J", album: "X", albumId: "al-x", duration: 1),
                     Song(id: "s3", title: "Orphan", artist: "K", album: "Y", albumId: "al-y", duration: 1),
                     Song(id: "s4", title: "D", artist: "L", album: "Z", albumId: "al-z", duration: 1)]
        let shelf = FindsShelf(songs: songs, requests: [f1, f2, notListed, busy], played: [], now: Date())
        let finds = AppModel.findsToLetGo(shelf: shelf, requests: [f1, f2, notListed, busy])
        #expect(finds.count == 3, "\(finds)")
        #expect(finds.contains(.recovering(songs[2])))
        #expect(finds.contains(.request(notListed.id)))
        #expect(finds.filter { if case .request(let id) = $0 { [f1.id, f2.id].contains(id) } else { false } }.count == 1)
    }

    // MARK: - Aurral only (D420)

    @Test func aurralOnlyStopsOwnAndForgets() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.getAurralSong(OutsideSong(title: "Low Tide", artist: "Jordan & the Hum", album: "Blue Hour", duration: 201))
        _ = await model.getAurralAlbum(NotYetAlbum(title: "Blue Hour", artist: "Jordan & the Hum", mbid: Self.rg,
                                                   artistMBID: Self.artist))
        f.aurral.setActivity([
            StubAurral.activity(id: "mine-song", kind: "track_download", status: "processing", track: "Low Tide", jobId: "job-s1"),
            StubAurral.activity(id: "sams", kind: "track_download", status: "processing", track: "Gym", jobId: "job-sam",
                                requestedBy: 2),
            StubAurral.activity(id: "mine-album", kind: "album_requested", status: "requested", track: nil, albumId: "7"),
        ])
        await model.loadAurralActivity()
        #expect(model.cleanUpOffered == .aurralRequests)
        #expect(CleanUpCopy.menuItem(.aurralRequests) == "Clean up Requests\u{2026}")
        let plan = try #require(await model.cleanUpPlan())
        #expect(CleanUpCopy.title(plan) == "Clean up Requests?")
        #expect(CleanUpCopy.message(plan) == "This stops the 2 requests still going and clears the list on this iPhone.")
        let before = f.aurral.asked.filter { !$0.hasPrefix("GET ") }.count
        #expect(await model.runCleanUp(plan) == "All cleaned up.")
        let sent = Array(f.aurral.asked.filter { !$0.hasPrefix("GET ") }.dropFirst(before))
        #expect(sent == ["POST /api/playlists/jobs/job-s1/cancel", "POST /api/library/albums/7/cancel"],
                "only the user's own, one at a time: \(sent)")
        let connection = try #require(model.discover.connection)
        let saved = f.defaults.data(forKey: AppModel.aurralOwnRequestsKeyPrefix + AppModel.aurralAccountKey(connection))
        #expect(saved.flatMap { try? JSONDecoder().decode(AurralOwnRequests.self, from: $0) }.map { $0.jobIds.isEmpty && $0.albumIds.isEmpty } ?? true,
                "this phone's list is forgotten")
        #expect(model.aurralRequestRows.isEmpty, "the list is clear")
        #expect(model.runner == nil && model.lidarrClient == nil, "nothing of Lidarr in Aurral only")
    }

    // MARK: - Hidden (D420, plan §5.6)

    @Test func hiddenInNavidromeAlone() async throws {
        let model = f.makeModel()
        try await model.signIn(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        model.findSongs = [Song(id: "x", title: "X", artist: "J", album: "B", duration: 1)]
        #expect(model.cleanUpOffered == nil)
        model.signOut()
        let withAurral = try await f.navidromeWithAurral()
        defer { withAurral.signOut() }
        #expect(withAurral.cleanUpOffered == nil, "Navidrome + Aurral: no requests or finds of its own")
        #expect(await withAurral.cleanUpPlan() == nil)
    }

    @Test func hiddenOffline() async throws {
        let model = try await lidarrModel([Self.request("Stopped Before", .cancelled)], aurral: false)
        defer { model.signOut() }
        #expect(model.cleanUpOffered == .requestsAndFinds)
        model.setOfflineMode(on: true)
        #expect(model.isOffline)
        #expect(model.cleanUpOffered == nil)
        model.setOfflineMode(on: false)
    }

    @Test func hiddenWithNothingToCleanUp() async throws {
        let model = try await lidarrModel([], aurral: false)
        defer { model.signOut() }
        #expect(model.cleanUpOffered == nil, "no dead button")
    }

    // MARK: - Words (plan §5.5)

    @Test func copyIsVerbatim() {
        #expect(CleanUpCopy.menuItem(.requestsAndFinds) == "Clean up Requests and Finds\u{2026}" && CleanUpCopy.symbol == "sparkles")
        var plan = CleanUpPlan(kind: .lidarr(changesAllowed: true), stopping: [RequestID(), RequestID()],
                               lettingGo: [.request(RequestID())])
        #expect(CleanUpCopy.title(plan) == "Clean up Requests and Finds?")
        #expect(CleanUpCopy.message(plan) == "This stops the 2 songs still on their way, lets go of the 1 find you haven\u{2019}t kept, "
                + "and clears the list. Music you\u{2019}ve kept stays in your library.")
        plan.permanent = true
        plan.stopping = [RequestID()]
        plan.lettingGo = [.request(RequestID()), .request(RequestID())]
        #expect(CleanUpCopy.message(plan) == "This stops the 1 song still on their way, lets go of the 2 finds you haven\u{2019}t kept, "
                + "and clears the list. Music you\u{2019}ve kept stays in your library. Finds you let go can\u{2019}t be brought back.")
        #expect(CleanUpCopy.confirm == "Clean up" && CleanUpCopy.cancel == "Cancel")
        #expect(CleanUpCopy.requests(1) == "1 request" && CleanUpCopy.requests(3) == "3 requests")
        #expect(CleanUpCopy.result(couldNot: 0) == "All cleaned up.")
        for words in [CleanUpCopy.menuItem, CleanUpCopy.aurralMenuItem, CleanUpCopy.title, CleanUpCopy.aurralTitle,
                      CleanUpCopy.changesOff, CleanUpCopy.message(plan), CleanUpCopy.result(couldNot: 2)] {
            for service in ["lidarr", "navidrome", "aurral", "soulseek"] {
                #expect(!words.localizedCaseInsensitiveContains(service), "\(words)")
            }
        }
    }
}
