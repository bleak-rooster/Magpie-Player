import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 29 A (owner, 2026-11-23, D352–D358): Aurral 3 in the app, against StubAurral's contract 2 mode and a mock
/// Navidrome: the capabilities read on contract 2, Aurral 3's spellings sent (and 2.13's never), and the delete words.
@MainActor @Suite(.serialized) final class Aurral3AppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "Aurral3AppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "Aurral3AppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = Round14Routing()
    let nav = DiscoverNavidrome()
    let aurralStore = MemoryAurralStore()
    let lidarrStore = MemoryLidarrStore()

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    var aurral: StubAurral { transport.aurral }

    func model(aurralSetUp: Bool = true, v3: Bool = true) async throws -> AppModel {
        if v3 { aurral.useAurral3() } else { aurral.useAurral213() }
        aurral.setSyncedCreationDelay(reads: 0)
        nav.install(on: transport.navidrome)
        let model = AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(),
                             aurralStore: aurralStore, matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: FakeEngine(), previewTransport: transport, defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: FakeFetcher())
        model.aurralFeeds.phoneRegion = { nil }
        try await model.signIn(urls: [URL(string: "http://192.168.1.2:4533")!], username: "admin", password: "pw")
        await model.refreshMusicFolders()
        if aurralSetUp {
            _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
        }
        return model
    }

    /// 2.13's spellings, never sent to Aurral 3.
    private var v1Spelled: [String] {
        aurral.asked.filter { $0.contains("/api/playlists/shared-playlists") || $0.contains("/api/discover/editorial") }
    }

    /// Navidrome alone and + Lidarr: no contract, 2.13's Remove words. + Aurral 3 and all: contract 2, every round-14
    /// capability, no downloader said, the playlists read from `staticPlaylists`, and the songs-stay words.
    @Test(arguments: [false, true]) func fourSetups_aurral3(_ lidarr: Bool) async throws {
        if lidarr { try lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")) }
        aurral.addSharedPlaylist(id: "pl-road", name: "Road Trip", provider: nil, songs: [("Lullaby", "Low", 251_000)])
        let model = try await model(aurralSetUp: false)
        defer { model.signOut() }
        #expect(model.aurralContract == .none && model.aurralCapabilities == .none)
        #expect(!model.aurralPlaylistDeleteKeepsSongs && model.chartFlowRemoveNote == DiscoverPagesCopy.removeFlowNote)
        #expect(aurral.asked.isEmpty, "nothing asked of Aurral without it")
        _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        #expect(model.aurralContract == .v2_3x)
        let can = model.aurralCapabilities
        #expect(can.trending && can.editorialPlaylists && can.search && can.flowDownload && can.trackResearch && can.manage)
        #expect(model.aurralCanAddFlow && model.aurralHasDownloader == nil)
        #expect(model.discover.status?.sharedPlaylists.map(\.id) == ["pl-road"], "Aurral 3's staticPlaylists read")
        #expect(model.aurralPlaylistDeleteKeepsSongs && model.chartFlowRemoveNote == AurralDeleteCopy.songsStay)
        #expect(v1Spelled.isEmpty)
    }

    /// A non-admin with Aurral 3's `accessPlaylists` may add flows; without it, not.
    @Test func accessPlaylistsGatesAddFlow() async throws {
        aurral.setRole("user", for: StubAurral.defaultUsername)
        aurral.setPermissions(.init(accessFlow: true, addArtist: true, addAlbum: true), for: StubAurral.defaultUsername)
        let model = try await model()
        defer { model.signOut() }
        #expect(model.aurralCanAddFlow)
        #expect(model.discover.bootstrap?.user?.permissions?.accessFlow == true)
        aurral.setPermissions(.init(accessFlow: false, addArtist: true, addAlbum: true), for: StubAurral.defaultUsername)
        await model.refreshAurralCapabilities(force: true)
        #expect(!model.aurralCanAddFlow)
    }

    /// A chart flow on Aurral 3: the chart read through `discover/playlists/deezer/:id`, made, given its songs and
    /// removed through `static-playlists`; 2.13's spellings never sent.
    @Test func chartFlow_createOnV3SendsStaticPlaylists() async throws {
        let model = try await model()
        defer { model.signOut() }
        let page = try await model.chartPage(.worldwide)
        #expect(aurral.asked.contains("GET /api/discover/playlists/deezer/\(StubAurralDiscover.worldwideChart)"))
        #expect(page.songs.count == 30)
        _ = try await model.createChartFlow(page, count: 10)
        #expect(await model.checkChartFlow(page) == .live(.inYourFlows))
        let id = try #require(model.chartFlow(for: .worldwide)?.playlistId)
        _ = try await model.resizeChartFlow(page, count: 5)
        try await model.removeChartFlow(.worldwide)
        let base = "/api/playlists/static-playlists"
        let writes = aurral.asked.filter { $0.contains(base) }
        #expect(writes == ["POST \(base)", "POST \(base)/\(id)/track-removals", "DELETE \(base)/\(id)"])
        #expect(v1Spelled.isEmpty)
    }

    /// Add flow, Discover playlists and Retry on Aurral 3 use its spellings.
    @Test func addFlow_v3UsesBrowseAdd() async throws {
        let model = try await model()
        defer { model.signOut() }
        await model.aurralFeeds.refresh(.editorial, force: true)
        #expect(aurral.asked.contains("GET /api/discover/playlists"))
        #expect(model.aurralFeeds.editorial?.forYou.isEmpty == false)
        #expect(model.aurralFeeds.editorial?.genres.first?.id == 0, "Popular keeps id 0")
        let client = try #require(model.aurralClient)
        _ = try await client.addEditorialPlaylist("908622995")
        #expect(aurral.asked.last == "POST /api/discover/playlists/deezer/908622995/library")
        #expect(v1Spelled.isEmpty)
    }

    /// D358: on Aurral 3 a playlist's Delete and a chart flow's Remove say the songs stay; on 2.13 the words are as
    /// before.
    @Test func delete_v3WordsSaySongsStay() async throws {
        let v3 = AurralItemToDelete(id: "pl-1", name: "Road Trip", kind: .playlist, songsStayInLibrary: true)
        #expect(AurralDeleteCopy.message(v3) == "The playlist goes. Songs stay in your library.")
        let v1 = AurralItemToDelete(id: "pl-1", name: "Road Trip", kind: .playlist)
        #expect(AurralDeleteCopy.message(v1) == AurralDeleteCopy.message(.playlist))
        let flow = AurralItemToDelete(id: "f-1", name: "Chill", kind: .flow)
        #expect(AurralDeleteCopy.message(flow) == AurralDeleteCopy.message(.flow), "a flow's delete words unchanged")
        let model = try await model(v3: false)
        defer { model.signOut() }
        #expect(model.aurralContract == .v1_213 && !model.aurralPlaylistDeleteKeepsSongs)
        #expect(model.chartFlowRemoveNote == DiscoverPagesCopy.removeFlowNote)
        #expect(model.chartFlowEditNote == DiscoverPagesCopy.editFlowNote)
    }

    // MARK: - Fix round 1

    /// Signed in with the user's flow "Discover Weekly" and own Aurral playlist "Road Songs", each with its Navidrome
    /// copy, so Discover offers Delete on both (D212).
    private func withOwnItems(v3: Bool) async throws -> AppModel {
        nav.lists["pl-road-songs"] = ("Road Songs", ["a-words"])
        aurral.setFlows([.init(id: "flow-dw", name: "Discover Weekly")])
        aurral.setJobs([
            .init(flowId: "flow-dw", artistName: "Low", trackName: "Lullaby", durationMs: 251_000),
            .init(flowId: "flow-dw", artistName: "Low", trackName: "Words"),
            .init(flowId: "flow-dw", artistName: "Nobody", trackName: "Unknown Song", durationMs: 180_000),
        ])
        aurral.addSharedPlaylist(id: "shared-road", name: "Road Songs", provider: nil,
                                 songs: [(title: "Words", artist: "Low", durationMs: 200_000)])
        let model = try await model(v3: v3)
        await model.refreshDiscover(force: true)
        return model
    }

    /// Task I1: the Delete dialog's words come from the item Discover offers: on Aurral 3 a playlist's songs stay; a
    /// flow's words, and 2.13's, are as before.
    @Test(arguments: [true, false]) func deletable_songsStayOnlyForAurral3Playlists(_ v3: Bool) async throws {
        let model = try await withOwnItems(v3: v3)
        defer { model.signOut() }
        let playlist = try #require(model.deletableAurralItem(playlistId: "pl-road-songs"))
        let flow = try #require(model.deletableAurralItem(playlistId: "pl-dw"))
        #expect(playlist.kind == .playlist && playlist.songsStayInLibrary == v3)
        #expect(flow.kind == .flow && !flow.songsStayInLibrary)
        #expect(AurralDeleteCopy.message(playlist) == (v3 ? AurralDeleteCopy.songsStay : AurralDeleteCopy.message(.playlist)))
        #expect(model.chartFlowEditNote == (v3 ? DiscoverPagesCopy.editFlowNoteSongsStay : DiscoverPagesCopy.editFlowNote))
    }

    /// Security L2: what is sent is exactly what was confirmed, words included: confirmed on 2.13's words, now on
    /// Aurral 3's, nothing is sent.
    @Test func delete_contractChangedSinceConfirm_sendsNothing() async throws {
        let model = try await withOwnItems(v3: true)
        defer { model.signOut() }
        var confirmed = try #require(model.deletableAurralItem(playlistId: "pl-road-songs"))
        confirmed.songsStayInLibrary = false   // what the dialog said before Aurral 3 was read
        let before = aurral.asked.filter { $0.hasPrefix("DELETE") }
        await #expect(throws: AurralDeleteRefusal.changed) {
            _ = try await model.deleteAurralItem(playlistId: "pl-road-songs", confirmed: confirmed)
        }
        #expect(aurral.asked.filter { $0.hasPrefix("DELETE") } == before, "nothing sent")
    }

    /// Task I2 / security M1: the same account signs in again while Aurral 3's bootstrap fails. The new session takes
    /// the contract from the bootstrap kept for the account, so Refresh now and Remove flow use Aurral 3's spelling;
    /// nothing goes to 2.13's, and Refresh now keeps the flow.
    @Test func reSignIn_failingBootstrap_neverSends213Spelling() async throws {
        let model = try await model()
        defer { model.signOut() }
        let page = try await model.chartPage(.worldwide)
        _ = try await model.createChartFlow(page, count: 10)
        #expect(await model.checkChartFlow(page) == .live(.inYourFlows))
        let id = try #require(model.chartFlow(for: .worldwide)?.playlistId)
        aurral.setBootstrapStatus(500)
        _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        aurral.setWorldwideChartOffset(3)
        let before = aurral.asked.count
        _ = try await model.refreshChartFlow(.worldwide)
        let sent = Array(aurral.asked.dropFirst(before))
        #expect(sent.contains("POST /api/playlists/static-playlists/\(id)/track-removals"), "\(sent)")
        #expect(model.chartFlow(for: .worldwide)?.playlistId == id, "kept")
        #expect(!model.aurralFeeds.chartFlows.wasRemoved(id))
        try await model.removeChartFlow(.worldwide)
        #expect(aurral.asked.contains("DELETE /api/playlists/static-playlists/\(id)"))
        #expect(!aurral.asked.contains { $0.contains("shared-playlists") || $0.contains("discover/editorial") })
    }

    /// Task M3 / security M1: Aurral is upgraded from 2.13 to 3 mid-session; the next keep-up's 2.13 spelling meets a
    /// 404, the bootstrap is read again and names another contract: the flow is not forgotten, and the next try uses
    /// Aurral 3's spelling.
    @Test func upgradeMidSession_keepUpForgetsNothing() async throws {
        let model = try await model(v3: false)
        defer { model.signOut() }
        let start = Date()
        model.aurralFeeds.now = { start }
        let page = try await model.chartPage(.worldwide)
        _ = try await model.createChartFlow(page, count: 10)
        #expect(await model.checkChartFlow(page) == .live(.inYourFlows))
        let id = try #require(model.chartFlow(for: .worldwide)?.playlistId)
        await model.refreshDiscover(force: true)
        aurral.setWorldwideChartOffset(3)
        let moved = try await model.chartPage(.worldwide, fresh: true)
        aurral.useAurral3()
        model.aurralFeeds.now = { start.addingTimeInterval(AppModel.chartFlowKeepUpInterval + 60) }
        #expect(await !model.keepChartFlowUp(moved), "the 2.13 spelling met a 404")
        #expect(model.chartFlow(for: .worldwide)?.playlistId == id, "not forgotten")
        #expect(!model.aurralFeeds.chartFlows.wasRemoved(id))
        #expect(aurral.sharedPlaylistSongs(id)?.count == 10, "nothing changed on the server")
        _ = try await model.resizeChartFlow(moved, count: 10)
        #expect(aurral.asked.contains("POST /api/playlists/static-playlists/\(id)/track-removals"))
    }

    // MARK: - Fix round 2

    /// R1: the upgrade's 404 sends Magpie to re-read, and the re-read fails too (a 404): still not gone. Refresh now
    /// and keep-up forget nothing and say Aurral changed.
    @Test func upgradeMidSession_failedReRead_forgetsNothing() async throws {
        let model = try await model(v3: false)
        defer { model.signOut() }
        let start = Date()
        model.aurralFeeds.now = { start }
        let page = try await model.chartPage(.worldwide)
        _ = try await model.createChartFlow(page, count: 10)
        #expect(await model.checkChartFlow(page) == .live(.inYourFlows))
        let id = try #require(model.chartFlow(for: .worldwide)?.playlistId)
        await model.refreshDiscover(force: true)
        aurral.setWorldwideChartOffset(3)
        let moved = try await model.chartPage(.worldwide, fresh: true)
        aurral.useAurral3()
        aurral.setBootstrapStatus(404)
        model.aurralFeeds.now = { start.addingTimeInterval(AppModel.chartFlowKeepUpInterval + 60) }
        #expect(await !model.keepChartFlowUp(moved))
        #expect(model.chartFlow(for: .worldwide)?.playlistId == id, "not forgotten")
        #expect(!model.aurralFeeds.chartFlows.wasRemoved(id))
        await #expect(throws: AurralError.aurralChanged) { _ = try await model.resizeChartFlow(moved, count: 10) }
        #expect(model.chartFlow(for: .worldwide)?.playlistId == id, "still not forgotten")
        #expect(aurral.sharedPlaylistSongs(id)?.count == 10, "nothing changed on the server")
        #expect(DiscoverCopy.message(for: AurralError.aurralChanged) == DiscoverCopy.aurralChanged)
    }

    /// R2 + m1: Aurral goes back to 2.13 under Magpie. The first Delete meets 2.13's 404, so `aurralChanged`: its own
    /// words, `removing` cleared, the screens' bootstrap read again. The Delete confirmed under Aurral 3's words is then
    /// refused; Discover offers it again at once, with 2.13's words, and only that sends 2.13's DELETE.
    @Test func delete_aurralChanged_wordsClearedAndRetry() async throws {
        let model = try await withOwnItems(v3: true)
        defer { model.signOut() }
        let confirmed = try #require(model.deletableAurralItem(playlistId: "pl-road-songs"))
        #expect(confirmed.songsStayInLibrary)
        aurral.useAurral213()
        do {
            _ = try await model.deleteAurralItem(playlistId: "pl-road-songs", confirmed: confirmed)
            Issue.record("expected aurralChanged")
        } catch {
            #expect(error as? AurralError == .aurralChanged)
            #expect(AurralDeleteCopy.message(for: error) == "Aurral has changed since Magpie last looked. Nothing was deleted. Try again.")
        }
        #expect(model.discover.removing["shared-road"] == nil, "cleared: Delete can be tried again")
        #expect(model.aurralContract == .v1_213, "the screens read the bootstrap again")
        let shared = { self.aurral.asked.filter { $0 == "DELETE /api/playlists/shared-playlists/shared-road" } }
        await #expect(throws: AurralDeleteRefusal.changed) {
            _ = try await model.deleteAurralItem(playlistId: "pl-road-songs", confirmed: confirmed)
        }
        #expect(shared().isEmpty, "never 2.13's DELETE under Aurral 3's words")
        let again = try #require(model.deletableAurralItem(playlistId: "pl-road-songs"))
        #expect(!again.songsStayInLibrary && AurralDeleteCopy.message(again) == AurralDeleteCopy.message(.playlist))
        _ = try await model.deleteAurralItem(playlistId: "pl-road-songs", confirmed: again)
        #expect(shared().count == 1)
    }

    /// m1 belt and braces: the session already spells for another contract than the screens' bootstrap: nothing sent.
    @Test func delete_sessionContractDiffers_isRefused() async throws {
        let model = try await withOwnItems(v3: true)
        defer { model.signOut() }
        let confirmed = try #require(model.deletableAurralItem(playlistId: "pl-road-songs"))
        aurral.useAurral213()
        _ = try await model.aurralClient?.bootstrap()   // the session learns 2.13; the screens haven't
        let before = aurral.asked.filter { $0.hasPrefix("DELETE") }
        await #expect(throws: AurralDeleteRefusal.changed) {
            _ = try await model.deleteAurralItem(playlistId: "pl-road-songs", confirmed: confirmed)
        }
        #expect(aurral.asked.filter { $0.hasPrefix("DELETE") } == before)
    }
}
