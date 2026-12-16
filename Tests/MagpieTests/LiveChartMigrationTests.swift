import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 40 A2 (owner Q2 and Q4, 2026-12-15; D592, D593): the old chart playlists, offered once per device; "Make them
/// live" replaces each (removed first, then Aurral's import under the same name), every step saved before its send and
/// resumed from a fresh status read; never on 2.13, never another user's.
@MainActor @Suite(.serialized) final class LiveChartMigrationTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "LiveChartMigrationTests-\(UUID().uuidString)")
    let nav = DiscoverNavidrome()
    let transport: LiveChartRouting
    let device: LiveChartDevice
    let other: LiveChartDevice

    init() {
        transport = LiveChartRouting(dataDirectory: root)
        device = LiveChartDevice(root: root, transport: transport, navidrome: transport.navidrome, nav: nav)
        other = LiveChartDevice(root: root, transport: transport, navidrome: transport.navidrome, nav: nav)
    }

    deinit {
        device.clear()
        other.clear()
        try? FileManager.default.removeItem(at: root)
    }

    var aurral: StubAurral { transport.aurral }
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var writes: [String] { transport.writes.map(\.write) }
    private var deletes: [String] { writes.filter { $0.hasPrefix("DELETE") } }
    private var adds: [String] { writes.filter { $0.hasSuffix("/library") } }
    private let worldwideImport = StubAurral.syncedId(StubAurralDiscover.worldwideChart)

    func model(_ on: LiveChartDevice? = nil, v3: Bool = true) async throws -> AppModel {
        if v3 { aurral.useAurral3() } else { aurral.useAurral213() }
        aurral.setSyncedCreationDelay(reads: 0)
        aurral.setDeleteDelay(reads: 0)
        return try await (on ?? device).signedIn(aurral: aurral, now: start)
    }

    /// Five status reads, each with the live charts' run it started (a page following the change does the same).
    private func settle(_ model: AppModel) async {
        for _ in 0..<5 { await model.readStatusAndSettleLiveCharts() }
    }

    /// An old chart flow (Create flow… before this round: the top 10), as the server lists it.
    @discardableResult
    private func oldWorldwide(_ model: AppModel) async throws -> String {
        let page = try await model.chartPage(.worldwide)
        let flow = try await model.createChartFlow(page, count: 10)
        await model.readStatusAndSettleLiveCharts()
        return flow.playlistId
    }

    @Test func asksOncePerDevice() async throws {
        let model = try await model()
        defer { model.signOut() }
        let old = try await oldWorldwide(model)
        let offer = try #require(model.liveChartMigrationOffer)
        #expect(offer.items.map(\.playlistId) == [old] && offer.items.first?.name == "Top Worldwide")
        #expect(model.liveChart(for: .worldwide) == nil, "not live yet")
        // A status that isn't the user's whole list offers nothing, and an answer then saves nothing.
        let whole = try #require(model.discover.status)
        var partial = whole
        partial.userKnown = false
        model.noteStatus(partial)
        #expect(model.liveChartMigrationOffer == nil)
        await model.acceptLiveChartMigration()
        model.declineLiveChartMigration()
        #expect(model.liveChartConsent == nil, "nothing saved: asked again")
        model.noteStatus(whole)
        await model.acceptLiveChartMigration()
        #expect(model.liveChartMigrationOffer == nil)
        await settle(model)
        #expect(model.liveChart(for: .worldwide)?.keeper == .server)
        // Another old chart playlist later: this device has asked.
        aurral.addSharedPlaylist(id: "pl-old-au", name: "Top Australia", provider: nil, sourceName: "Charts",
                                 songs: [("Song", "Artist", 200_000)])
        await model.readStatusAndSettleLiveCharts()
        #expect(model.liveChartMigrationOffer == nil)
        // Another phone on the same account hasn't.
        let second = try await self.model(other)
        defer { second.signOut() }
        #expect(second.liveChartMigrationOffer?.items.map(\.playlistId) == ["pl-old-au"])
    }

    @Test func notNowNeverAsksAgain() async throws {
        let first = try await model()
        let old = try await oldWorldwide(first)
        #expect(first.liveChartMigrationOffer != nil)
        first.declineLiveChartMigration()
        #expect(first.liveChartMigrationOffer == nil)
        await first.readStatusAndSettleLiveCharts()
        #expect(deletes.isEmpty && adds.isEmpty, "nothing sent")
        // After a relaunch: still not asked; the chart still offers Make a live playlist.
        let model = await device.relaunched(now: start)
        defer { model.signOut() }
        await model.readStatusAndSettleLiveCharts()
        #expect(model.liveChartMigrationOffer == nil)
        #expect(model.canMakeLive(.worldwide))
        let page = try await model.chartPage(.worldwide)
        #expect(try await model.makeLive(page) == .migrating)
        await settle(model)
        #expect(model.liveChart(for: .worldwide)?.keeper == .server)
        #expect(deletes == ["DELETE /api/playlists/static-playlists/\(old)"])
        #expect(adds == ["POST /api/discover/playlists/deezer/\(StubAurralDiscover.worldwideChart)/library"])
    }

    /// Each step is on disk before its send; a lost answer is re-proven by a fresh status after a relaunch, and
    /// nothing is sent twice.
    @Test func resumesFromSavedStepAfterRelaunch() async throws {
        let first = try await model()
        let old = try await oldWorldwide(first)
        aurral.setDeleteDelay(reads: 2)
        transport.lose(["DELETE /api/playlists/static-playlists/\(old)"])
        await first.acceptLiveChartMigration()
        let atDelete = try #require(transport.writes.first { $0.write.hasPrefix("DELETE") })
        let marked = try #require(LiveChartRouting.book(in: atDelete.file)?.migration[old])
        #expect(marked.step == .removing && marked.sentAt == start && marked.chartKey == "worldwide")
        transport.lose([])
        // Relaunched within the resend wait: the old one is still listed, so nothing goes; then it's gone: the add.
        let model = await device.relaunched(now: start.addingTimeInterval(30))
        defer { model.signOut() }
        await settle(model)
        #expect(deletes.count == 1, "never sent again on a guess")
        #expect(model.liveChart(for: .worldwide)?.keeper == .server)
        #expect(adds.count == 1)
        let atAdd = try #require(transport.writes.first { $0.write.hasSuffix("/library") })
        #expect(LiveChartRouting.book(in: atAdd.file)?.migration[old]?.step == .adding)
        #expect(model.aurralFeeds.liveChartBook.migration[old]?.step == .done)
        #expect(model.liveChart(for: .worldwide)?.playlistId == worldwideImport)
    }

    /// Only the user's own old chart playlist, as a fresh status lists it: another user's is never offered, and an entry
    /// naming it (from wherever) sends nothing.
    @Test func removesOnlyOwnConfirmed() async throws {
        aurral.addUser(id: 2, username: "jordan", password: "test-password")
        aurral.addSharedPlaylist(id: "pl-jordans", name: "Top Worldwide", provider: nil, owner: 2, sourceName: "Charts",
                                 songs: [("World Song 1", "World Artist 1", 200_000)])
        let model = try await model()
        defer { model.signOut() }
        #expect(model.liveChartMigrationOffer == nil, "another user's isn't offered")
        #expect(model.aurralFeeds.setLiveChartBook(LiveChartBook(
            migration: ["pl-jordans": .init(chartKey: "worldwide", oldId: "pl-jordans")])))
        await model.readStatusAndSettleLiveCharts()
        #expect(deletes.isEmpty && adds.isEmpty)
    }

    /// Two phones making the same chart live: Aurral keeps one import per user and chart.
    @Test func addIsIdempotentWhenTwoDevicesMigrate() async throws {
        let a = try await model()
        defer { a.signOut() }
        let old = try await oldWorldwide(a)
        let b = try await model(other)
        defer { b.signOut() }
        #expect(b.liveChartMigrationOffer?.items.map(\.playlistId) == [old])
        aurral.setDeleteDelay(reads: 1)
        await a.acceptLiveChartMigration()
        await b.acceptLiveChartMigration()
        for _ in 0..<3 {
            await a.readStatusAndSettleLiveCharts()
            await b.readStatusAndSettleLiveCharts()
        }
        #expect(a.liveChart(for: .worldwide)?.keeper == .server && b.liveChart(for: .worldwide)?.keeper == .server)
        let imports = (a.discover.status?.sharedPlaylists ?? []).filter { $0.importExternalId == StubAurralDiscover.worldwideChart }
        #expect(imports.map(\.id) == [worldwideImport], "one import")
        #expect(a.liveChart(for: .worldwide)?.playlistId == b.liveChart(for: .worldwide)?.playlistId)
    }

    /// 2.13: no server change ever; consent makes its chart flows follow the whole chart here.
    @Test func never213() async throws {
        let model = try await model(v3: false)
        defer { model.signOut() }
        let old = try await oldWorldwide(model)
        let offer = try #require(model.liveChartMigrationOffer)
        #expect(offer.items.map(\.playlistId) == [old] && offer.items.allSatisfy { !$0.replaced })
        #expect(model.liveChart(for: .worldwide) == nil, "not followed before the owner says so")
        await model.acceptLiveChartMigration()
        for _ in 0..<2 { await model.readStatusAndSettleLiveCharts() }
        #expect(deletes.isEmpty && adds.isEmpty && aurral.liveChartSyncs.isEmpty)
        #expect(model.liveChart(for: .worldwide)?.keeper == .client)
        #expect(model.aurralFeeds.liveChartBook.migration.isEmpty)
    }
}

