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

/// The server's recently played albums (`getAlbumList2 type=recent`), each with its `played` time (D739), set per test.
/// Stubs only: never the owner's servers.
final class RecentAlbumsStub: @unchecked Sendable {
    private let lock = NSLock()
    private var albums: [(id: String, name: String, played: Date?)] = []
    private(set) var reads = 0

    func set(_ rows: [(id: String, name: String, played: Date?)]) { lock.withLock { albums = rows } }

    func install(on t: MockTransport) {
        t.stub(pathSuffix: "/rest/getAlbumList2") { _ in
            let rows = self.lock.withLock { () -> [String] in
                self.reads += 1
                return self.albums.map { a in
                    let played = a.played.map { #","played":"\#(ISO8601DateFormatter().string(from: $0))""# } ?? ""
                    return #"{"id":"\#(a.id)","name":"\#(a.name)","artist":"Low","songCount":3,"coverArt":"al-\#(a.id)"\#(played)}"#
                }
            }
            let body = #"{"subsonic-response":{"status":"ok","version":"1.16.1","albumList2":{"album":[\#(rows.joined(separator: ","))]}}}"#
            return .init(status: 200, body: Data(body.utf8))
        }
    }
}

/// Round 47 C2 (owner item 4, 2026-12-29; Q4): one played lately for the phone and the car. A car play from an album's
/// or playlist's page enters it on its first counted song (D401's rule, D737); each counted song adds its album
/// (D738); a find never does (D29); a history file from before this round still reads.
@MainActor @Suite(.serialized) final class PlayedLatelyAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "PlayedLatelyAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "PlayedLatelyAppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = AurralRouting()
    let nav = DiscoverNavidrome()
    let recent = RecentAlbumsStub()
    var aurral: StubAurral { transport.aurral }

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    func signedIn(aurralSetUp: Bool = false) async throws -> AppModel {
        recent.install(on: transport.navidrome)
        nav.install(on: transport.navidrome)
        if aurralSetUp {
            nav.lists["pl-mine"] = nil   // Discover Weekly is plainly the user's flow (as CarPlayFlowsAppTests)
            aurral.useAurral213()
            aurral.setFlows([.init(id: "flow-dw", name: "Discover Weekly"), .init(id: "flow-tm", name: "Trending Mix")])
            aurral.setJobs([.init(flowId: "flow-dw", artistName: "Low", trackName: "Lullaby", durationMs: 251_000),
                            .init(flowId: "flow-tm", artistName: "Low", trackName: "Words", durationMs: 200_000)])
        }
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             aurralStore: MemoryAurralStore(), matchIndexDirectory: nil, dataDirectory: tmp,
                             transport: transport, probeTransport: transport, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: FakeFetcher())
        try await model.signIn(urls: [URL(string: "http://192.168.1.2:4533")!], username: "admin", password: "pw")
        model.updatePreferences { $0.playback.askBeforeReplacingQueue = false }
        if aurralSetUp {
            await model.refreshMusicFolders()
            _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
            await model.refreshDiscover(force: true)
        }
        return model
    }

    /// Songs on the albums `albumIds`, one each.
    static func songs(_ prefix: String, albums albumIds: [String]) -> [Song] {
        albumIds.enumerated().map { i, album in
            Song(id: "\(prefix)\(i)", title: "Song \(i)", artist: "Low", album: "Album \(album)", albumId: album,
                 duration: 120, coverArtId: "mf-\(prefix)\(i)")
        }
    }

    /// The car's play, as `CarPlayController.perform` and `start` do it: the context told, then the queue started.
    func carPlays(_ adapter: CarPlayLibraryAdapter, _ context: CPPlayContext?, _ songs: [Song]) {
        adapter.notePlayContext(context)
        adapter.model.player.play(songs, startAt: 0)
    }

    /// The current song plays `seconds`, then the scrobbles sent meanwhile finish.
    func listen(_ model: AppModel, _ seconds: TimeInterval) async {
        guard let id = model.player.queue.current?.id else { return }
        let from = model.player.position
        model.player.listen(id, from: from, to: from + seconds, duration: 120)
        await model.player.waitForPendingScrobbles()
    }

    func history(_ model: AppModel) -> [String] { model.homeFeed.recentPlays.map(\.id) }

    @Test func carPlaylistPlayEntersHistoryOnFirstCountedSong() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let adapter = CarPlayLibraryAdapter(model: model)
        carPlays(adapter, CPPlayContext(kind: .playlist, id: "pl-road", title: "Road trip"),
                 Self.songs("r", albums: ["al-a", "al-b", "al-c"]))
        #expect(history(model).isEmpty, "the tap alone")
        await listen(model, 20)
        #expect(history(model).isEmpty, "not yet a counted play")
        await listen(model, 50)
        #expect(history(model) == ["playlist-pl-road"])
        let first = try #require(model.homeFeed.recentPlays.first)
        #expect(first.title == "Road trip" && first.heardAlbumIds == ["al-a"] && first.lastHeardAt != nil)
        #expect(adapter.playedLately == ["playlist-pl-road"], "the car sees it too")
        // The next song counts: its album joins, the entry keeps its place.
        model.player.next()
        await listen(model, 70)
        let heard = try #require(model.homeFeed.recentPlays.first)
        #expect(heard.heardAlbumIds == ["al-a", "al-b"] && history(model) == ["playlist-pl-road"])
        #expect((heard.lastHeardAt ?? .distantPast) >= (first.lastHeardAt ?? .distantFuture))
        // An album row on an artist's page in the car: the album, its title from the song.
        carPlays(adapter, CPPlayContext(kind: .album, id: "al-z", title: nil), Self.songs("z", albums: ["al-z"]))
        await listen(model, 61)
        #expect(history(model) == ["album-al-z", "playlist-pl-road"])
        let album = try #require(model.homeFeed.recentPlays.first)
        #expect(album.title == "Album al-z" && album.subtitle == "Low" && album.coverArtId == "mf-z0")
        // An artist's or a genre's play in the car keeps nothing, and calls off nothing it shouldn't.
        carPlays(adapter, nil, Self.songs("g", albums: ["al-g"]))
        await listen(model, 61)
        #expect(history(model) == ["album-al-z", "playlist-pl-road"])
        // The heard albums of the playlist stay with it after the queue changes.
        #expect(model.homeFeed.recentPlays.last?.heardAlbumIds == ["al-a", "al-b"])
    }

    /// A phone play after the car told its play (its album still reading) takes over: the car's play is called off.
    @Test func aPhonePlayCallsOffACarPlayStillWaiting() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let adapter = CarPlayLibraryAdapter(model: model)
        adapter.notePlayContext(CPPlayContext(kind: .album, id: "al-car", title: "From the car"))
        model.play(Self.songs("p", albums: ["al-p"]), startAt: 0)   // a search song on the phone
        await listen(model, 61)
        #expect(history(model).isEmpty)
    }

    /// A flow and an Aurral playlist are library playlists to the app: each shows as itself, never as its albums.
    @Test func aFlowAndAnAurralPlaylistShowAsPlaylists() async throws {
        let model = try await signedIn(aurralSetUp: true)
        defer { model.signOut() }
        #expect(model.isDiscoverPlaylist(id: "pl-dw"), "Discover Weekly is a flow here")
        let adapter = CarPlayLibraryAdapter(model: model)
        carPlays(adapter, CPPlayContext(kind: .playlist, id: "pl-dw", title: "Discover Weekly"),
                 Self.songs("d", albums: ["al-dw"]))
        await listen(model, 61)
        carPlays(adapter, CPPlayContext(kind: .playlist, id: "pl-road", title: "Road trip"),
                 Self.songs("r", albums: ["al-road"]))
        await listen(model, 61)
        recent.set([("al-road", "Road album", Date()), ("al-dw", "Flow album", Date()),
                    ("al-old", "Older", Date().addingTimeInterval(-86_400))])
        let shelves = try await adapter.homeShelves([.jumpBackIn], size: CarPlayRows.homeShelfReadSize)
        let items = try #require(shelves.first?.items)
        #expect(items.map(Self.id) == ["playlist-pl-road", "playlist-pl-dw", "album-al-old"])
        let rows = CarPlayRows.home(shelves).flatMap(\.rows)
        #expect(rows.first?.action == .open(.playlist(id: "pl-road", title: "Road trip")))
        #expect(rows.dropFirst().first?.action == .open(.playlist(id: "pl-dw", title: "Discover Weekly")),
                "a flow opens as a playlist; the adapter gives it Discover's page (D185)")
        #expect(rows.first?.detail == "4 songs", "the count from the server's playlists, not a guess")
    }

    @Test func aFindNeverEnters() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let adapter = CarPlayLibraryAdapter(model: model)
        let songs = Self.songs("f", albums: ["al-f", "al-g"])
        for song in songs { model.findsIdentity.markLanded(song.id) }
        carPlays(adapter, CPPlayContext(kind: .playlist, id: "pl-road", title: "Road trip"), songs)
        await listen(model, 61)
        #expect(history(model).isEmpty, "a find is never counted (D29)")
    }

    /// A history file written before round 47 (no heard albums, no last heard) reads as it did; a new one keeps them.
    @Test func oldHistoryFileStillReads() throws {
        let store = QuickAccessStore(root: tmp, scope: "old-scope")
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = #"[{"kind":"playlist","itemId":"pl-road","title":"Road trip","coverArtId":"pl-road","playedAt":800000000},{"kind":"album","itemId":"al-1","title":"Night Drive","subtitle":"Low","playedAt":700000000}]"#
        try Data(old.utf8).write(to: store.url)
        let plays = store.load()
        #expect(plays.map(\.id) == ["playlist-pl-road", "album-al-1"])
        #expect(plays.allSatisfy { $0.heardAlbumIds == nil && $0.lastHeardAt == nil && $0.songCount == nil })
        var heard = plays[0]
        heard.heardAlbumIds = ["al-a"]
        heard.lastHeardAt = Date(timeIntervalSinceReferenceDate: 800_000_100)
        heard.songCount = 4
        store.save([heard, plays[1]])
        let back = store.load()
        #expect(back.first?.heardAlbumIds == ["al-a"] && back.first?.songCount == 4)
        #expect(back.first?.lastHeardAt == Date(timeIntervalSinceReferenceDate: 800_000_100))
    }

    static func id(_ item: CPHomeShelf.Item) -> String {
        switch item {
        case .album(let a): "album-\(a.id)"
        case .playlist(let p): "playlist-\(p.id)"
        case .genreGroup(let id, _, _): "group-\(id)"
        case .madeForYou(let id, _): "mfy-\(id)"
        }
    }
}
