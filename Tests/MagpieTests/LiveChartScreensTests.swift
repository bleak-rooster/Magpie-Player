import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 40 A3 (D595, D597): what Trending, Discover and the sheets show of live charts, in the four setups: Make a live
/// playlist only where one can be made, "Making it live…" never a second button, Open only once the playlist is there,
/// Update now and Delete hidden without the playlist permission, and the migration sheet asked once.
@MainActor @Suite(.serialized) final class LiveChartScreensTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "LiveChartScreensTests-\(UUID().uuidString)")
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
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func fourSetupsShowOnlyWhatWorks() async throws {
        aurral.setSyncedCreationDelay(reads: 0)
        for lidarr in [false, true] {
            let model = try await device.signedIn(aurral: nil, lidarr: lidarr, now: start)
            #expect(model.liveChartControl(for: .worldwide) == .hidden && model.shownLiveCharts.isEmpty, "Trending is hidden (D93)")
            model.signOut()
        }
        for (lidarr, v3) in [(false, false), (true, true)] {
            if v3 { aurral.useAurral3() } else { aurral.useAurral213() }
            aurral.setRole("admin", for: StubAurral.defaultUsername)
            let model = try await device.signedIn(aurral: aurral, lidarr: lidarr, now: start)
            #expect(model.liveChartControl(for: .worldwide) == .make && model.shownLiveCharts.isEmpty)
            let page = try await model.chartPage(.worldwide)
            _ = try await model.makeLive(page)
            await model.readStatusAndSettleLiveCharts()
            let live = try #require(model.shownLiveChart(for: .worldwide))
            #expect(model.liveChartControl(for: .worldwide) == .hidden, "the card shows instead")
            #expect(model.shownLiveCharts.map(\.playlistId) == [live.playlistId])
            // Without the playlist permission: still Live, read only.
            aurral.setRole("user", for: StubAurral.defaultUsername)
            aurral.setPermissions(.init(accessFlow: false, addArtist: true, addAlbum: true), for: StubAurral.defaultUsername)
            await model.refreshAurralCapabilities(force: true)
            #expect(model.shownLiveChart(for: .worldwide) != nil && !model.liveChartsMayWrite)
            #expect(model.liveChartControl(for: .genre(132)) == .hidden, "nothing to make")
            aurral.setPermissions(.init(accessFlow: true, addArtist: true, addAlbum: true), for: StubAurral.defaultUsername)
            aurral.removeSharedPlaylist(id: live.playlistId)
            model.signOut()
        }
    }

    @Test func offlineOffersNothingToMake() async throws {
        aurral.useAurral3()
        let model = try await device.signedIn(aurral: aurral, now: start)
        defer { model.setOfflineMode(on: false); model.signOut() }
        #expect(model.liveChartControl(for: .worldwide) == .make)
        model.setOfflineMode(on: true)
        #expect(model.liveChartControl(for: .worldwide) == .hidden, "no dead button offline")
    }

    @Test func aTapStillAskingIsMaking() async throws {
        aurral.useAurral3()
        let model = try await device.signedIn(aurral: aurral, now: start)
        defer { model.signOut() }
        model.aurralFeeds.liveActivity.asking.insert("worldwide")
        #expect(model.liveChartControl(for: .worldwide) == .making, "its own busy state, never a second button")
        model.aurralFeeds.liveActivity.asking.remove("worldwide")
        model.aurralFeeds.liveActivity.makeFailed.insert("worldwide")
        #expect(model.liveChartControl(for: .worldwide) == .failed, "Make a live playlist stays to try again")
    }

    @Test func noOpenUntilThePlaylistIsPublished() async throws {
        aurral.useAurral3()
        aurral.setSyncedCreationDelay(reads: 0)
        let model = try await device.signedIn(aurral: aurral, now: start)
        defer { model.signOut() }
        _ = try await model.makeLive(try await model.chartPage(.worldwide))
        await model.readStatusAndSettleLiveCharts()
        let live = try #require(model.shownLiveChart(for: .worldwide))
        // The mock Navidrome holds no playlist Aurral published, so there is nothing to open: no Open button, no dead link.
        #expect(model.liveChartPlaylistId(live) == nil, "no Open until Aurral has published it")
        #expect(model.liveChartRowsPlaylist(for: .worldwide) == nil, "nor rows matched to a playlist that isn't there")
    }

    /// 2.13: Make a live playlist on Worldwide, listed by a status read.
    private func liveWorldwide(_ model: AppModel) async throws -> LiveChart {
        _ = try await model.makeLive(try await model.chartPage(.worldwide))
        await model.readStatusAndSettleLiveCharts()
        return try #require(model.shownLiveChart(for: .worldwide))
    }

    /// Fix round 1 (I2, D635): a chart being deleted stays in the card and the row ("Removing it…") until Aurral's status
    /// settles it, then it is gone and Make a live playlist is back.
    @Test func deleteKeepsTheChartUntilAurralSettlesIt() async throws {
        aurral.useAurral213()
        aurral.setSyncedCreationDelay(reads: 0)
        aurral.setDeleteDelay(reads: 1)
        let model = try await device.signedIn(aurral: aurral, now: start)
        defer { model.signOut() }
        let live = try await liveWorldwide(model)
        let item = try #require(model.liveChartToDelete(live))
        let state = try await model.deleteLiveChart(live, confirmed: item)
        #expect(state != .unheard)
        #expect(model.shownLiveChart(for: .worldwide) != nil && model.liveChartIsRemoving(live), "still shown, removing")
        #expect(model.liveChartControl(for: .worldwide) == .hidden, "no second playlist made under it")
        for _ in 0..<5 where model.shownLiveChart(for: .worldwide) != nil { await model.checkLiveChartRemovals() }
        #expect(model.shownLiveChart(for: .worldwide) == nil && !model.liveChartIsRemoving(live), "settled")
        #expect(model.liveChartControl(for: .worldwide) == .make)
    }

    /// Fix round 1 (I2): a delete whose answer is lost leaves the chart shown, says so, and the one follow-up settles it.
    @Test func lostDeleteAnswerSaysSoAndIsChecked() async throws {
        aurral.useAurral213()
        aurral.setSyncedCreationDelay(reads: 0)
        aurral.setDeleteDelay(reads: 0)
        let model = try await device.signedIn(aurral: aurral, now: start)
        defer { model.signOut() }
        let live = try await liveWorldwide(model)
        let item = try #require(model.liveChartToDelete(live))
        transport.lose([live.playlistId])
        let actions = LiveChartActions()
        await actions.delete(live, confirmed: item, model: model)
        #expect(actions.note?.text == LiveChartWords.unheard, "the note lives on a card that is still there")
        #expect(model.shownLiveChart(for: .worldwide) != nil && model.liveChartIsRemoving(live))
        for _ in 0..<5 where model.shownLiveChart(for: .worldwide) != nil { await model.checkLiveChartRemovals() }
        #expect(model.shownLiveChart(for: .worldwide) == nil, "Aurral had done it: checked, and gone")
    }

    /// Fix round 1 (M2): Update now waits for a delete and Delete waits for an update; nothing is sent.
    @Test func updateAndDeleteDoNotOverlap() async throws {
        aurral.useAurral3()
        aurral.setSyncedCreationDelay(reads: 0)
        let model = try await device.signedIn(aurral: aurral, now: start)
        defer { model.signOut() }
        let live = try await liveWorldwide(model)
        let item = try #require(model.liveChartToDelete(live))
        let before = transport.writes.count
        let actions = LiveChartActions()
        actions.deleteWorking = true
        await actions.update(live, model: model)
        #expect(actions.note == nil && !actions.updating && transport.writes.count == before, "no update during a delete")
        actions.deleteWorking = false
        actions.updating = true
        await actions.delete(live, confirmed: item, model: model)
        #expect(!actions.deleteWorking && transport.writes.count == before && model.discover.removing[live.playlistId] == nil,
                "no delete during an update")
    }

    /// Fix round 1 (M5): no Make a live playlist while the chart's flow isn't confirmed (still being made).
    @Test func noMakeWhileAFlowIsUnconfirmed() async throws {
        aurral.useAurral213()
        let model = try await device.signedIn(aurral: aurral, now: start)
        defer { model.signOut() }
        _ = try await model.createChartFlow(try await model.chartPage(.worldwide), count: 10)
        #expect(model.chartFlow(for: .worldwide)?.confirmed == false)
        #expect(model.liveChartControl(for: .worldwide) == .hidden)
    }
}

