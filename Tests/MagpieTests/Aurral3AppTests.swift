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
    }
}
