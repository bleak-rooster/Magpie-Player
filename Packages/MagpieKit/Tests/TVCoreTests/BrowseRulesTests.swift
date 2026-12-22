import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
import Testing
@testable import TVCore

/// Round 32 T2 (owner, 2026-12-06): the TV's browsing rules (plan §5.4–§5.8, PD14; D465–D469). Pure rules, and the
/// library reads against a `MockTransport`; nothing leaves the process.

private func subsonic(_ body: String) -> Data {
    Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true\#(body)}}"#.utf8)
}

private let loginBody = Data("""
    {"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"fakesalt","subsonicToken":"00000000000000000000000000000000",\
    "token":"eyJfake.eyJfake.fake-signature","username":"jordan"}
    """.utf8)

/// A client on `music.example` whose transport answers ping and login like Navidrome.
func browseClient(_ transport: MockTransport) -> NavidromeClient {
    transport.stub(pathSuffix: "/rest/ping", body: subsonic(""))
    transport.stub(method: "POST", pathSuffix: "/auth/login", body: loginBody)
    return NavidromeClient(endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                           credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"),
                           transport: transport)
}

@Suite struct TVHomeTests {
    /// Home shows only shelves the server fills, in the transferred layout's order, keeping its switches: no
    /// discovery shelf (Your flows, Recommended, Trending, Made for you…), no Recently downloaded (PD12, PD14). New
    /// finds follows Recently added, only with a Finds library.
    @Test func serverShelvesOnlyInTransferredOrder() {
        let transferred = OrderedVisibility<HomeSection>([
            .init(item: .discover, visible: true), .init(item: .genres, visible: true),
            .init(item: .trending, visible: true), .init(item: .madeForYou, visible: true),
            .init(item: .playlists, visible: true), .init(item: .jumpBackIn, visible: false),
            .init(item: .downloaded, visible: true), .init(item: .recentlyAdded, visible: true),
            .init(item: .randomAlbums, visible: true), .init(item: .greeting, visible: true),
            .init(item: .quickAccess, visible: true), .init(item: .mostPlayed, visible: true),
            .init(item: .favourites, visible: false),
        ])
        let layout = TVBrowseLayout(home: transferred)
        #expect(layout.homeShelves(hasFinds: false)
                == [.genres, .playlists, .recentlyAdded, .randomAlbums, .mostPlayed])
        #expect(layout.homeShelves(hasFinds: true)
                == [.genres, .playlists, .recentlyAdded, .newFinds, .randomAlbums, .mostPlayed])

        // Without a transfer: the phone's default order and switches (Random albums off), filtered to these.
        #expect(TVBrowseLayout().homeShelves(hasFinds: false)
                == [.recentlyPlayed, .recentlyAdded, .favourites, .mostPlayed, .playlists, .genres])
        #expect(TVBrowseLayout().homeShelves(hasFinds: true)
                == [.recentlyPlayed, .recentlyAdded, .newFinds, .favourites, .mostPlayed, .playlists, .genres])
        // Recently added hidden: New finds goes first.
        let noRecent = OrderedVisibility<HomeSection>([.init(item: .mostPlayed, visible: true),
                                                       .init(item: .recentlyAdded, visible: false)])
        #expect(TVBrowseLayout(home: noRecent).homeShelves(hasFinds: true) == [.newFinds, .mostPlayed])
        // The titles (jumpBackIn reads as the server's recently played albums).
        #expect(TVHomeShelf.recentlyPlayed.title == "Recently played")
        #expect(TVHomeShelf.newFinds.title == "New finds")
        #expect(TVHomeShelf.allCases.compactMap(\.homeSection).allSatisfy { !$0.isProvided && $0.need == nil })
    }
}

@Suite struct TVLibraryRowsTests {
    /// Library holds at most six rows, Artists, Albums, Songs, Genres, Favourites and Finds, in the transferred order;
    /// the phone's other rows (Playlists has its own tab; Downloads, Requests, Discover, Trending, Recommended) never.
    /// Finds only with a Finds library. A row hidden on the phone still shows (only the order is carried over).
    @Test func onlySixRows() {
        let transferred = OrderedVisibility<LibraryRow>([
            .init(item: .discover, visible: true), .init(item: .finds, visible: true), .init(item: .requests, visible: true),
            .init(item: .songs, visible: true), .init(item: .downloads, visible: true), .init(item: .playlists, visible: true),
            .init(item: .favourites, visible: false), .init(item: .trending, visible: true), .init(item: .albums, visible: true),
            .init(item: .genres, visible: true), .init(item: .recommended, visible: true), .init(item: .artists, visible: true),
        ])
        let layout = TVBrowseLayout(library: transferred)
        #expect(layout.libraryRows(hasFinds: true) == [.finds, .songs, .favourites, .albums, .genres, .artists])
        #expect(layout.libraryRows(hasFinds: false) == [.songs, .favourites, .albums, .genres, .artists])
        #expect(TVBrowseLayout().libraryRows(hasFinds: true) == [.artists, .albums, .songs, .genres, .favourites, .finds])
        #expect(TVBrowseLayout().libraryRows(hasFinds: false).count == 5)
        // A partial layout keeps every row: the ones it lacks follow in the default order.
        let partial = OrderedVisibility<LibraryRow>([.init(item: .genres, visible: true)])
        #expect(TVBrowseLayout(library: partial).libraryRows(hasFinds: false)
                == [.genres, .artists, .albums, .songs, .favourites])
    }
}

