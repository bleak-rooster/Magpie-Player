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
}
