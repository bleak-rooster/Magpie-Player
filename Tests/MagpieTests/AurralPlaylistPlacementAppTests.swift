import AurralKit
import CarPlay
@testable import CarPlayUI
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import os
import Testing
@testable import Magpie

/// Round 29 C (owner, 2026-11-23, item 2): "There should be a setting to ensure it is all within Discover or have it as
/// it currently is." Settings › Aurral › Aurral playlists: In Discover (default, Q5) / In Playlists / In Discover and
/// Playlists (`inBoth`), on the
/// phone, in the car and offline (D365–D368). Against the stub Aurral and a small Navidrome (never the owner's).
@MainActor @Suite(.serialized) final class AurralPlaylistPlacementAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "AurralPlaylistPlacementAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "AurralPlaylistPlacementAppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = CountingD1Routing()
    let aurralStore = MemoryAurralStore()
    let lidarrStore = MemoryLidarrStore()
    var aurral: StubAurral { transport.inner.aurral }
    var nav: D1Navidrome { transport.inner.navidrome }

    deinit {
        transport.inner.releaseStatus()
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    static let recording = "0383dadf-2a4e-4d10-a46a-e9e041da8eb3"
    static let server = URL(string: "http://192.168.1.2:4533")!

    func makeModel() -> AppModel {
        AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(),
                 aurralStore: aurralStore, matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                 probeTransport: transport, engine: FakeEngine(), defaults: defaults, systemNowPlaying: false,
                 notifications: false, network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
    }

    /// The user's flow "Discover Weekly" (pl-dw), the user's own Aurral playlist "Summer Spotify" (pl-sp, a Spotify
    /// import), Sam's flow "Sam Mix" (pl-sam), and the owner's own "Road trip" (pl-road).
    func signedIn(aurralSetUp: Bool = true, legacyShowInPlaylists: Bool? = nil) async throws -> AppModel {
        nav.add(.init(id: "a-lullaby", title: "Lullaby", artist: "Low", duration: 251, mbid: Self.recording, library: 2))
        nav.add(.init(id: "a-unknown", title: "Unknown Song", artist: "Nobody", duration: 180, mbid: nil, library: 2))
        nav.add(.init(id: "a-summer", title: "Summer", artist: "Low", duration: 200, mbid: nil, library: 2))
        nav.add(.init(id: "a-sam1", title: "Sam One", artist: "S", duration: 120, mbid: nil, library: 2))
        nav.add(.init(id: "m-ref1", title: "Ref One", artist: "Q", duration: 100, mbid: nil, library: 1))
        nav.setList("pl-dw", "Discover Weekly", ["a-lullaby", "a-unknown", "m-ref1"])
        nav.setList("pl-sp", "Summer Spotify", ["a-summer"])
        nav.setList("pl-sam", "Sam Mix", ["a-sam1"])
        nav.setList("pl-road", "Road trip", ["m-ref1"])
        aurral.addUser(id: 2, username: "sam", password: "sam-pw")
        aurral.setFlows([.init(id: "flow-dw", name: "Discover Weekly"), .init(id: "flow-sam", name: "Sam Mix", ownerUserId: 2)])
        aurral.setJobs([
            .init(flowId: "flow-dw", artistName: "Low", trackName: "Lullaby", trackMbid: Self.recording, durationMs: 251_000),
            .init(flowId: "flow-dw", artistName: "Nobody", trackName: "Unknown Song", durationMs: 180_000),
            .init(flowId: "flow-sam", artistName: "S", trackName: "Sam One", durationMs: 120_000),
        ])
        aurral.addSharedPlaylist(id: "sp-1", name: "Summer Spotify", provider: "spotify-playlist",
                                 songs: [(title: "Summer", artist: "Low", durationMs: 200_000)])
        let model = makeModel()
        try await model.signIn(urls: [Self.server], username: "admin", password: "pw")
        await model.refreshMusicFolders()
        if let legacyShowInPlaylists, let scope = model.navidromeScope {
            defaults.set(legacyShowInPlaylists, forKey: AppModel.showDiscoverInPlaylistsKeyPrefix + scope)
        }
        if aurralSetUp {
            _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
            await model.refreshDiscover(force: true)
        }
        await model.scopeIndexRefresh?.value
        return model
    }

    /// Where each surface lists playlists, by id.
    struct Lists: Equatable {
        var discover: Set<String>, carDiscover: Set<String>, homeFlows: Set<String>
        var all: Set<String>, yours: Set<String>, home: Set<String>, car: Set<String>, pickers: Set<String>
    }

    func lists(_ model: AppModel) async throws -> Lists {
        let library = try await model.libraryPlaylists()
        let car = CarPlayLibraryAdapter(model: model)
        let shelves = try await model.homeShelves(for: [.playlists, .discover])
        func shelf(_ section: HomeSection) -> Set<String> {
            Set((shelves.first { $0.section == section }?.items ?? []).compactMap { item in
                if case .playlist(let p) = item { return p.id }
                return nil
            })
        }
        return Lists(discover: Set(try await model.discoverPlaylists().map(\.id)),
                     carDiscover: Set(try await car.discoverPlaylists().map(\.id)),
                     homeFlows: shelf(.discover),
                     all: Set(model.shownPlaylists(library, .all).map(\.id)),
                     yours: Set(model.shownPlaylists(library, .yours).map(\.id)),
                     home: shelf(.playlists),
                     car: Set(try await car.playlists().map(\.id)),
                     pickers: Set(try await model.editablePlaylists().map(\.id)))
    }

    // MARK: - D365: the choice

    @Test func placement_defaultInDiscover() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(model.aurralPlaylistPlacement == .inDiscover)
        #expect(model.isOwnAurralPlaylist(id: "pl-sp") && !model.isOwnAurralPlaylist(id: "pl-dw")
                && !model.isOwnAurralPlaylist(id: "pl-sam"), "precondition: Summer Spotify is the user's Aurral playlist")
        let l = try await lists(model)
        #expect(l.discover == ["pl-dw", "pl-sp"] && l.carDiscover == l.discover && l.homeFlows == l.discover, "\(l)")
        #expect(l.all == ["pl-road"] && l.yours == ["pl-road"] && l.home == ["pl-road"] && l.car == ["pl-road"], "\(l)")
    }

    @Test func placement_d188OnMigratesToBoth() async throws {
        let model = try await signedIn(legacyShowInPlaylists: true)
        defer { model.signOut() }
        let scope = try #require(model.navidromeScope)
        #expect(model.aurralPlaylistPlacement == .inBoth)
        #expect(defaults.object(forKey: AppModel.showDiscoverInPlaylistsKeyPrefix + scope) == nil, "the old key is removed")
        #expect(defaults.string(forKey: AppModel.aurralPlaylistPlacementKeyPrefix + scope) == "inBoth", "saved per account")
    }

    @Test func placement_d188OffMigratesToDiscover() async throws {
        let model = try await signedIn(legacyShowInPlaylists: false)
        defer { model.signOut() }
        let scope = try #require(model.navidromeScope)
        #expect(model.aurralPlaylistPlacement == .inDiscover)
        #expect(defaults.object(forKey: AppModel.showDiscoverInPlaylistsKeyPrefix + scope) == nil)
    }

    // MARK: - D366: what moves

    @Test func inDiscover_unchanged() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.aurralPlaylistPlacement = .inPlaylists
        model.aurralPlaylistPlacement = .inDiscover
        let l = try await lists(model)
        #expect(l.discover == ["pl-dw", "pl-sp"] && l.all == ["pl-road"] && l.car == ["pl-road"], "\(l)")
        #expect(!l.pickers.contains("pl-sp") && !l.pickers.contains("pl-dw"))
    }

    @Test func inPlaylists_ownPlaylistsInAllAndYours() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.aurralPlaylistPlacement = .inPlaylists
        let l = try await lists(model)
        #expect(l.all == ["pl-road", "pl-sp"] && l.yours == ["pl-road", "pl-sp"], "\(l)")
        #expect(l.home == ["pl-road", "pl-sp"] && l.car == ["pl-road", "pl-sp"], "Home's shelf and the car's: \(l)")
        #expect(!l.discover.contains("pl-sp") && !l.carDiscover.contains("pl-sp") && !l.homeFlows.contains("pl-sp"),
                "it leaves Discover: \(l)")
    }

    @Test func inPlaylists_flowsStayInDiscover() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.aurralPlaylistPlacement = .inPlaylists
        let l = try await lists(model)
        #expect(l.discover == ["pl-dw"] && l.carDiscover == ["pl-dw"] && l.homeFlows == ["pl-dw"], "\(l)")
        for list in [l.all, l.yours, l.home, l.car] { #expect(!list.contains("pl-dw"), "\(l)") }
    }

    @Test func inPlaylists_othersNeverInPlaylists() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.showEveryonesFlows = true
        #expect(model.isOthersDiscoverPlaylist(Playlist(id: "pl-sam", name: "Sam Mix", songCount: 1, duration: 120)), "precondition: Sam's")
        for placement in AurralPlaylistPlacement.allCases {
            model.aurralPlaylistPlacement = placement
            let l = try await lists(model)
            #expect(l.discover.contains("pl-sam"), "\(placement): Discover, with everyone's on")
            for list in [l.all, l.yours, l.home, l.car, l.pickers] { #expect(!list.contains("pl-sam"), "\(placement): \(l)") }
        }
    }

    @Test func inPlaylists_readOnlyInNavidromeMode() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.aurralPlaylistPlacement = .inPlaylists
        let listed = try #require(try await model.libraryPlaylists().first { $0.id == "pl-sp" })
        #expect(!model.canEdit(listed), "read-only (D57)")
        await #expect(throws: PlaylistEditError.self) {
            _ = try await model.ownPlaylist(listed)   // every write checks here first
        }
    }

    @Test func inPlaylists_notInAddToPlaylist() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        for placement in AurralPlaylistPlacement.allCases {
            model.aurralPlaylistPlacement = placement
            let pickers = try await model.editablePlaylists().map(\.id)
            #expect(pickers == ["pl-road"], "\(placement): Add/Save to playlist lists the owner's own only")
        }
    }

    /// Fix round 1 (design H2): In Discover and Playlists is the union: the user's own Aurral playlists in Discover and
    /// everywhere In Playlists puts them; flows in Discover and Playlists › All and the car (D188).
    @Test func inBoth_isTheUnion() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.aurralPlaylistPlacement = .inBoth
        let l = try await lists(model)
        #expect(l.discover == ["pl-dw", "pl-sp"] && l.carDiscover == l.discover && l.homeFlows == l.discover,
                "still under Discover: \(l)")
        #expect(l.all == ["pl-dw", "pl-road", "pl-sp"] && l.car == ["pl-dw", "pl-road", "pl-sp"], "All and the car: \(l)")
        #expect(l.yours == ["pl-road", "pl-sp"] && l.home == ["pl-road", "pl-sp"], "own playlists in Yours and Home's shelf, flows not: \(l)")
        #expect(l.pickers == ["pl-road"])
        #expect(model.showDiscoverInPlaylists, "D188's switch reads as In both")
    }

    /// D185: before Aurral answers on a cold start, the saved rows say which are the user's playlists.
    @Test func beforeAurralAnswers_followsSavedRows() async throws {
        let first = try await signedIn()
        first.aurralPlaylistPlacement = .inPlaylists
        _ = try await first.discoverPlaylists()
        transport.inner.holdStatus()
        let model = makeModel()
        model.resumeSavedSession()
        await model.refreshMusicFolders()
        await model.prewarmDiscoverSnapshot()
        defer { transport.inner.releaseStatus(); model.signOut() }
        #expect(model.aurralPlaylistPlacement == .inPlaylists, "per account, kept")
        #expect(model.isOwnAurralPlaylist(id: "pl-sp"), "from the saved rows")
        #expect(try await model.libraryPlaylists().map(\.id).sorted() == ["pl-road", "pl-sp"])
    }

    // MARK: - D367: offline and the car

    /// Offline (manual), Library › Playlists, Home's Playlists shelf and the car's Playlists follow the choice by the
    /// saved rows; flows stay under Discover.
    @Test func offline_followsPlacement() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.updatePreferences { $0.downloads.preDownload = 0 }
        _ = try await model.discoverPlaylists()
        for id in ["pl-dw", "pl-sp"] {
            _ = try await model.openDiscoverPage(playlistId: id, fresh: false, waitForRead: false) { _ in }
        }
        let songs = [Song(id: "a-unknown", title: "Unknown Song", artist: "Nobody", album: "A", duration: 180),
                     Song(id: "a-summer", title: "Summer", artist: "Low", album: "A", duration: 200)]
        model.download(songs, reason: .song)
        await model.downloads!.settled()
        model.updatePreferences { $0.downloads.offlineMode = .on }
        #expect(model.isOffline)
        let car = CarPlayLibraryAdapter(model: model)
        func offline() async -> (playlists: Set<String>, yours: Set<String>, home: Set<String>, car: Set<String>,
                                 discover: Set<String>, carDiscover: Set<String>) {
            let phone = await OfflineLists.playlists(model)
            let shelves = (try? await model.homeShelves(for: [.playlists])) ?? []
            let home = (shelves.first?.items ?? []).compactMap { item -> String? in
                if case .playlist(let p) = item { return p.id }
                return nil
            }
            return (Set(phone.map(\.id)), Set(model.shownPlaylists(phone, .yours).map(\.id)), Set(home),
                    Set((try? await car.playlists())?.map(\.id) ?? []),
                    Set(await model.offlineDiscoverFlows().map(\.id)), Set((try? await car.discoverPlaylists())?.map(\.id) ?? []))
        }
        var o = await offline()
        #expect(o.discover == ["pl-dw", "pl-sp"] && o.carDiscover == o.discover && o.playlists.isEmpty && o.car.isEmpty,
                "In Discover: \(o)")
        model.aurralPlaylistPlacement = .inPlaylists
        o = await offline()
        #expect(o.discover == ["pl-dw"] && o.carDiscover == ["pl-dw"], "In Playlists: flows stay: \(o)")
        #expect(o.playlists == ["pl-sp"] && o.yours == ["pl-sp"] && o.home == ["pl-sp"] && o.car == ["pl-sp"],
                "In Playlists: \(o)")
        model.aurralPlaylistPlacement = .inBoth
        o = await offline()
        #expect(o.discover == ["pl-dw", "pl-sp"] && o.playlists == ["pl-dw", "pl-sp"] && o.car == ["pl-dw", "pl-sp"],
                "In both: \(o)")
        #expect(o.yours == ["pl-sp"] && o.home == ["pl-sp"], "In both: own playlists in Yours and Home's shelf: \(o)")
        var outcome: PlaylistView.Outcome?
        await PlaylistView.load(model, playlistId: "pl-sp", fromPhone: false) { outcome = $0 }
        guard case .shown(let shown)? = outcome else { Issue.record("the Aurral playlist didn't open offline"); return }
        #expect(shown.songs.map(\.id) == ["a-summer"], "it opens from the phone wherever it is listed")
    }

    @Test func car_followsPlacement() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let car = CarPlayLibraryAdapter(model: model)
        #expect(car.aurralPlaylistPlacement == .inDiscover)
        model.aurralPlaylistPlacement = .inPlaylists
        #expect(car.aurralPlaylistPlacement == .inPlaylists)
        #expect(Set(try await car.discoverPlaylists().map(\.id)) == ["pl-dw"], "the car's Discover lists flows only")
        #expect(Set(try await car.playlists().map(\.id)) == ["pl-road", "pl-sp"])
        let before = CPLayout(home: [], library: [], offline: false, aurralPlaylistPlacement: .inDiscover)
        var after = before
        after.aurralPlaylistPlacement = .inPlaylists
        let change = CPLayoutChange(from: before, to: after)
        #expect(!change.rebuildsTabs && change.refreshesPlaylists, "fix round 1 (design M3): followed in place, never rebuilt")
        #expect(!CPLayoutChange(from: before, to: before).refreshesPlaylists)
    }

    /// Fix round 1 (design M3, D368): with the car's tabs showing, a switch keeps the tab bar (no list is thrown to the
    /// top): the Playlists tab is marked to read again when next chosen and Home reloads.
    @Test func car_switchRefreshesInPlaceWithoutRebuildingTabs() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let interface = FakeCarInterface()
        let controller = CarPlayController(interfaceController: interface, library: CarPlayLibraryAdapter(model: model),
                                           player: model.player)
        defer { controller.disconnect() }
        controller.setAvailability(.ready(account: "a"))
        #expect(await eventually { controller.tabBar != nil && controller.thirdRoot?.isPlaceholder == false },
                "the tabs show, the Playlists tab read")
        let tabs = try #require(controller.tabBar)
        model.aurralPlaylistPlacement = .inPlaylists
        #expect(await eventually { controller.thirdRoot?.isPlaceholder == true }, "Playlists reads again when next chosen")
        #expect(controller.tabBar === tabs, "the tab bar isn't built again")
    }

    /// D300's Flows with your playlists adds flows to the car's Playlists, whatever the choice; never twice.
    @Test func car_d300Independent() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.updatePreferences { $0.carPlay.flowsWithPlaylists = true }
        let car = CarPlayLibraryAdapter(model: model)
        for placement in AurralPlaylistPlacement.allCases {
            model.aurralPlaylistPlacement = placement
            let ids = try await car.playlists().map(\.id)
            #expect(Set(ids) == ["pl-dw", "pl-road", "pl-sp"] && ids.count == 3, "\(placement): \(ids)")
        }
    }

    // MARK: - D368: switching

    @Test func switch_relistsWithoutSending() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        _ = try await lists(model)
        let playlists = model.libraryEdits.playlistsRevision, everyone = model.discover.everyoneRevision
        let sent = transport.count
        model.aurralPlaylistPlacement = .inPlaylists
        #expect(transport.count == sent, "nothing is sent")
        #expect(model.libraryEdits.playlistsRevision > playlists && model.discover.everyoneRevision > everyone,
                "Library › Playlists and Library › Discover list again")
        model.aurralPlaylistPlacement = .inPlaylists
        #expect(transport.count == sent)
    }

    /// Review M1: Home's slot is told, so its Playlists and Your flows shelves read again.
    @Test func switch_tellsHomesShelves() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        var reads: [[HomeSection]] = []
        let feed = HomeFeed(cache: nil, read: { sections in
            reads.append(sections)
            return AppModel.HomeRead(shelves: [], failed: [])
        }, sleep: { _ in })
        model.homeFeedSlot = feed
        await feed.show(HomeLoad.Key.make(sections: [.discover, .playlists], offline: false, onPhone: nil, genres: .defaultValue))
        let before = reads.count
        model.aurralPlaylistPlacement = .inBoth
        #expect(await eventually { reads.count > before }, "Home reads again")
        #expect(Set(reads.dropFirst(before).flatMap { $0 }).isSuperset(of: [.discover, .playlists]), "\(reads)")
    }

    /// Fix round 1 (design H1): offline, the choice can still change, and offline Library › Playlists and Library ›
    /// Discover list again by it.
    @Test func offline_switchRelistsPlaylistsAndDiscover() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.updatePreferences { $0.downloads.preDownload = 0 }
        _ = try await model.discoverPlaylists()
        _ = try await model.openDiscoverPage(playlistId: "pl-sp", fresh: false, waitForRead: false) { _ in }
        model.download([Song(id: "a-summer", title: "Summer", artist: "Low", album: "A", duration: 200)], reason: .song)
        await model.downloads!.settled()
        model.updatePreferences { $0.downloads.offlineMode = .on }
        #expect(model.isOffline)
        #expect(await OfflineLists.playlists(model).isEmpty)
        #expect(await DiscoverListView.offlineFlows(model).map(\.id) == ["pl-sp"])
        let revision = model.libraryEdits.playlistsRevision, everyone = model.discover.everyoneRevision
        model.aurralPlaylistPlacement = .inPlaylists
        #expect(model.libraryEdits.playlistsRevision > revision && model.discover.everyoneRevision > everyone, "re-listed")
        #expect(await OfflineLists.playlists(model).map(\.id) == ["pl-sp"])
        #expect(await DiscoverListView.offlineFlows(model).isEmpty)
    }

    @Test func leftoverLineShownOnlyWithCount() {
        #expect(AurralSettingsView.placementFooter(.inDiscover, oldCopies: 0) == "Flows and Aurral playlists live in Discover.")
        #expect(AurralSettingsView.placementFooter(.inPlaylists, oldCopies: 3).hasSuffix(
            "3 old copies of your flows are still on your Navidrome server. Magpie hides them; you can delete them in Navidrome."))
    }

    // MARK: - Setups

    /// Navidrome alone and + Lidarr: nothing is Aurral's, every playlist is a playlist whatever is saved; + Aurral and
    /// all: the choice applies.
    @Test(arguments: [false, true]) func fourSetups_placement(_ lidarr: Bool) async throws {
        if lidarr { try lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")) }
        let alone = try await signedIn(aurralSetUp: false)
        alone.aurralPlaylistPlacement = .inPlaylists
        var l = try await lists(alone)
        #expect(l.discover.isEmpty && l.all == ["pl-dw", "pl-road", "pl-sam", "pl-sp"], "no Aurral: \(l)")
        #expect(!alone.isOwnAurralPlaylist(id: "pl-sp"))
        _ = try await alone.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        await alone.refreshDiscover(force: true)
        defer { alone.signOut() }
        l = try await lists(alone)
        #expect(l.discover == ["pl-dw"] && l.all == ["pl-road", "pl-sp"], "with Aurral: \(l)")
    }
}

/// Round 29 C: `D1Routing`, counting every request sent (D368: switching sends nothing).
final class CountingD1Routing: HTTPTransport, @unchecked Sendable {
    let inner = D1Routing()
    private let sent = OSAllocatedUnfairLock(initialState: 0)
    var count: Int { sent.withLock { $0 } }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        sent.withLock { $0 += 1 }
        return try await inner.send(request)
    }
}
