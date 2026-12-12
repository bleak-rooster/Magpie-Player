import Foundation
import MagpieCore
import NavidromeKit
import Testing
import TVCore
@testable import Magpie

/// Round 32 T2 (owner, 2026-12-06): the TV's browsing model (D465–D471): Home reads only the server's shelves, Finds
/// are read-only and "New" per TV, Finds hide in Aurral only, and browsing starts music through the player. An
/// in-process transport; nothing leaves the process.

/// Answers like Navidrome: ping, login, album lists, playlists, genres, an album, and the Finds library's songs.
private final class FakeLibrary: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { seen } }

    private static func ok(_ body: String) -> String {
        #"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true\#(body)}}"#
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        let url = try #require(request.url)
        let path = url.path
        var headers: [String: String] = [:]
        let body: String
        if path.hasSuffix("/auth/login") {
            body = #"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"s","subsonicToken":"t","token":"jwt","username":"jordan"}"#
        } else if path.hasSuffix("/api/song") {
            let now = ISO8601DateFormatter().string(from: Date())
            body = #"[{"id":"f1","title":"Find one","artist":"Sam","album":"A","libraryId":3,"duration":200,"createdAt":"\#(now)"},{"id":"f2","title":"Find two","artist":"Sam","album":"A","libraryId":3,"duration":180,"createdAt":"\#(now)"}]"#
            headers["X-Total-Count"] = "2"
        } else if path.hasSuffix("/rest/getAlbumList2") {
            body = Self.ok(#","albumList2":{"album":[{"id":"al1","name":"North","artist":"Sam","songCount":2,"duration":400}]}"#)
        } else if path.hasSuffix("/rest/getPlaylists") {
            body = Self.ok(#","playlists":{"playlist":[{"id":"p1","name":"Weekly Flow","songCount":2,"duration":400,"owner":"jordan"}]}"#)
        } else if path.hasSuffix("/rest/getPlaylist") {   // Round 37 A: p1 was deleted elsewhere
            body = #"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":70,"message":"playlist not found"}}}"#
        } else if path.hasSuffix("/rest/getGenres") {
            body = Self.ok(#","genres":{"genre":[{"value":"Rock","songCount":2,"albumCount":1}]}"#)
        } else if path.hasSuffix("/rest/getAlbum") {
            body = Self.ok(#","album":{"id":"al1","name":"North","artist":"Sam","songCount":2,"duration":400,"song":[{"id":"s1","title":"One","artist":"Sam","album":"North","duration":200},{"id":"s2","title":"Two","artist":"Sam","album":"North","duration":200}]}"#)
        } else {
            body = Self.ok("")
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
        return (Data(body.utf8), response)
    }
}

@MainActor
@Suite struct TVLibraryModelTests {
    private func defaults() -> UserDefaults {
        let name = "tv-library-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func client(_ transport: FakeLibrary) -> NavidromeClient {
        NavidromeClient(endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                        credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"),
                        transport: transport)
    }

    /// Home reads only the server's shelves (album lists, playlists, genres): nothing else is asked of anything.
    @Test func homeReadsOnlyServerShelves() async throws {
        let transport = FakeLibrary()
        let library = TVLibraryModel(defaults: defaults())
        library.sessionChanged(client: client(transport), source: .navidrome)
        await library.loadHome()
        #expect(library.homeShelves == [.recentlyPlayed, .recentlyAdded, .favourites, .mostPlayed, .playlists, .genres])
        for shelf in [TVHomeShelf.recentlyPlayed, .recentlyAdded, .favourites, .mostPlayed] {
            guard case .loaded(let albums) = library.albumShelves[shelf] else { Issue.record("\(shelf) not read"); continue }
            #expect(albums.map(\.id) == ["al1"])
        }
        guard case .loaded(let lists) = library.homePlaylists else { Issue.record("playlists not read"); return }
        #expect(lists.map(\.name) == ["Weekly Flow"])
        let reads = Set(transport.requests.compactMap { $0.url?.lastPathComponent })
        #expect(reads.isSubset(of: ["ping", "login", "getAlbumList2", "getPlaylists", "getGenres"]), "\(reads)")
        #expect(transport.requests.allSatisfy { $0.url?.host == "music.example" })
        let types = Set(transport.requests.compactMap { r in
            URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "type" }?.value
        })
        #expect(types == ["recent", "newest", "starred", "frequent"])
    }

    /// Finds: the Finds library's songs, "New" until started on this TV, then their days left; remembered on this TV.
    /// Shown only with a Finds library; New finds joins Home only while one is new.
    @Test func findsNewUntilPlayedOnThisTV() async throws {
        let transport = FakeLibrary(), d = defaults()
        let library = TVLibraryModel(defaults: d)
        library.sessionChanged(client: client(transport), source: .navidrome)
        #expect(!library.showsFinds)
        #expect(!library.libraryRows.contains(.finds))
        library.setFindsLibrary(3)
        #expect(library.showsFinds)
        #expect(library.libraryRows.last == .finds)
        await library.loadFinds()
        guard case .loaded(let rows) = library.finds else { Issue.record("finds not read"); return }
        #expect(rows.map(\.status) == [.new, .new])
        #expect(library.homeShelves.contains(.newFinds))
        library.markPlayed([rows[0].song])
        guard case .loaded(let after) = library.finds else { Issue.record("finds lost"); return }
        #expect(after.first { $0.id == rows[0].id }?.status == .daysLeft(7))
        #expect(library.newFindsCount == 1)

        // Another launch on this TV remembers what was played; the Finds library itself comes from Settings (T4's
        // chooser calls `setFindsLibrary`), never from this model's own storage.
        let relaunched = TVLibraryModel(defaults: d)
        relaunched.sessionChanged(client: client(transport), source: .navidrome)
        #expect(relaunched.findsLibraryId == nil)
        relaunched.setFindsLibrary(3)
        await relaunched.loadFinds()
        #expect(relaunched.newFindsCount == 1)
        // New finds stays on Home while any find is there, new or not (plan §5.4).
        relaunched.markPlayed([rows[1].song])
        #expect(relaunched.newFindsCount == 0)
        #expect(relaunched.homeShelves.contains(.newFinds))
    }

    /// Fix round 1 (I2): a layout applied after Home was read reads the shelves it turns on (and drops answers for the
    /// old layout); a new Finds library reads its finds.
    @Test func applyAfterLoadHomeReadsTheNewShelves() async throws {
        let transport = FakeLibrary()
        let library = TVLibraryModel(defaults: defaults())
        library.sessionChanged(client: client(transport), source: .navidrome)
        await library.loadHome()
        #expect(library.albumShelves[.randomAlbums] == nil, "off by default: not read")
        let readsBefore = transport.requests.count

        library.apply(TVBrowseLayout(home: OrderedVisibility([.init(item: .randomAlbums, visible: true),
                                                              .init(item: .genres, visible: true)])))
        #expect(library.homeShelves == [.randomAlbums, .genres])
        await library.loadHome()   // Home's `.task` runs this again when the layout changes
        guard case .loaded(let albums) = library.albumShelves[.randomAlbums] else {
            Issue.record("Random albums not read after apply"); return
        }
        #expect(albums.map(\.id) == ["al1"])
        let types = transport.requests.dropFirst(readsBefore).compactMap { r in
            URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "type" }?.value
        }
        #expect(types == ["random"], "only the shelf not read yet is read")

        library.setFindsLibrary(3)
        #expect(library.findsCount == 0)
        await library.loadHome()
        #expect(library.findsCount == 2)
        #expect(library.homeShelves == [.newFinds, .randomAlbums, .genres])
    }

    /// Fix round 1 (I4): Go to Album and Go to Artist push onto the tab's own path.
    @Test func goToAlbumPushesOntoTheTabsPath() throws {
        let navigator = TVNavigator()
        let song = Song(id: "s1", title: "One", artist: "Sam", artistId: "r1", album: "North", albumId: "al1", duration: 200)
        navigator.open(try #require(TVRoute.album(of: song)))
        #expect(navigator.path.count == 1)
        navigator.open(try #require(TVRoute.artist(of: song)))
        #expect(navigator.path.count == 2)
        #expect(TVRoute.album(of: Song(id: "s2", title: "T", artist: "S", album: "A", duration: 1)) == nil)
    }

    /// In Aurral only there are no Finds (D387): no row, no shelf, no read.
    @Test func findsHiddenInAurralOnly() async throws {
        let transport = FakeLibrary()
        let library = TVLibraryModel(defaults: defaults())
        library.setFindsLibrary(3)
        library.sessionChanged(client: client(transport), source: .aurral)
        #expect(!library.showsFinds)
        #expect(!library.libraryRows.contains(.finds))
        await library.loadFinds()
        #expect(!transport.requests.contains { $0.url?.path.hasSuffix("/api/song") == true })
    }

    /// The transferred layout (T4 feeds it) changes Home and Library together; All / Yours is kept on this TV.
    @Test func transferredLayoutApplies() {
        let d = defaults()
        let library = TVLibraryModel(defaults: d)
        library.apply(TVBrowseLayout(home: OrderedVisibility([.init(item: .genres, visible: true),
                                                              .init(item: .playlists, visible: true)]),
                                     library: OrderedVisibility([.init(item: .songs, visible: true)]),
                                     playlistShow: .yours))
        #expect(library.homeShelves == [.genres, .playlists])
        #expect(library.libraryRows.first == .songs)
        #expect(TVLibraryModel(defaults: d).layout.playlistShow == .yours)
    }

    /// Browsing starts music only through the player: Play, Play Next, Play Later (the long-press), Shuffle.
    @Test func playActionsQueueThroughThePlayer() async throws {
        let transport = FakeLibrary()
        let model = TVModel(store: TVSessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tv.tests.\(UUID().uuidString)")),
                            transport: transport, defaults: defaults())
        model.library.sessionChanged(client: client(transport), source: .navidrome)
        let play = TVPlay(model: model)
        let songs = await play.songs(of: .album(Album(id: "al1", name: "North", artist: "Sam", songCount: 2, duration: 400)))
        #expect(songs.map(\.id) == ["s1", "s2"])
        play.play(songs, at: 1)
        #expect(model.nowPlaying.player.queue.current?.song.id == "s2")
        play.playNext([Song(id: "n1", title: "Next", artist: "Sam", album: "A", duration: 100)])
        play.playLater([Song(id: "l1", title: "Later", artist: "Sam", album: "A", duration: 100)])
        let upNext = model.nowPlaying.player.queue.upcoming.map(\.song.id)
        #expect(upNext.first == "n1")
        #expect(upNext.last == "l1")
        model.nowPlaying.player.play([], startAt: 0)
    }

    /// Round 37 A (owner, 2026-12-13: "even deleted playlists are visible but show an error when clicked", D573): a
    /// playlist the music server says isn't there (deleted elsewhere) leaves Home's shelf and Playlists as soon as its
    /// page finds out, and the page can tell "gone" from "can't reach your music".
    @Test func aPlaylistDeletedElsewhereLeavesHomeAndPlaylists() async throws {
        let transport = FakeLibrary()
        let library = TVLibraryModel(defaults: defaults())
        library.sessionChanged(client: client(transport), source: .navidrome)
        await library.loadHome()
        await library.loadPlaylists()
        guard case .loaded(let before) = library.homePlaylists else { Issue.record("playlists not read"); return }
        #expect(before.map(\.id) == ["p1"], "precondition")
        await #expect(throws: NavidromeError.self) { _ = try await library.playlist(id: "p1") }
        do { _ = try await library.playlist(id: "p1") } catch { #expect(NavidromeError.isGone(error)) }
        guard case .loaded(let home) = library.homePlaylists, case .loaded(let all) = library.playlists else {
            Issue.record("the lists stay read"); return
        }
        #expect(home.isEmpty && all.isEmpty, "gone from Home's shelf and Playlists")
    }
}
