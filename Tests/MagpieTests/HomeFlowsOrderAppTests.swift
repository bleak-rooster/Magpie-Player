import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import CarPlayUI
@testable import Magpie

/// Round 27 H (owner, 2026-11-14): "On the home screen of the app, there should be a switch in settings to present your
/// flows alphabetically or based on last played. You should also be able to choose if it presents all flows/playlists
/// regardless of user or just yours. If it includes other people's ones, then their username should be on it
/// somewhere." (D297–D299; Q3: one shared "everyone's" choice.) Against the stub Aurral and a mock Navidrome.
@MainActor @Suite(.serialized) final class HomeFlowsOrderAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "HomeFlowsOrderAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "HomeFlowsOrderAppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let gate = HeldAurral()   // counts each path's requests (CarPlayFlowsAppTests.swift)
    var transport: AurralRouting { gate.inner }
    let nav = DiscoverNavidrome()
    let aurralStore = MemoryAurralStore()
    var aurral: StubAurral { transport.aurral }

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeModel() -> AppModel {
        AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(), aurralStore: aurralStore,
                 matchIndexDirectory: nil, dataDirectory: tmp, transport: gate, probeTransport: gate,
                 engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false,
                 network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
    }

    /// Signed in to the small Navidrome; with `aurral`, Aurral 2.13 too: the user's "Discover Weekly" (pl-dw) and
    /// "Trending Mix" (pl-empty), and Sam's "Late Night" (pl-sam, "sam - Late Night").
    /// `extraFlows` more of the user's flows, "Mix 00", "Mix 01", … (pl-x00, …), each holding one song (fix round 2).
    private func signedIn(aurral connects: Bool = true, extraFlows: Int = 0) async throws -> AppModel {
        let extras = (0..<extraFlows).map { String(format: "%02d", $0) }
        for n in extras { nav.lists["pl-x\(n)"] = ("Mix \(n)", ["a-words"]) }
        nav.lists["pl-sam"] = ("sam - Late Night", ["a-old"])
        nav.lists["pl-empty"] = ("Trending Mix", ["a-words"])
        nav.lists["pl-mine"] = nil   // no same-named playlist of the owner's: Discover Weekly is plainly the user's flow
        nav.install(on: transport.navidrome)
        aurral.useAurral213()
        aurral.addUser(id: 2, username: "sam", password: "sam-pw")
        aurral.setFlows([.init(id: "flow-dw", name: "Discover Weekly"), .init(id: "flow-tm", name: "Trending Mix"),
                         .init(id: "flow-sam", name: "Late Night", ownerUserId: 2)]
                        + extras.map { .init(id: "flow-x\($0)", name: "Mix \($0)") })
        aurral.setJobs(extras.map { .init(flowId: "flow-x\($0)", artistName: "Low", trackName: "Words", durationMs: 200_000) } + [.init(flowId: "flow-dw", artistName: "Low", trackName: "Lullaby", durationMs: 251_000),
                        .init(flowId: "flow-dw", artistName: "Low", trackName: "Words", status: "failed"),
                        .init(flowId: "flow-dw", artistName: "Nobody", trackName: "Unknown Song", durationMs: 180_000,
                              status: "saved"),
                        .init(flowId: "flow-dw", artistName: "Low", trackName: "Halo"),
                        .init(flowId: "flow-tm", artistName: "Low", trackName: "Words", durationMs: 200_000),
                        .init(flowId: "flow-sam", artistName: "Low", trackName: "Old", durationMs: 300_000)])
        let model = makeModel()
        try await model.signIn(urls: [URL(string: "http://192.168.1.2:4533")!], username: "admin", password: "pw")
        await model.refreshMusicFolders()
        if connects {
            _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
            await model.refreshDiscover(force: true)
        }
        return model
    }

    /// The Discover playlists on Home's Your flows shelf, in its order.
    private func homeFlows(_ model: AppModel) async throws -> [String] {
        let shelf = try await model.homeShelves(for: [.discover]).first { $0.section == .discover }
        return (shelf?.items ?? []).compactMap { item in if case .playlist(let p) = item { p.id } else { nil } }
    }

    private func playlist(_ id: String, _ model: AppModel) async throws -> Playlist {
        try #require(try await model.request { try await $0.playlists() }.first { $0.id == id })
    }

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - D297: plays recorded

    /// A flow's page (Play, Shuffle, a row) notes the play for the quick grid (`noteRecentlyPlayed`); a Discover
    /// playlist is now also recorded as a flow play. A playlist that isn't a flow is not.
    @Test func flowPlays_recordedFromPage() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(model.flowPlays.isEmpty)
        model.noteRecentlyPlayed(.playlist(try await playlist("pl-empty", model)))
        #expect(model.flowPlays.keys.sorted() == ["pl-empty"])
        model.noteRecentlyPlayed(.playlist(try await playlist("pl-road", model)))
        #expect(model.flowPlays["pl-road"] == nil, "the owner's own playlist isn't a flow")
        model.noteRecentlyPlayed(.album(Album(id: "al-1", name: "A", artist: "Q", songCount: 1, duration: 1)))
        #expect(model.flowPlays.count == 1)
    }

    /// The quick grid's long-press Play and Shuffle note the play through the same hook.
    @Test func flowPlays_recordedFromHomeTile() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let tile = RecentPlay(kind: .playlist, itemId: "pl-dw", title: "Discover Weekly", playedAt: nil)
        model.noteRecentlyPlayed(tile)
        #expect(model.flowPlays["pl-dw"] != nil)
    }

    /// At most 300 plays a account, the oldest dropped; saved in the Home folder (no backup); gone at sign-out.
    @Test func flowPlays_boundedAndRemovedAtSignOut() async throws {
        var plays: [String: Date] = [:]
        for i in 0..<320 { plays = FlowPlays.noting("p\(i)", at: t0.addingTimeInterval(Double(i)), in: plays) }
        #expect(plays.count == FlowPlays.limit && FlowPlays.limit == 300)
        #expect(plays["p0"] == nil && plays["p19"] == nil && plays["p20"] != nil && plays["p319"] != nil)
        let again = FlowPlays.noting("p20", at: t0.addingTimeInterval(1_000), in: plays)
        #expect(again.count == 300 && again["p20"] == t0.addingTimeInterval(1_000), "a replay moves it, nothing dropped")

        let model = try await signedIn()
        let scope = try #require(model.navidromeScope)
        model.noteFlowPlayed(playlistId: "pl-dw", at: t0)
        let file = FlowPlaysStore(root: tmp, scope: scope)
        #expect(file.url.deletingLastPathComponent() == HomeShelfCache.directory(root: tmp))
        #expect(file.load() == ["pl-dw": t0], "saved at once")
        #expect(try file.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        model.signOut()
        #expect(!FileManager.default.fileExists(atPath: file.url.path), "removed at sign-out")
        #expect(model.flowPlays.isEmpty)
        // One over the limit is cut to it; a file someone else wrote, too big (fix round 1, M5) or not plays, reads as
        // nothing.
        file.save(Dictionary(uniqueKeysWithValues: (0..<400).map { ("x\($0)", t0.addingTimeInterval(Double($0))) }))
        #expect(file.load().count == 300 && file.load()["x399"] != nil && file.load()["x0"] == nil)
        let huge = Data(repeating: UInt8(ascii: " "), count: HomeShelfCache.maxBytes + 1)
        try huge.write(to: file.url)
        #expect(file.load().isEmpty, "over \(HomeShelfCache.maxBytes) bytes: not read")
        try Data("[1,2,3]".utf8).write(to: file.url)
        #expect(file.load().isEmpty, "not a plays file")
    }

    // MARK: - D298: Your flows on Home

    @Test func phoneHome_lastPlayedDefault() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(model.preferences.layout.homeFlowsOrder == .lastPlayed)
        #expect(try await homeFlows(model) == ["pl-dw", "pl-empty"], "nothing played yet: A to Z")
        model.noteFlowPlayed(playlistId: "pl-empty", at: t0)
        #expect(try await homeFlows(model) == ["pl-empty", "pl-dw"], "the one played lately first")
        model.noteFlowPlayed(playlistId: "pl-dw", at: t0.addingTimeInterval(5))
        #expect(try await homeFlows(model) == ["pl-dw", "pl-empty"])
    }

    /// Fix round 1 (M3, design L2): a play doesn't read Discover again or move Your flows while Home is on screen; the
    /// shelf already loaded takes the new order the next time Home shows.
    @Test func phoneHome_playReordersWhenHomeNextShows() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let key = HomeLoad.Key.make(sections: [.discover], offline: false, onPhone: nil, genres: .defaultValue)
        await model.homeFeed.show(key)
        func shown() -> [String] {
            (model.homeFeed.load?.found[.discover]?.items ?? []).compactMap { if case .playlist(let p) = $0 { p.id } else { nil } }
        }
        #expect(shown() == ["pl-dw", "pl-empty"])
        let reads = (gate.hits("getPlaylists"), gate.hits("/api/"))
        model.noteFlowPlayed(playlistId: "pl-empty", at: t0)
        #expect(!model.homeFeed.isReading, "no read of Your flows started")
        #expect(shown() == ["pl-dw", "pl-empty"], "nothing moves under the owner's eyes")
        #expect(gate.hits("getPlaylists") == reads.0 && gate.hits("/api/") == reads.1, "nothing read again")
        await model.homeFeed.show(key)
        #expect(shown() == ["pl-empty", "pl-dw"], "Home shows again: the flow played lately first")
        #expect(AppModel.reordered([.playlist(Playlist(id: "b", name: "B", songCount: 1, duration: 1)),
                                    .playlist(Playlist(id: "a", name: "A", songCount: 1, duration: 1))],
                                   .alphabetical, lastPlayed: [:]).map(\.id) == ["playlist-a", "playlist-b"])
    }

    /// Fix round 2 (R1): a flow played from past the loaded shelf (Your flows holds the first `homeShelfSize`) can't be
    /// brought in by a new order: the shelf is read again the next time Home shows, and the flow comes first.
    @Test func phoneHome_playPastTheShelfReadsAgainWhenHomeNextShows() async throws {
        let model = try await signedIn(extraFlows: AppModel.homeShelfSize + 2)
        defer { model.signOut() }
        let all = try await model.discoverPlaylists().map(\.id)
        #expect(all.count > AppModel.homeShelfSize, "more flows than the shelf holds: \(all.count)")
        let key = HomeLoad.Key.make(sections: [.discover], offline: false, onPhone: nil, genres: .defaultValue)
        await model.homeFeed.show(key)
        func shown() -> [String] {
            (model.homeFeed.load?.found[.discover]?.items ?? []).compactMap { if case .playlist(let p) = $0 { p.id } else { nil } }
        }
        let before = shown()
        #expect(before.count == AppModel.homeShelfSize)
        let past = try #require(all.first { !before.contains($0) }, "a flow past the shelf")
        model.noteFlowPlayed(playlistId: past, at: t0)
        #expect(!model.homeFeed.isReading && shown() == before, "nothing moves under the owner's eyes")
        await model.homeFeed.show(key)
        #expect(shown().first == past, "Home shows again: the flow played lately first, read in: \(shown().prefix(3))")
        #expect(shown().count == AppModel.homeShelfSize)
    }

    @Test func phoneHome_alphabetical() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.showEveryonesFlows = true
        model.noteFlowPlayed(playlistId: "pl-empty", at: t0)
        model.setHomeFlowsOrder(.alphabetical)
        #expect(model.preferences.layout.homeFlowsOrder == .alphabetical)
        #expect(try await homeFlows(model) == ["pl-dw", "pl-sam", "pl-empty"], "Discover Weekly, sam - Late Night, Trending Mix")
        model.setHomeFlowsOrder(.lastPlayed)
        #expect(try await homeFlows(model) == ["pl-empty", "pl-dw", "pl-sam"])
    }

    /// Library › Discover keeps the server's order (D187), whatever Home's order and plays.
    @Test func libraryDiscoverKeepsServerOrder() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.showEveryonesFlows = true
        let before = try await model.discoverPlaylists().map(\.id)
        model.noteFlowPlayed(playlistId: "pl-sam", at: t0)
        model.setHomeFlowsOrder(.alphabetical)
        #expect(try await model.discoverPlaylists().map(\.id) == before)
        #expect(before == ["pl-dw", "pl-empty", "pl-sam"])
    }

    // MARK: - Round 30 D: Random, and the car follows the setting (D414)

    /// The car's Discover home shelf: its playlist ids, in order.
    private func carFlows(_ model: AppModel) async throws -> [String] {
        let shelves = try await CarPlayLibraryAdapter(model: model).homeShelves([.discover], size: CarPlayRows.homeShelfMaxSize)
        return (shelves.first?.items ?? []).compactMap { item in if case .playlist(let p) = item { p.id } else { nil } }
    }

    /// Round 30 D (owner item 5, Q6): the car's Home follows Settings › Home & Library › Order, Random included, in the
    /// phone's very order (one seed). Before round 30 it was always by last played (D297).
    @Test func carFollowsTheSetting() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.showEveryonesFlows = true
        model.noteFlowPlayed(playlistId: "pl-empty", at: t0)
        #expect(try await carFlows(model) == ["pl-empty", "pl-dw", "pl-sam"], "Last played, the default")
        model.setHomeFlowsOrder(.alphabetical)
        #expect(try await carFlows(model) == ["pl-dw", "pl-sam", "pl-empty"], "A to Z, as on the phone")
        model.makeFlowsShuffleSeed = { 7 }
        model.setHomeFlowsOrder(.random)
        #expect(model.flowsShuffleSeed == 7, "choosing Random deals a new order")
        let all = try await model.discoverPlaylists()
        let dealt = HomeFlowsOrder.random.sorted(all, lastPlayed: [:], seed: 7).map(\.id)
        #expect(try await carFlows(model) == dealt)
        #expect(try await homeFlows(model) == dealt, "the phone's Home and the car's in one order")
        model.noteFlowPlayed(playlistId: "pl-sam", at: t0.addingTimeInterval(9))
        #expect(try await carFlows(model) == dealt, "a play doesn't move a random order")
        model.setHomeFlowsOrder(.lastPlayed)
        #expect(try await carFlows(model) == ["pl-sam", "pl-empty", "pl-dw"])
    }

    /// Q6: a new random order when Home is pulled down (and each launch: a new model deals its own); showing Home again
    /// keeps the order. With the other orders, a pull keeps the seed.
    @Test func pullToRefreshReshuffles() async throws {
        let model = try await signedIn(extraFlows: 6)
        defer { model.signOut() }
        var next: UInt64 = 10
        model.makeFlowsShuffleSeed = { next += 1; return next }
        model.setHomeFlowsOrder(.random)
        #expect(model.flowsShuffleSeed == 11)
        let all = try await model.discoverPlaylists()
        let key = HomeLoad.Key.make(sections: [.discover], offline: false, onPhone: nil, genres: .defaultValue)
        func shown() -> [String] {
            (model.homeFeed.load?.found[.discover]?.items ?? []).compactMap { if case .playlist(let p) = $0 { p.id } else { nil } }
        }
        func dealt(_ seed: UInt64) -> [String] {
            Array(HomeFlowsOrder.random.sorted(all, lastPlayed: [:], seed: seed).map(\.id).prefix(AppModel.homeShelfSize))
        }
        await model.homeFeed.show(key)
        #expect(shown() == dealt(11))
        await model.homeFeed.show(key)
        #expect(shown() == dealt(11), "Home showing again keeps the order")
        model.reshuffleHomeFlows()
        #expect(model.flowsShuffleSeed == 12)
        await model.homeFeed.refresh(key)
        #expect(shown() == dealt(12) && dealt(12) != dealt(11), "pulled down: a new order")
        #expect(try await carFlows(model) == Array(HomeFlowsOrder.random.sorted(all, lastPlayed: [:], seed: 12).map(\.id)
            .prefix(CarPlayRows.homeShelfMaxSize)), "the car takes the new order too")
        model.setHomeFlowsOrder(.alphabetical)
        model.reshuffleHomeFlows()
        #expect(model.flowsShuffleSeed == 12, "only Random deals again")
    }

    // MARK: - D299: whose flow, on Home

    @Test func homeTile_captionOnlyForOthersWithEveryoneOn() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(model.homeFlowCaption(playlistId: "pl-sam") == nil, "everyone's off: never listed, never named")
        model.showEveryonesFlows = true
        #expect(model.homeFlowCaption(playlistId: "pl-sam") == "sam")
        #expect(model.homeFlowCaption(playlistId: "pl-dw") == nil, "your own")
        #expect(model.homeFlowCaption(playlistId: "pl-road") == nil, "not a flow")
        #expect(PlaylistTile.accessibilityLabel(name: "Late Night", subtitle: "Playlist \u{00B7} 1 song", owner: "sam")
                == "Late Night, made by sam, Playlist \u{00B7} 1 song", "the tile is one VoiceOver element")
        #expect(PlaylistTile.accessibilityLabel(name: "Road trip", subtitle: "Playlist \u{00B7} 4 songs", owner: nil)
                == "Road trip, Playlist \u{00B7} 4 songs", "as before")
    }

    // MARK: - Settings › Home & Library (D296, D298; Q3)

    @Test func settingsSectionHiddenWithoutAurral() async throws {
        let alone = try await signedIn(aurral: false)
        #expect(!HomeAndLibraryView.showsFlowsSection(alone))
        alone.signOut()
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(HomeAndLibraryView.showsFlowsSection(model))
        #expect(HomeFlowsCopy.section == "Your flows on Home")
        #expect(HomeFlowsCopy.order == "Order")
        // Round 30 D (D414, plan §5.5): Random joins, and every choice says the car's Home follows it.
        #expect(HomeFlowsOrder.allCases.map(HomeFlowsCopy.title) == ["Last played", "A to Z", "Random"])
        #expect(HomeFlowsCopy.footer(.lastPlayed) == "Flows you\u{2019}ve played lately come first; the rest follow A to Z."
                + " The car\u{2019}s Home uses this order too.")
        #expect(HomeFlowsCopy.footer(.alphabetical) == "The car\u{2019}s Home uses this order too.")
        #expect(HomeFlowsCopy.footer(.random) == "A new order each time Magpie opens, or when you pull down on Home."
                + " The car\u{2019}s Home uses this order too.")
        #expect(HomeFlowsCopy.everyoneFooter == EveryonesFlowsCopy.footer + " This also applies to Discover and the car.")
        #expect(EveryonesFlowsCopy.toggle == "Show everyone\u{2019}s flows and playlists", "D190's, unchanged (Q3)")
    }

    /// Navidrome alone (and with Lidarr: nothing here reads Lidarr): album covers only, no flows section, no flows on
    /// Home. With Aurral (alone or with Lidarr): all of it.
    @Test func fourSetups() async throws {
        let alone = try await signedIn(aurral: false)
        #expect(AlbumGrid.columnCount(width: 335, accessibility: false, size: .small) == 3)
        #expect(!HomeAndLibraryView.showsFlowsSection(alone))
        #expect(!alone.homeSections.contains(.discover))
        #expect(!CarPlaySettingsView.showsFlowsWithPlaylists(alone))
        #expect(try await homeFlows(alone).isEmpty)
        alone.noteFlowPlayed(playlistId: "pl-dw", at: t0)
        #expect(alone.flowPlays.isEmpty, "not a flow without Aurral")
        alone.signOut()
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(HomeAndLibraryView.showsFlowsSection(model) && CarPlaySettingsView.showsFlowsWithPlaylists(model))
        #expect(try await !homeFlows(model).isEmpty)
    }
}