@Suite struct TVPlaylistsTests {
    /// All is every playlist the account sees (flows among them, as named on the server, Q5); Yours is the ones
    /// this user owns (case-insensitively, as Navidrome signs in). The transferred choice is the default.
    @Test func allAndYours() {
        let lists = [
            Playlist(id: "p1", name: "Road trip", songCount: 12, duration: 2_400, owner: "jordan"),
            Playlist(id: "p2", name: "Weekly Flow", songCount: 40, duration: 9_060, owner: "admin"),
            Playlist(id: "p3", name: "Kitchen", songCount: 8, duration: 1_800, owner: "Jordan"),
            Playlist(id: "p4", name: "No owner", songCount: 1, duration: 200),
        ]
        #expect(TVPlaylistShow.all.filter(lists, username: "jordan").map(\.id) == ["p1", "p2", "p3", "p4"])
        #expect(TVPlaylistShow.yours.filter(lists, username: "jordan").map(\.id) == ["p1", "p3"])
        #expect(TVBrowseLayout().playlistShow == .all)
        #expect(TVBrowseLayout(playlistShow: .yours).playlistShow == .yours)
        #expect(TVPlaylistShow(stored: "yours") == .yours)
        #expect(TVPlaylistShow(stored: "nonsense") == .all)
        #expect(TVPlaylistShow(stored: nil) == .all)
        #expect(TVPlaylistShow.all.title == "All" && TVPlaylistShow.yours.title == "Yours")
        #expect(TVBrowseCopy.noPlaylistsTitle == "No playlists yet")
        #expect(TVBrowseCopy.noPlaylistsLine == "Playlists you make in Magpie or on your server show here.")
        #expect(TVBrowseCopy.playlistLine(lists[1]) == "40 songs")
        #expect(TVBrowseCopy.playlistLine(lists[3]) == "1 song")
        #expect(TVBrowseCopy.pageLine(kind: "Playlist", songs: 40, duration: 9_060) == "Playlist · 40 songs · 2 h 31 min")
        #expect(TVBrowseCopy.pageLine(kind: "Album", songs: 1, duration: 200) == "Album · 1 song · 3 min")
    }
}

@Suite struct TVSearchTests {
    /// Search reads only your library (`search3`), nothing else: no outside search, no requests (PD14). A blank
    /// query sends nothing. Nothing found says so in the plan's words.
    @Test func libraryOnly() async throws {
        let transport = MockTransport()
        let client = browseClient(transport)
        transport.stub(pathSuffix: "/rest/search3", body: subsonic(#","searchResult3":{"song":[{"id":"s1","title":"North","artist":"Sam","album":"A","duration":200}],"album":[{"id":"a1","name":"Northern","artist":"Sam","songCount":3,"duration":600}],"artist":[{"id":"r1","name":"Northside","albumCount":2}]}"#))
        #expect(try await TVLibrarySearch.run("   ", client: client) == nil)
        #expect(transport.requests.isEmpty)

        let found = try #require(try await TVLibrarySearch.run(" north ", client: client))
        #expect(found.songs.map(\.id) == ["s1"])
        #expect(found.albums.map(\.id) == ["a1"])
        #expect(found.artists.map(\.id) == ["r1"])
        // Apart from proving the session (ping, sign-in), the one read is search3.
        let paths = transport.requests.compactMap { $0.url?.path }
            .filter { !$0.hasSuffix("/rest/ping") && !$0.hasSuffix("/auth/login") }
        #expect(paths.count == 1)
        #expect(paths.allSatisfy { $0.hasSuffix("/rest/search3") })
        #expect(transport.requests.allSatisfy { $0.url?.host == "music.example" })
        let query = transport.requests.last.flatMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false) }
        #expect(query?.queryItems?.first { $0.name == "query" }?.value == "north")
        #expect(TVBrowseCopy.nothingFound("north") == "Nothing in your library for \u{201C}north\u{201D}")
        #expect(TVBrowseCopy.searchPrompt == "Search your library")
    }
}

/// Songs by title, as Navidrome's `/api/song?_sort=title` gives them, answered by offset; counts the reads.
private final class SongsByTitle: @unchecked Sendable {
    let titles: [String]
    private let reads = OSAllocatedUnfairLock<[ClosedRange<Int>]>(initialState: [])
    var ranges: [ClosedRange<Int>] { reads.withLock { $0 } }
    init(_ titles: [String]) { self.titles = titles }

