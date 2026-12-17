import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 40 A2: Aurral (stub) and Navidrome (mock). Each Aurral write notes the phone's saved feeds file at that moment
/// (M6: a mark is on disk before its send); writes can be held, failed (500) or have their answer lost (sent, then the
/// connection drops).
final class LiveChartRouting: HTTPTransport, @unchecked Sendable {
    let aurral = StubAurral()
    let navidrome = MockTransport()
    let dataDirectory: URL
    private let lock = NSLock()
    private var savedAtWrite: [(write: String, file: Data?)] = []
    private var failing: Set<String> = []
    private var losing: Set<String> = []
    private var holding = false
    private var partial = false
    private var held: [CheckedContinuation<Void, Never>] = []

    init(dataDirectory: URL) { self.dataDirectory = dataDirectory }

    /// Writes whose "METHOD path" ends with one of these answer 500 (nothing done).
    func fail(_ suffixes: Set<String>) { lock.withLock { failing = suffixes } }
    /// Writes whose "METHOD path" ends with one of these are done by Aurral, but the answer never arrives.
    func lose(_ suffixes: Set<String>) { lock.withLock { losing = suffixes } }
    /// Fix round 1 (I1): status reads answer 200 with no lists (`{}`), so they prove nothing (D570).
    func partialStatus(_ on: Bool) { lock.withLock { partial = on } }
    /// Aurral writes wait (until released) once they arrive.
    func holdWrites(_ on: Bool) {
        let waiting: [CheckedContinuation<Void, Never>] = lock.withLock {
            holding = on
            guard !on else { return [] }
            defer { held = [] }
            return held
        }
        waiting.forEach { $0.resume() }
    }
    var heldCount: Int { lock.withLock { held.count } }