/// Round 40 A3 fix round 2 (D636): the owner's word on a device ("Not now", the charts made live here) is kept over a
/// sign-out on purpose (D593), but a UI test's full reset (`-MagpieResetState` with `-MagpieUITesting`) starts from
/// nothing: otherwise the first test to answer the migration sheet silences it for every test after.
@MainActor struct LiveChartResetTests {
    @Test func aUITestResetForgetsWhatLiveChartsRemember() {
        let suite = "LiveChartResetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
        defer { store.clear() }
        let host = ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]
        let consent = AppModel.liveChartConsentKeyPrefix + "scope-a", madeHere = AppModel.liveChartsMadeHereKeyPrefix + "scope-a"
        defaults.set("notNow", forKey: consent)
        defaults.set(["flow-1"], forKey: madeHere)
        _ = AppModel.restore(store: store, defaults: defaults, environment: host)
        #expect(defaults.string(forKey: consent) == "notNow" && defaults.stringArray(forKey: madeHere) == ["flow-1"],
                "the app itself keeps them over a sign-out (D593)")
        defaults.set("YES", forKey: "MagpieUITesting")
        defaults.set(true, forKey: "MagpieResetState")
        _ = AppModel.restore(store: store, defaults: defaults, environment: host)
        #expect(defaults.object(forKey: consent) == nil && defaults.object(forKey: madeHere) == nil,
                "a UI test's reset starts from nothing")
    }
}
