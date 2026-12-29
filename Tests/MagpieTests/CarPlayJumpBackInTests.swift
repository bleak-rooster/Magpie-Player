import AurralKit
import CarPlay
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import CarPlayUI
@testable import Magpie

/// Round 47 C2 (owner item 4, 2026-12-29): "In car play, at the home screen, you should be able to see all of the latest
/// played in the first view, depending on how something was played. For instance, it a playlist was last played, that
/// playlist should be shown rather than the albums in it." The car's Home through the app's adapter and the controller's
/// rows, against a mock Navidrome (Q3: Jump back in first, up to 6; D738–D740). Never the owner's servers.
@MainActor @Suite(.serialized) final class CarPlayJumpBackInTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "CarPlayJumpBackInTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "CarPlayJumpBackInTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = AurralRouting()
    let nav = DiscoverNavidrome()
    let recent = RecentAlbumsStub()

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    func signedIn() async throws -> AppModel {
        recent.install(on: transport.navidrome)
        nav.install(on: transport.navidrome)
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             aurralStore: MemoryAurralStore(), matchIndexDirectory: nil, dataDirectory: tmp,
                             transport: transport, probeTransport: transport, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: FakeFetcher())
        try await model.signIn(urls: [URL(string: "http://192.168.1.2:4533")!], username: "admin", password: "pw")
        model.updatePreferences { $0.playback.askBeforeReplacingQueue = false }
        return model
    }

    func listen(_ model: AppModel, _ seconds: TimeInterval) async {
        guard let id = model.player.queue.current?.id else { return }
        let from = model.player.position
        model.player.listen(id, from: from, to: from + seconds, duration: 120)
        await model.player.waitForPendingScrobbles()
    }

    /// The car plays "Road trip" from its page; two of its songs count (from albums al-a and al-b).
    func playRoadTripInTheCar(_ adapter: CarPlayLibraryAdapter) async {
        adapter.notePlayContext(CPPlayContext(kind: .playlist, id: "pl-road", title: "Road trip"))
        adapter.model.player.play(PlayedLatelyAppTests.songs("r", albums: ["al-a", "al-b", "al-c"]), startAt: 0)
        await listen(adapter.model, 61)
        adapter.model.player.next()
        await listen(adapter.model, 61)
    }

    func ids(_ shelf: CPHomeShelf?) -> [String] { (shelf?.items ?? []).map(PlayedLatelyAppTests.id) }

    @Test func homeFirstViewShowsThePlaylistNotItsAlbums() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let adapter = CarPlayLibraryAdapter(model: model)
        await playRoadTripInTheCar(adapter)
        // Navidrome marks the albums of the songs heard as played (that was the owner's complaint), and one from before.
        recent.set([("al-b", "B", Date()), ("al-a", "A", Date()), ("al-old", "Older", Date().addingTimeInterval(-3_600))])
        let sections = adapter.homeSections
        #expect(sections.first == .jumpBackIn)
        let shelves = try await adapter.homeShelves(sections, size: CarPlayRows.homeShelfReadSize)
        #expect(ids(shelves.first) == ["playlist-pl-road", "album-al-old"])
        let home = CarPlayRows.home(shelves, maxItems: 10, maxSections: 10)
        #expect(home.first?.header == "Jump back in")
        #expect(home.first?.rows.first?.title == "Road trip")
        #expect(home.first?.rows.first?.action == .open(.playlist(id: "pl-road", title: "Road trip")))
        // The phone's quick grid reads the same played lately: the car's play is there, its albums left out.
        let grid = model.quickAccessTiles(recentAlbums: try await model.request { try await $0.albumList(.recent, size: 20, offset: 0) })
        #expect(grid.map(\.id) == ["playlist-pl-road", "album-al-old"])
        // An album played on its own later (here or elsewhere) shows again, before the playlist.
        recent.set([("al-a", "A", Date().addingTimeInterval(3_600)), ("al-b", "B", Date())])
        let later = try await adapter.homeShelves([.jumpBackIn], size: CarPlayRows.homeShelfReadSize)
        #expect(ids(later.first) == ["album-al-a", "playlist-pl-road"])
    }

    @Test func jumpBackInLeadsHomeWithSix() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        recent.set((1...12).map { ("al-\($0)", "Album \($0)", Date().addingTimeInterval(TimeInterval(-60 * $0))) })
        // The car's own Home with Jump back in moved down: it still comes first.
        var list = model.preferences.carPlay.homeList(following: model.preferences.layout.home)
        list.moveDown(.jumpBackIn)
        list.moveDown(.jumpBackIn)
        model.updatePreferences { $0.carPlay.home = list }
        let adapter = CarPlayLibraryAdapter(model: model)
        #expect(adapter.homeSections.first == .jumpBackIn)
        #expect(model.homeSections.first != .jumpBackIn || model.preferences.layout.home.visibleItems.first == .jumpBackIn,
                "the phone's Home keeps its own order")
        let shelves = try await adapter.homeShelves(adapter.homeSections, size: CarPlayRows.homeShelfReadSize)
        let home = CarPlayRows.home(shelves, maxItems: 12, maxSections: 12)
        #expect(home.first?.header == "Jump back in" && home.first?.rows.count == 6)
        #expect(home.dropFirst().allSatisfy { $0.rows.count <= CarPlayRows.homeShelfMaxSize })
    }

    /// Navidrome alone: Jump back in has albums and your playlists, nothing asked of Aurral, and no flow anywhere.
    @Test func withoutAurralFlowsNeverAppear() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(!model.aurralSetUp)
        let adapter = CarPlayLibraryAdapter(model: model)
        await playRoadTripInTheCar(adapter)
        recent.set([("al-x", "X", Date().addingTimeInterval(-60))])
        let shelves = try await adapter.homeShelves(adapter.homeSections, size: CarPlayRows.homeShelfReadSize)
        #expect(ids(shelves.first) == ["playlist-pl-road", "album-al-x"])
        #expect(!model.isDiscoverPlaylist(id: "pl-road") && !model.isDiscoverPlaylist(id: "pl-dw"))
        #expect(!adapter.homeSections.contains(.discover))
        #expect(transport.aurral.requests.isEmpty, "nothing asked of Aurral")
    }

    /// Offline the car's Home is as it was (D347): no Jump back in, nothing asked of the server.
    @Test func offlineHomeUnchanged() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let adapter = CarPlayLibraryAdapter(model: model)
        await playRoadTripInTheCar(adapter)
        model.updatePreferences { $0.downloads.offlineMode = .on }
        #expect(await eventually { model.isOffline })
        #expect(!adapter.homeSections.contains(.jumpBackIn))
        let before = recent.reads
        let shelves = try await adapter.homeShelves([.jumpBackIn], size: CarPlayRows.homeShelfReadSize)
        #expect(shelves.isEmpty && recent.reads == before)
    }

    // MARK: - Fix round 1

    /// I1, M3: Settings › CarPlay › Home draws Jump back in as its own fixed row above the list (its switch, and the
    /// hint only while it is on); the list the editor can reorder has no Jump back in, so every move it offers is real
    /// and none crosses Jump back in.
    @Test func settingsListHasNoJumpBackInAndEveryMoveIsReal() {
        let phone = LayoutPreferences.defaultValue.home
        var full = CarPlayPreferences.defaultValue.homeList(following: phone)
        full.moveDown(.jumpBackIn)
        full.moveDown(.jumpBackIn)
        let editor = CarPlayHomeLayoutView.editorList(full)
        #expect(!editor.entries.contains { $0.item == .jumpBackIn })
        #expect(editor.entries.count == CarPlayHomeShelf.allCases.count - 1)
        for (index, entry) in editor.entries.enumerated() {
            for up in [true, false] where up ? index > 0 : index < editor.entries.count - 1 {   // what the editor offers
                var moved = editor
                up ? moved.moveUp(entry.item) : moved.moveDown(entry.item)
                #expect(moved != editor, "a move the editor offers always moves something")
                for visible in [true, false] {
                    let saved = CarPlayHomeLayoutView.saving(moved, jumpBackIn: visible)
                    #expect(saved.entries.first == .init(item: .jumpBackIn, visible: visible))
                    #expect(Array(saved.entries.dropFirst()) == moved.entries, "kept as moved: nothing snaps back")
                    #expect(CarPlayHomeLayoutView.editorList(saved) == moved)
                }
            }
        }
        #expect(CarPlayHomeLayoutView.jumpBackInHint(on: true) == "Always first on CarPlay\u{2019}s Home while it\u{2019}s on")
        #expect(CarPlayHomeLayoutView.jumpBackInHint(on: false) == nil, "M3: only while it's on")
    }

    /// M1: a car play whose album can't be read never starts, and leaves nothing armed: a later queue that isn't the
    /// car's (Automix's, say) is never noted as that album.
    @Test func aCarPlayThatFailsLeavesNothingArmed() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let car = FakeCarInterface()
        let adapter = CarPlayLibraryAdapter(model: model)
        let controller = CarPlayController(interfaceController: car, library: adapter, player: model.player)
        defer { controller.disconnect() }
        controller.setAvailability(.ready(account: "a"))
        controller.open(.artist(id: "ar-low", name: "Low"))
        controller.perform(.play(.album(id: "al-missing", shuffled: false)))   // getAlbum isn't answered: it fails
        #expect(await eventually { car.presentedTemplate != nil }, "the car says it couldn't play")
        model.player.play(PlayedLatelyAppTests.songs("x", albums: ["al-x"]), startAt: 0)   // a queue not from the car
        await listen(model, 61)
        #expect(model.homeFeed.recentPlays.isEmpty)
        #expect(model.quickAccessArm == nil)
    }

    /// Round 47 A4 (C2 re-review N1, D743): a car album play whose album reads with no songs starts no queue, so it too
    /// leaves nothing armed: a later queue that isn't the car's is never noted as that album.
    @Test func aCarAlbumThatReadsEmptyLeavesNothingArmed() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        transport.navidrome.stub(pathSuffix: "/rest/getAlbum", body: Data(
            #"{"subsonic-response":{"status":"ok","version":"1.16.1","album":{"id":"al-empty","name":"Nothing here","artist":"Low","songCount":0}}}"#.utf8))
        let car = FakeCarInterface()
        let adapter = CarPlayLibraryAdapter(model: model)
        let controller = CarPlayController(interfaceController: car, library: adapter, player: model.player)
        defer { controller.disconnect() }
        controller.setAvailability(.ready(account: "a"))
        controller.open(.artist(id: "ar-low", name: "Low"))
        controller.perform(.play(.album(id: "al-empty", shuffled: false)))
        #expect(model.quickAccessArm?.fromCar == true, "armed at the tap, while the album is read")
        #expect(await eventually { model.quickAccessArm == nil }, "an album with no songs starts nothing: called off")
        model.player.play(PlayedLatelyAppTests.songs("x", albums: ["al-x"]), startAt: 0)   // a queue not from the car
        await listen(model, 61)
        #expect(model.homeFeed.recentPlays.isEmpty)
    }
}