    /// Each Aurral write ("METHOD path") and the feeds file on disk as it arrived.
    var writes: [(write: String, file: Data?)] { lock.withLock { savedAtWrite } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard request.url?.host == aurral.host else { return try await navidrome.send(request) }
        let method = request.httpMethod ?? "GET"
        let what = "\(method) \(request.url?.path ?? "")"
        if what == "GET /api/playlists/status", lock.withLock({ partial }), let url = request.url {
            return (Data("{}".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard method != "GET" else { return try await aurral.send(request) }
        let walker = FileManager.default.enumerator(at: dataDirectory, includingPropertiesForKeys: nil)
        let file = (walker?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }.first { String(decoding: $0, as: UTF8.self).contains("chartFlows") }
        let (fail, lost) = lock.withLock { () -> (Bool, Bool) in
            savedAtWrite.append((what, file))
            return (failing.contains { what.hasSuffix($0) }, losing.contains { what.hasSuffix($0) })
        }
        if lock.withLock({ holding }) {
            await withCheckedContinuation { continuation in
                let wait = lock.withLock { () -> Bool in
                    guard holding else { return false }
                    held.append(continuation)
                    return true
                }
                if !wait { continuation.resume() }
            }
        }
        if fail, let url = request.url {
            return (Data(#"{"error":"boom"}"#.utf8), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        let answer = try await aurral.send(request)
        if lost { throw URLError(.networkConnectionLost) }
        return answer
    }

    /// The live charts' book in a saved feeds file.
    static func book(in data: Data?) -> LiveChartBook? {
        struct File: Decodable { var liveCharts: LiveChartBook? }
        return data.flatMap { try? JSONDecoder().decode(File.self, from: $0) }?.liveCharts
    }
}

/// One phone: its own Keychain, defaults and files (under `root`), on a shared Aurral and Navidrome.
final class LiveChartDevice: @unchecked Sendable {
    let tmp: URL
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "LiveChartsTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let aurralStore = MemoryAurralStore()
    let lidarrStore = MemoryLidarrStore()
    let transport: HTTPTransport
    let nav: DiscoverNavidrome
    let navidrome: MockTransport

    init(root: URL, transport: HTTPTransport, navidrome: MockTransport, nav: DiscoverNavidrome) {
        tmp = root.appending(path: UUID().uuidString)
        self.transport = transport; self.navidrome = navidrome; self.nav = nav
    }

    func clear() {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    @MainActor func makeModel() -> AppModel {
        let model = AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(),
                             aurralStore: aurralStore, matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: FakeEngine(), previewTransport: transport, defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: FakeFetcher())
        model.aurralFeeds.phoneRegion = { nil }
        return model
    }

    @MainActor func signedIn(aurral: StubAurral?, lidarr: Bool = false, now: Date? = nil) async throws -> AppModel {
        nav.install(on: navidrome)
        if lidarr { try lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")) }
        let model = makeModel()
        if let now { model.aurralFeeds.now = { now } }
        try await model.signIn(urls: [URL(string: "http://192.168.1.2:4533")!], username: "admin", password: "pw")
        await model.refreshMusicFolders()
        if let aurral {
            _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
        }
        await model.liveChartsWork?.value
        return model
    }

    /// A cold start on the same Keychain, Aurral store, defaults and files.
    @MainActor func relaunched(now: Date) async -> AppModel {
        let model = makeModel()
        model.aurralFeeds.now = { now }
        model.resumeSavedSession()
        await model.refreshMusicFolders()
        await model.refreshAurralCapabilities(force: true)
        return model
    }
}

/// Polls `condition` with a deadline (never a sleep).
@MainActor func liveEventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(seconds))
    while !condition(), clock.now < deadline { await Task.yield() }
    return condition()
}

extension AppModel {
    /// Tests: a Discover read, then the live charts' run it started.
    func readStatusAndSettleLiveCharts() async {
        await refreshDiscover(force: true)
        await liveChartsWork?.value
    }
}

/// Round 40 A2 (owner, 2026-12-15; D588–D590): making a live chart, keeping every client-kept one up after each status
/// read (not only a chart on screen), Update now and Delete.
@MainActor @Suite(.serialized) final class LiveChartsTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "LiveChartsTests-\(UUID().uuidString)")
    let nav = DiscoverNavidrome()
    let transport: LiveChartRouting
    let device: LiveChartDevice

    init() {
        transport = LiveChartRouting(dataDirectory: root)
        device = LiveChartDevice(root: root, transport: transport, navidrome: transport.navidrome, nav: nav)
    }

    deinit {
        device.clear()
        try? FileManager.default.removeItem(at: root)
    }

    var aurral: StubAurral { transport.aurral }
    private var flowWrites: [String] {
        transport.writes.map(\.write).filter { $0.contains("/api/playlists/shared-playlists") || $0.contains("/api/playlists/static-playlists") }
    }

    func model(v3: Bool = false, now: Date) async throws -> AppModel {
        if v3 { aurral.useAurral3() } else { aurral.useAurral213() }
        aurral.setSyncedCreationDelay(reads: 0)
        aurral.setDeleteDelay(reads: 0)
        return try await device.signedIn(aurral: aurral, now: now)
    }

    /// 2.13: Make a live playlist on Worldwide (a chart flow holding the whole chart), listed by a status read.
    private func liveWorldwide(_ model: AppModel) async throws -> LiveChart {
        let page = try await model.chartPage(.worldwide)
        let made = try await model.makeLive(page)
        guard case .created(let id) = made else { Issue.record("made \(made)"); throw AurralError.notFound }
        await model.readStatusAndSettleLiveCharts()
        let live = try #require(model.liveChart(for: .worldwide))
        #expect(live.playlistId == id && live.keeper == .client)
        #expect(aurral.sharedPlaylistSongs(id)?.count == 30, "the whole chart")
        return live
    }

    /// D589: a client-kept live chart follows its chart after any status read, its chart never opened since: the songs
    /// coming in first, then the ones leaving.
    @Test func keepUpRunsForUnviewedChartAfterStatusRead() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let model = try await model(now: start)
        defer { model.signOut() }
        let live = try await liveWorldwide(model)
        #expect(live.stateLine == "Follows the chart every day while Magpie is open")
        aurral.setWorldwideChartOffset(3)
        let before = flowWrites
        await model.readStatusAndSettleLiveCharts()
        #expect(flowWrites == before, "within the day: nothing")
        model.aurralFeeds.now = { start.addingTimeInterval(LiveChartKeepUpPlan.interval + 60) }
        let asked = aurral.asked.count
        await model.readStatusAndSettleLiveCharts()
        let base = "/api/playlists/shared-playlists/\(live.playlistId)"
        #expect(Array(flowWrites.dropFirst(before.count)) == ["POST \(base)/tracks", "POST \(base)/track-removals"])
        #expect(aurral.asked.dropFirst(asked).contains("GET /api/discover/editorial/\(StubAurralDiscover.worldwideChart)"),
                "the chart read by the keep-up itself")
        #expect(Set(aurral.sharedPlaylistSongs(live.playlistId)?.map(\.title) ?? []) == Set((4...33).map { "World Song \($0)" }))
        let sent = flowWrites
        await model.readStatusAndSettleLiveCharts()
        #expect(flowWrites == sent, "once a day")
    }

    /// D589: never offline, never without the playlist permission (an existing live chart still shows, read only).
    @Test func neverOfflineOrWithoutPermission() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let model = try await model(now: start)
        defer { model.signOut() }
        let live = try await liveWorldwide(model)
        aurral.setWorldwideChartOffset(3)
        model.aurralFeeds.now = { start.addingTimeInterval(LiveChartKeepUpPlan.interval + 60) }
        let status = try #require(model.discover.status)
        let before = flowWrites
        aurral.setRole("user", for: StubAurral.defaultUsername)
        aurral.setPermissions(.init(accessFlow: false, addArtist: true, addAlbum: true), for: StubAurral.defaultUsername)
        await model.refreshAurralCapabilities(force: true)
        #expect(!model.aurralCanAddFlow && !model.canMakeLiveCharts)
        #expect(await model.keepLiveChartsUp(status).isEmpty)
        #expect(model.liveChart(for: .worldwide)?.playlistId == live.playlistId, "still Live, read only")
        await #expect(throws: AurralError.notPermitted) { _ = try await model.updateLiveChart(live) }
        model.updatePreferences { $0.downloads.offlineMode = .on }
        #expect(await model.keepLiveChartsUp(status).isEmpty)
        #expect(!model.canMakeLiveCharts && model.liveChartMigrationOffer == nil)
        #expect(flowWrites == before)
    }

