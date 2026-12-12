import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 37 A (owner, 2026-12-13): "1. anything coming from aurral seems to have issues. Old and deleted aurral
/// playlists/flows are still visible and can be clicked. It should match aurral for that user and not persist old
/// playlists/flows. 2. In the home screen, even deleted playlists are visible but show an error when clicked. Make sure
/// these are updated and shown only if they exist. 3. Aurral playlists/flows should be able to be deleted with the swipe
/// options." (D570–D579). Against the stub Aurral 2.13 and a mock Navidrome, never the owner's.
@MainActor @Suite(.serialized) final class R37AStaleAurralTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "R37AStaleAurralTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "R37AStaleAurralTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = AurralRouting()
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
                 matchIndexDirectory: nil, dataDirectory: tmp, transport: transport, probeTransport: transport,
                 engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false,
                 network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
    }

    /// Signed in to the small Navidrome and Aurral 2.13 (the stub's user, an Aurral admin): the user's flow "Discover
    /// Weekly" (its playlist pl-dw) and the user's Aurral playlist "Road Songs" (pl-road-songs). pl-road ("Road trip")
    /// is an ordinary playlist.
    private func signedIn(flows: [StubAurral.Flow] = [.init(id: "flow-dw", name: "Discover Weekly")]) async throws -> AppModel {
        nav.lists["pl-road-songs"] = ("Road Songs", ["a-words"])
        nav.install(on: transport.navidrome)
        aurral.useAurral213()
        aurral.setFlows(flows)
        aurral.setJobs([   // R24C's: the flow's songs prove pl-dw its own (D203 step 3)
            .init(flowId: "flow-dw", artistName: "Low", trackName: "Lullaby", durationMs: 251_000),
            .init(flowId: "flow-dw", artistName: "Low", trackName: "Words", status: "blocked"),
            .init(flowId: "flow-dw", artistName: "Nobody", trackName: "Unknown Song", durationMs: 180_000, status: "failed"),
        ])
        aurral.addSharedPlaylist(id: "shared-road", name: "Road Songs", provider: nil,
                                 songs: [(title: "Words", artist: "Low", durationMs: 200_000)])
        let model = makeModel()
        try await model.signIn(urls: [URL(string: "http://192.168.1.2:4533")!], username: "admin", password: "pw")
        await model.refreshMusicFolders()
        _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        await model.refreshDiscover(force: true)
        return model
    }

    private func discoverIds(_ model: AppModel) async throws -> Set<String> {
        Set(try await model.discoverPlaylists().map(\.id))
    }

    private func rowIds(_ model: AppModel) async throws -> [String] {
        try await model.discoverRows().map(\.id)
    }

    private func homeDiscover(_ model: AppModel) async throws -> [String] {
        try await model.homeShelves(for: [.discover]).first?.items.map(\.id) ?? []
    }

    // MARK: - 1. What Aurral no longer lists leaves everything (D570, D571)

    /// The owner deletes "Discover Weekly" in Aurral; Navidrome still lists its playlist (Aurral 3 leaves its imported
    /// copy; 2.13 may not have removed it yet). The next read takes it out of Discover (Library › Discover, Home's Your
    /// flows), Quick access, the flow plays, the saved claims and the saved rows, and it never comes back into Playlists.
    @Test func aFlowDeletedInAurralLeavesEverywhereAtTheNextRead() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(try await discoverIds(model).contains("pl-dw"), "precondition: Discover Weekly is in Discover")
        let dw = Playlist(id: "pl-dw", name: "Discover Weekly", songCount: 4, duration: 0)
        model.homeFeed.notePlayed(.playlist(dw))
        model.noteFlowPlayed(playlistId: "pl-dw")
        #expect(model.homeFeed.recentPlays.contains { $0.itemId == "pl-dw" }, "precondition: in Quick access")

        aurral.setFlows([])   // deleted in Aurral; pl-dw is still on the server
        await model.refreshDiscover(force: true)

        #expect(!(try await discoverIds(model)).contains("pl-dw"), "Library › Discover and the car's Discover")
        #expect(!(try await rowIds(model)).contains { $0 == "playlist:pl-dw" || $0 == "item:flow-dw" })
        #expect(!(try await homeDiscover(model)).contains("playlist-pl-dw"), "Home's Your flows")
        #expect(!model.homeFeed.recentPlays.contains { $0.itemId == "pl-dw" }, "Quick access")
        #expect(model.flowPlays["pl-dw"] == nil, "the flow plays")
        let scope = try #require(model.navidromeScope)
        #expect(model.savedDiscoverClaims(scope: scope)?["flow-dw"] == nil, "the saved claim")
        #expect(model.discoverFlow(playlistId: "pl-dw") == nil, "no Refresh Flow for a flow Aurral doesn't list")
        #expect(model.leavesOutOfPlaylists(dw), "still kept out of Playlists while the server lists it")
        #expect(try await discoverIds(model).contains("pl-road-songs"), "the rest of Discover stays")

        // The next launch, before Aurral answers: the saved rows don't bring it back.
        let relaunched = makeModel()
        let saved = relaunched.discoverRowsNow()?.map(\.id) ?? []
        #expect(!saved.contains("playlist:pl-dw"), "\(saved)")
    }

    /// Every one of the user's items deleted in Aurral (the status lists nothing for the known user): nothing of theirs
    /// is left in Discover, and the saved claims go. Before round 37 a status listing nothing changed nothing.
    @Test func everythingDeletedInAurralLeavesNothingBehind() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(!(try await discoverIds(model)).isEmpty, "precondition")
        aurral.setFlows([])
        aurral.removeSharedPlaylist(id: "shared-road")
        await model.refreshDiscover(force: true)
        #expect(try await discoverIds(model).isEmpty)
        #expect(try await rowIds(model).isEmpty)
        let scope = try #require(model.navidromeScope)
        #expect((model.savedDiscoverClaims(scope: scope) ?? [:]).isEmpty)
    }

    /// A read that fails after Aurral said an item was gone never brings it back: what was hidden stays hidden.
    @Test func aFailedReadNeverShowsADeletedItemAsCurrent() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        aurral.setFlows([])
        await model.refreshDiscover(force: true)
        aurral.setStatusFailure(500)
        await model.refreshDiscover(force: true)
        #expect(!(try await discoverIds(model)).contains("pl-dw"))
    }

    // MARK: - 2. Playlists deleted elsewhere (D572, D573)

    /// A playlist deleted elsewhere (another app, the web) leaves Home's Playlists shelf and Quick access at Home's next
    /// read, and is never shown again from the saved shelves.
    @Test func aPlaylistDeletedElsewhereLeavesHomeAndQuickAccess() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let road = Playlist(id: "pl-road", name: "Road trip", songCount: 4, duration: 0)
        model.homeFeed.notePlayed(.playlist(road))
        #expect(try await model.homeShelves(for: [.playlists]).first?.items.map(\.id).contains("playlist-pl-road") == true)
        await model.refreshDiscover(force: true)   // fix round 1 (I4): no Discover read races the deletion
        nav.delete("pl-road")   // deleted elsewhere
        #expect(!model.isOffline)
        let shelves = try await model.homeShelves(for: [.playlists, .quickAccess])
        let shelf = shelves.first { $0.section == .playlists }?.items.map(\.id) ?? []
        #expect(!shelf.contains("playlist-pl-road"), "\(shelf)")
        #expect(!model.homeFeed.recentPlays.contains { $0.itemId == "pl-road" }, "Quick access")
    }

    /// Opening a playlist the music server says isn't there (deleted a moment ago) never shows a raw error: the page
    /// says it's gone, and it leaves Quick access, the flow plays and the lists at once.
    @Test func openingAGonePlaylistSaysSoAndRemovesIt() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let road = Playlist(id: "pl-road", name: "Road trip", songCount: 4, duration: 0)
        model.homeFeed.notePlayed(.playlist(road))
        nav.delete("pl-road", notFound: true)
        let revision = model.libraryEdits.playlistsRevision
        var outcome: PlaylistView.Outcome?
        await PlaylistView.load(model, playlistId: "pl-road", fromPhone: false) { outcome = $0 }
        guard case .gone? = outcome else { Issue.record("not gone: \(String(describing: outcome))"); return }
        #expect(PlaylistGoneCopy.message == "This playlist isn\u{2019}t there any more. It may have been deleted.")
        #expect(!model.homeFeed.recentPlays.contains { $0.itemId == "pl-road" })
        #expect(model.libraryEdits.playlistsRevision == revision + 1, "the lists read again, once")
        await PlaylistView.load(model, playlistId: "pl-road", fromPhone: false) { outcome = $0 }
        #expect(model.libraryEdits.playlistsRevision == revision + 1, "a second load doesn't loop")
    }

    // MARK: - 3. Delete from a swipe (D574–D576)

    /// The swipe's Delete is offered on the user's own items only, from the row (a playlist row or an item row of its
    /// own), and is the same delete as the page's menu: once confirmed, Aurral's own delete is sent once, and the item
    /// leaves Discover, Home and Quick access at once, before Aurral has run it.
    @Test func aSwipedDeleteRemovesTheFlowEverywhereAtOnce() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let dw = Playlist(id: "pl-dw", name: "Discover Weekly", songCount: 4, duration: 0)
        model.homeFeed.notePlayed(.playlist(dw))
        let row = try #require(try await model.discoverRows().first { $0.id == "playlist:pl-dw" })
        let item = try #require(model.deletableAurralItem(row: row))
        #expect(item.kind == .flow && item.id == "flow-dw")
        #expect(try await model.deleteAurralItem(row: row, confirmed: item) == .removing)
        #expect(aurral.asked.filter { $0.hasPrefix("DELETE") } == ["DELETE /api/playlists/flows/flow-dw"])
        #expect(!(try await discoverIds(model)).contains("pl-dw"), "gone from Discover at once")
        #expect(!(try await rowIds(model)).contains("playlist:pl-dw"))
        #expect(!(try await homeDiscover(model)).contains("playlist-pl-dw"), "and Home's Your flows")
        // Fix round 1 (M2): Quick access doesn't show it, but keeps it until Aurral has run the delete.
        #expect(!model.quickAccessTiles(recentAlbums: []).contains { $0.itemId == "pl-dw" }, "and Quick access")
        #expect(model.homeFeed.recentPlays.contains { $0.itemId == "pl-dw" }, "kept until the delete completes")
        #expect(model.deletableAurralItem(row: row) == nil, "never sent twice")
    }

    /// An item row of its own (an Aurral playlist not in Navidrome yet, D271) of the user's can be deleted from its swipe
    /// too; another user's item row never offers it. (The user's own flow without a playlist is Your flows' row, with
    /// round 16's Delete flow.)
    @Test func anItemRowOfYourOwnOffersDeleteAndAnotherUsersNever() async throws {
        aurral.addUser(id: 2, username: "sam", password: "sam-pw")
        aurral.addSharedPlaylist(id: "shared-new", name: "Brand New", provider: nil,
                                 songs: [(title: "Halo", artist: "Low", durationMs: 200_000)])
        aurral.addSharedPlaylist(id: "shared-sam", name: "Sam's Mix", provider: nil, owner: 2,
                                 songs: [(title: "Old", artist: "Low", durationMs: 300_000)])
        let model = try await signedIn()
        defer { model.signOut() }
        model.showEveryonesFlows = true
        let rows = try await model.discoverRows()
        let mine = try #require(rows.first { $0.id == "item:shared-new" }, "\(rows.map(\.id))")
        let item = try #require(model.deletableAurralItem(row: mine))
        #expect(item.kind == .playlist && item.name == "Brand New")
        let sams = try #require(rows.first { $0.id == "item:shared-sam" }, "\(rows.map(\.id))")
        #expect(model.deletableAurralItem(row: sams) == nil, "never another user's")
        #expect(try await model.deleteAurralItem(row: mine, confirmed: item) == .removing)
        #expect(!(try await rowIds(model)).contains("item:shared-new"))
    }

    /// A refused delete changes nothing and says why in plain words (and a symbol).
    @Test func aRefusedDeleteSaysWhyAndKeepsTheRow() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let row = try #require(try await model.discoverRows().first { $0.id == "playlist:pl-dw" })
        let item = try #require(model.deletableAurralItem(row: row))
        // The server's own refusal: the user is no longer allowed flows (Magpie's last read still says it is).
        aurral.setRole("user", for: StubAurral.defaultUsername)
        aurral.setPermissions(AurralPermissions(accessFlow: false, addArtist: true, addAlbum: true),
                              for: StubAurral.defaultUsername)
        let revision = model.discover.rowsRevision
        await #expect(throws: (any Error).self) { _ = try await model.deleteAurralItem(row: row, confirmed: item) }
        #expect(try await discoverIds(model).contains("pl-dw"), "still there")
        #expect(model.discover.rowsRevision > revision, "fix round 1 (M3): the lists show it again at once")
        #expect(AurralDeleteCopy.failedSymbol == "exclamationmark.triangle")
    }

    // MARK: - Fix round 1

    /// I3: a delete someone follows (the page's loop, the swipe list) is never settled behind its back by a Discover
    /// read: the follower's next check still says "Deleted".
    @Test func aFollowedDeleteIsLeftToItsFollower() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let item = try #require(model.deletableAurralItem(playlistId: "pl-dw"))
        #expect(try await model.deleteAurralItem(playlistId: "pl-dw", confirmed: item) == .removing)
        // The follower's first look (the stub still lists it for this read).
        #expect(await model.checkAurralRemoval(playlistId: "pl-dw") == .removing)
        await model.refreshDiscover(force: true)   // Aurral no longer lists it now
        #expect(await model.checkAurralRemoval(playlistId: "pl-dw") == .deleted, "the follower still hears it")
    }

    /// M10 (ruled yes): Home's Your flows tile offers the same Delete as the page, on the user's own only.
    @Test func homesYourFlowsTileOffersTheSameDelete() async throws {
        aurral.addUser(id: 2, username: "sam", password: "sam-pw")
        nav.lists["pl-sam"] = ("sam - Late Night", ["a-old"])
        let model = try await signedIn(flows: [.init(id: "flow-dw", name: "Discover Weekly"),
                                               .init(id: "flow-sam", name: "Late Night", ownerUserId: 2)])
        defer { model.signOut() }
        model.showEveryonesFlows = true
        let tiles = try await model.homeShelves(for: [.discover]).first?.items ?? []
        let dw = try #require(tiles.first { $0.id == "playlist-pl-dw" })
        #expect(model.homeTileDelete(dw, in: .discover) == model.deletableAurralItem(playlistId: "pl-dw"))
        #expect(model.homeTileDelete(dw, in: .discover)?.kind == .flow)
        #expect(model.homeTileDelete(dw, in: .playlists) == nil, "only on Your flows")
        if let sam = tiles.first(where: { $0.id == "playlist-pl-sam" }) {
            #expect(model.homeTileDelete(sam, in: .discover) == nil, "never another user's")
        }
    }
}