/// Round 40 A2 (D588): the four setups. Navidrome alone and + Lidarr: no live charts, nothing offered or asked of
/// Aurral. + Aurral and all: made, kept and offered; without the playlist permission, read only.
@MainActor @Suite(.serialized) final class LiveChartsFourSetupsTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "LiveChartsFourSetupsTests-\(UUID().uuidString)")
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

    @Test func fourSetups() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        aurral.setSyncedCreationDelay(reads: 0)
        for lidarr in [false, true] {
            let model = try await device.signedIn(aurral: nil, lidarr: lidarr, now: start)
            #expect(model.liveCharts.isEmpty && model.liveChartMigrationOffer == nil)
            #expect(!model.canMakeLiveCharts && !model.canMakeLive(.worldwide))
            let page = ChartPage(chart: .worldwide, name: "Top Worldwide", songs: [], playlistId: nil, libraryPlaylistId: nil)
            await #expect(throws: AurralError.notPermitted) { _ = try await model.makeLive(page) }
            #expect(model.afterLiveChartStatusRead(AurralStatus(flows: [])) == nil)
            model.signOut()
        }
        #expect(aurral.asked.isEmpty, "nothing asked of Aurral")
        for (lidarr, v3) in [(false, false), (true, true)] {
            if v3 { aurral.useAurral3() } else { aurral.useAurral213() }
            aurral.setRole("admin", for: StubAurral.defaultUsername)
            let model = try await device.signedIn(aurral: aurral, lidarr: lidarr, now: start)
            #expect(model.canMakeLiveCharts && model.canMakeLive(.worldwide))
            let page = try await model.chartPage(.worldwide)
            _ = try await model.makeLive(page)
            await model.readStatusAndSettleLiveCharts()
            let live = try #require(model.liveChart(for: .worldwide))
            #expect(live.keeper == (v3 ? .server : .client))
            #expect(model.liveCharts.map(\.playlistId) == [live.playlistId])
            #expect(!model.canMakeLive(.worldwide), "already live")
            // Without the playlist permission: still Live, nothing to make, update or migrate.
            aurral.setRole("user", for: StubAurral.defaultUsername)
            aurral.setPermissions(.init(accessFlow: false, addArtist: true, addAlbum: true), for: StubAurral.defaultUsername)
            await model.refreshAurralCapabilities(force: true)
            #expect(!model.canMakeLiveCharts && !model.canMakeLive(.genre(132)))
            #expect(model.liveChart(for: .worldwide) != nil && model.liveChartMigrationOffer == nil)
            await #expect(throws: AurralError.notPermitted) { _ = try await model.updateLiveChart(live) }
            aurral.setPermissions(.init(accessFlow: true, addArtist: true, addAlbum: true), for: StubAurral.defaultUsername)
            aurral.removeSharedPlaylist(id: live.playlistId)   // the next setup starts with none
            model.signOut()
        }
    }
}