    /// M6: the day's mark is on disk before the first song is sent; a failed send says so and waits for tomorrow.
    @Test func markSavedBeforeSend() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let model = try await model(now: start)
        defer { model.signOut() }
        let live = try await liveWorldwide(model)
        aurral.setWorldwideChartOffset(3)
        let later = start.addingTimeInterval(LiveChartKeepUpPlan.interval + 60)
        model.aurralFeeds.now = { later }
        transport.fail(["/tracks"])
        let status = try #require(model.discover.status)
        #expect(await model.keepLiveChartsUp(status).isEmpty, "the send failed")
        let atSend = try #require(transport.writes.last { $0.write.hasSuffix("/tracks") })
        #expect(LiveChartRouting.book(in: atSend.file)?.keptUpAt[live.playlistId] == later, "marked before it went")
        #expect(model.liveChart(for: .worldwide)?.failure == "Couldn\u{2019}t update just now. It\u{2019}ll try again tomorrow.")
        transport.fail([])
        let before = flowWrites
        #expect(await model.keepLiveChartsUp(status).isEmpty)
        #expect(flowWrites == before, "tomorrow, not now")
    }

    /// D589: one send per flow at a time: a second keep-up and an Update now wait their turn, and the day's mark holds.
    @Test(.timeLimit(.minutes(1))) func oneSendPerFlow() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let model = try await model(now: start)
        defer { model.signOut(); transport.holdWrites(false) }
        let live = try await liveWorldwide(model)
        aurral.setWorldwideChartOffset(3)
        model.aurralFeeds.now = { start.addingTimeInterval(LiveChartKeepUpPlan.interval + 60) }
        let status = try #require(model.discover.status)
        transport.holdWrites(true)
        let first = Task { await model.keepLiveChartsUp(status) }
        #expect(await liveEventually { self.transport.heldCount == 1 }, "the keep-up's first send is on its way")
        #expect(model.liveChart(for: .worldwide)?.busy == true)
        #expect(await model.keepLiveChartsUp(status).isEmpty)
        await #expect(throws: AurralError.runActive) { _ = try await model.updateLiveChart(live) }
        await #expect(throws: AurralError.runActive, "the hand Refresh now shares the one guard (D319)") {
            _ = try await model.refreshChartFlow(.worldwide)
        }
        transport.holdWrites(false)
        #expect(await first.value == [live.playlistId])
        let base = "/api/playlists/shared-playlists/\(live.playlistId)"
        #expect(flowWrites.filter { $0 == "POST \(base)/tracks" }.count == 1)
        #expect(flowWrites.filter { $0 == "POST \(base)/track-removals" }.count == 1)
    }

    /// D590: Update now on a chart Aurral keeps is Aurral 3's one sync, once; on a chart Magpie keeps, the whole chart
    /// now, a big change only after its confirmation.
    @Test func updateNow() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let model = try await model(v3: true, now: start)
        defer { model.signOut() }
        let page = try await model.chartPage(.worldwide)
        let made = try await model.makeLive(page)
        #expect(made == .adding(playlistId: StubAurral.syncedId(StubAurralDiscover.worldwideChart)))
        await model.readStatusAndSettleLiveCharts()
        let server = try #require(model.liveChart(for: .worldwide))
        #expect(server.keeper == .server && server.stateLine == "Follows the chart every day")
        #expect(try await model.updateLiveChart(server) == .updated)
        #expect(aurral.liveChartSyncs == [server.playlistId])
        #expect(try await model.makeLive(page) == .alreadyLive(playlistId: server.playlistId), "one per chart")
        model.signOut()

        let old = try await self.model(now: start)
        defer { old.signOut() }
        let live = try await liveWorldwide(old)
        aurral.setWorldwideChartOffset(20)   // 20 of 30 leave at once
        #expect(try await old.updateLiveChart(live) == .bigChange(leaving: 20, of: 30))
        let before = flowWrites
        #expect(flowWrites == before)
        #expect(try await old.updateLiveChart(live, confirmed: true) == .updated)
        #expect(Set(aurral.sharedPlaylistSongs(live.playlistId)?.map(\.title) ?? []) == Set((21...50).map { "World Song \($0)" }))
    }

    /// D591: "Changed today / yesterday / 3 days ago", from Aurral's `updatedAt`; hidden when Aurral didn't say.
    @Test func lastChangeWords() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let calendar = Calendar.current
        #expect(LiveChartCopy.lastChange(nil, now: now, calendar: calendar) == nil)
        #expect(LiveChartCopy.lastChange(now, now: now, calendar: calendar) == "Changed today")
        #expect(LiveChartCopy.lastChange(now.addingTimeInterval(3600), now: now, calendar: calendar) == "Changed today")
        #expect(LiveChartCopy.lastChange(calendar.date(byAdding: .day, value: -1, to: now), now: now, calendar: calendar)
                == "Changed yesterday")
        #expect(LiveChartCopy.lastChange(calendar.date(byAdding: .day, value: -3, to: now), now: now, calendar: calendar)
                == "Changed 3 days ago")
        for words in [LiveChartCopy.makeLive, LiveChartCopy.live, LiveChartCopy.serverKept, LiveChartCopy.clientKept,
                      LiveChartCopy.makeSheet, LiveChartCopy.handEdits, LiveChartCopy.migrationTitle,
                      LiveChartCopy.migrationBody, LiveChartCopy.makeThemLive, LiveChartCopy.notNow, LiveChartCopy.making,
                      LiveChartCopy.makeFailed, LiveChartCopy.keepUpFailed, LiveChartCopy.yourLiveCharts] {
            for service in ["Aurral", "Navidrome", "Lidarr", "Deezer", "Soulseek"] { #expect(!words.contains(service)) }
        }
    }
}