    func answer(_ request: URLRequest) -> MockTransport.Response {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let start = Int(items.first { $0.name == "_start" }?.value ?? "0") ?? 0
        let end = Int(items.first { $0.name == "_end" }?.value ?? "0") ?? 0
        reads.withLock { $0.append(start...max(start, end - 1)) }
        let rows = titles.indices.filter { $0 >= start && $0 < end }
            .map { #"{"id":"s\#($0)","title":"\#(titles[$0])","artist":"Sam","album":"A","duration":200}"# }
        return MockTransport.Response(status: 200, body: Data("[\(rows.joined(separator: ","))]".utf8),
                                      headers: ["X-Total-Count": "\(titles.count)"])
    }
}

@Suite struct TVLetterRailTests {
    /// Choosing a letter on the rail finds its first offset with the phone's server-order seek (aligned blocks of eight of
    /// the server's own title order, never the whole list), then reads the page from there.
    @Test func jumpUsesServerOrderSeek() async throws {
        var titles = (0..<300).map { String(format: "Apple %03d", $0) }
        titles += (0..<300).map { String(format: "Mango %03d", $0) }
        titles += (0..<300).map { String(format: "Zebra %03d", $0) }
        let server = SongsByTitle(titles)
        let transport = MockTransport()
        let client = browseClient(transport)
        transport.stub(pathSuffix: "/api/song") { server.answer($0) }

        let songs = TVLetterList<Song>.songs(client, pageSize: 100)
        let offset = try await songs.offset(for: "M")
        #expect(offset == 300)
        // Round 45 LF (D710): the seek reads aligned blocks of eight (one request each), never one row a probe.
        let blocks = server.ranges.filter { $0.count == LetterNameBlocks.blockSize && $0.lowerBound % LetterNameBlocks.blockSize == 0 }
        #expect(blocks.count == server.ranges.count, "the seek reads aligned blocks of eight")
        #expect(Set(server.ranges.map(\.lowerBound)).count == server.ranges.count, "no block is read twice")
        #expect(server.ranges.count < 30, "about log2(900/8) blocks, never a page-through")

        let page = try await songs.page(offset)
        #expect(page.items.first?.title == "Mango 000")
        #expect(page.items.count == 100)
        #expect(page.next == 400)
        #expect(!page.end)
        // Past the end: the list's end.
        let lastPage = try await songs.page(800)
        #expect(lastPage.end)

        // Artists come whole from the server: the rail jumps within the list (articles ignored, as Navidrome files them).
        let artists = [Artist(id: "1", name: "Abba", albumCount: 1), Artist(id: "2", name: "The Beatles", albumCount: 1),
                       Artist(id: "3", name: "Cher", albumCount: 1)]
        #expect(TVLetterList<Artist>.index(of: "B", in: artists.map(\.name)) == 1)
        #expect(TVLetterList<Artist>.index(of: "D", in: artists.map(\.name)) == 2)
        #expect(songs.hasRail)
    }

    /// In Aurral only there is no native API (D386): Songs pages through search3 in the library's order, with no
    /// letter rail (no seek to offer), and never asks the native API.
    @Test func aurralSongsPageWithoutARail() async throws {
        let stub = StubAurralSubsonic()
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [stub.base]),
                                     credentials: NavidromeCredentials(username: "", password: ""), transport: stub,
                                     flavour: .aurral(username: StubAurralSubsonic.defaultUsername,
                                                      password: StubAurralSubsonic.defaultPassword))
        let songs = TVLetterList<Song>.songs(client, pageSize: 50)
        #expect(!songs.hasRail)
        let page = try await songs.page(0)
        #expect(page.items.map(\.id) == ["song:s1", "song:s2"])
        #expect(page.end)
        #expect(!stub.requests.contains { $0.url?.path.contains("/api/") == true })
        #expect(stub.methods.contains("search3"))
        #expect(TVLetterList<Album>.albums(client).hasRail)
    }
}

@Suite struct TVArtistPageTests {
    /// An artist page lists Albums, then Singles & EPs: a release of at most six songs under 30 minutes, the usual
    /// line for a single or EP, since the server's albums don't say which they are. Each newest first.
    @Test func albumsThenSinglesAndEPs() {
        let releases = [
            Album(id: "lp1", name: "First", artist: "Sam", year: 2019, songCount: 11, duration: 2_700),
            Album(id: "ep1", name: "Four", artist: "Sam", year: 2021, songCount: 4, duration: 960),
            Album(id: "lp2", name: "Second", artist: "Sam", year: 2023, songCount: 5, duration: 2_400),
            Album(id: "s1", name: "One", artist: "Sam", year: 2024, songCount: 1, duration: 210),
        ]
        let split = TVArtistReleases(releases)
        #expect(split.albums.map(\.id) == ["lp2", "lp1"])
        #expect(split.singlesAndEPs.map(\.id) == ["s1", "ep1"])
    }
}
