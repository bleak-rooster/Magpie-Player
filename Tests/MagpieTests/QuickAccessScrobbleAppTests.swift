import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

/// Round 30 A (owner item 10, 2026-11-30; D401): "An album/playlist should only be added to the home page's Quick access
/// if that song that has been played has actually been scrobbled, not just for any play." A page's Play arms it; the
/// first counted play of one of its songs puts it in the grid (Count plays off too, Q3 ruled); a find never; another
/// queue disarms it. Stubs only: never the owner's servers.
@MainActor @Suite(.serialized) final class QuickAccessScrobbleAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "QuickAccessScrobbleAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "QuickAccessScrobbleAppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = SlowAurralRouting()
    let nav = DiscoverNavidrome()

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    func signedIn() async throws -> AppModel {
        nav.install(on: transport.navidrome)
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             aurralStore: MemoryAurralStore(), matchIndexDirectory: nil, dataDirectory: tmp,
                             transport: transport, probeTransport: transport, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: FakeFetcher())
        try await model.signIn(urls: [URL(string: "http://192.168.1.2:4533")!], username: "jordan", password: "pw")
        model.updatePreferences { $0.playback.askBeforeReplacingQueue = false }
        return model
    }

    static let album = Album(id: "al-night", name: "Night Drive", artist: "Low", songCount: 3, duration: 360)
    static let playlist = Playlist(id: "pl-road", name: "Road trip", songCount: 2, duration: 240)

    static func songs(_ prefix: String, albumId: String? = nil) -> [Song] {
        (1...3).map { Song(id: "\(prefix)\($0)", title: "Song \($0)", artist: "Low", album: "Night Drive", albumId: albumId,
                           duration: 120) }
    }

    var history: (AppModel) -> [String] { { $0.homeFeed.recentPlays.map(\.id) } }

    /// The page's Play, as `PlayShuffleButtons` does it.
    func playFromPage(_ model: AppModel, _ recent: RecentPlay, _ songs: [Song]) {
        model.noteRecentlyPlayed(recent)
        model.play(songs, startAt: 0)
    }

    /// The current song plays `seconds` (a tick every half second), then the scrobbles sent meanwhile finish.
    func listen(_ model: AppModel, _ seconds: TimeInterval) async {
        guard let id = model.player.queue.current?.id else { return }
        let from = model.player.position
        model.player.listen(id, from: from, to: from + seconds, duration: 120)
        await model.player.waitForPendingScrobbles()
    }

    @Test func tapAloneAddsNothing() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        playFromPage(model, .album(Self.album), Self.songs("n", albumId: Self.album.id))
        #expect(history(model).isEmpty, "the tap alone")
        await listen(model, 20)   // 20 s of a 2-minute song: not a counted play
        #expect(history(model).isEmpty)
        model.player.next()
        await listen(model, 10)
        #expect(history(model).isEmpty, "skipped through")
    }

    @Test func countedPlayAddsTheAlbum() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        playFromPage(model, .album(Self.album), Self.songs("n", albumId: Self.album.id))
        await listen(model, 61)   // past half of 2 minutes: counted
        #expect(history(model) == ["album-al-night"])
        #expect(model.quickAccessTiles(recentAlbums: []).first?.id == "album-al-night")
        #expect(model.quickAccessArm == nil, "fix round 1 (M4): noted once, then disarmed")
    }

    @Test func countedPlayWithCountPlaysOff() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.setCountPlays(false)
        playFromPage(model, .album(Self.album), Self.songs("n", albumId: Self.album.id))
        await listen(model, 61)
        #expect(history(model) == ["album-al-night"], "a play that would count (Q3)")
    }

    @Test func findNeverAdds() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let songs = Self.songs("f", albumId: Self.album.id)
        for song in songs { model.findsIdentity.markLanded(song.id) }
        playFromPage(model, .album(Self.album), songs)
        await listen(model, 61)
        #expect(history(model).isEmpty, "a find is never counted (D29)")
    }

    @Test func newQueueDisarms() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        playFromPage(model, .album(Self.album), Self.songs("n", albumId: Self.album.id))
        await listen(model, 10)
        // Something else is played (a search result, the car): the album's tap no longer applies.
        model.play(Self.songs("x"), startAt: 0)
        await listen(model, 61)
        #expect(history(model).isEmpty)
        // Even when one of the album's songs is in that other queue.
        model.play(Self.songs("n", albumId: Self.album.id), startAt: 0)
        await listen(model, 61)
        #expect(history(model).isEmpty)
    }

    @Test func playlistAndFlowToo() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        playFromPage(model, .playlist(Self.playlist), Self.songs("p"))
        #expect(history(model).isEmpty)
        await listen(model, 61)
        #expect(history(model) == ["playlist-pl-road"])
        // A later album play that counts goes in front.
        playFromPage(model, .album(Self.album), Self.songs("n", albumId: Self.album.id))
        model.player.next()   // a skip, then the next song counts
        await listen(model, 70)
        #expect(history(model) == ["album-al-night", "playlist-pl-road"])
    }

    /// "Replace your queue?" answered Replace: the page's tap is armed then, not before.
    @Test func askFirstThenReplaceArms() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        model.play(Self.songs("x"), startAt: 0)
        model.updatePreferences { $0.playback.askBeforeReplacingQueue = true }
        model.noteRecentlyPlayed(.album(Self.album))
        model.play(Self.songs("n", albumId: Self.album.id), startAt: 0)
        let pending = try #require(model.queueActions.pendingReplace)
        model.answer(pending, .replace)
        await listen(model, 61)
        #expect(history(model) == ["album-al-night"])
    }
}
