import AurralKit
import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Requests
import Testing
@testable import Magpie

/// Round 29 E2 (owner, 2026-11-23, item 1; Q2 "Hide them."; D386, D387): every feature in Aurral only works, is hidden,
/// or says why. Try, Keep, Let go and Finds are hidden (no reason line); `startScan` is never sent; Library › Songs pages
/// through an empty `search3` (D's IT: it lists every song) without the letter index; the genre sort and filter hide
/// (Genres still lists and plays); scrobbles go to Aurral and a find is never scrobbled (D29, fails closed).
@MainActor @Suite(.serialized) final class AurralModeFeaturesAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    private func withLidarr() throws {
        try f.lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key"))
    }

    /// D387 (Q2): every entry point of Try, Keep, Let go and Finds is hidden in Aurral only, even with Lidarr saved and
    /// a library trial or a find on its way in the runner's list; nothing says why.
    @Test func aurralOnly_findsTryKeepLetGoHidden() async throws {
        try withLidarr()
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let find = Song(id: "song:1", title: "Lullaby", artist: "Low", album: "Things", duration: 200)
        model.findsIdentity.markLanded(find.id)
        #expect(model.hidesFindsAndTries)
        #expect(!model.libraryRows(carPlay: false).contains(.finds))
        #expect(!model.libraryRows(carPlay: true).contains(.finds))
        #expect(model.findsSetup == nil, "no Finds set-up in Aurral only")
        #expect(model.findsShelf().newFinds.isEmpty && model.findsShelf().finds.isEmpty)
        #expect(model.libraryTrials.isEmpty)
        #expect(model.carPlayFinds == nil)
        #expect(model.libraryActions == .hidden, "no Try or Add on outside songs and albums")
        #expect(!model.outsideSongMenuAvailable)
        #expect(!model.homeShowsFinishSettingUp, "no Finds or Try set-up card on Home")
        let links = NowPlayingLinks.resolve(find, offline: false, catalog: nil)
        let items = model.nowPlayingMoreItems(find, lyricsMode: false, links: links)
        #expect(items.keep == nil && items.notForMe == nil, "no Keep or Not for me on Now Playing")
        #expect(!model.carPlayMayKeep(songId: find.id))
        await #expect(throws: RequestRunner.KeepError.self) { _ = try await model.keepFind(RequestID()) }
        // Navidrome (with Aurral) keeps them (the same Lidarr).
        #expect(!(try await f.navidromeWithAurral()).hidesFindsAndTries)
    }

    /// D387: `startScan` is never called in Aurral only (Aurral scans itself): the Finds and Keep scans send nothing.
    @Test func aurralOnly_noStartScan() async throws {
        try withLidarr()
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(await model.scanArtistFolder("/music/Low") == false)
        await #expect(throws: (any Error).self) { try await model.rescanMoved(from: "/finds/Low", to: "/music/Low") }
        #expect(!f.library.methods.contains("startScan"))
        #expect(f.navidromeAsked == 0)
    }

    /// D386: Library › Songs reads every song through an empty `search3`, page by page, with no letter index (no
    /// native A–Z list); the car's Songs reads them too, put in title order on the phone.
    @Test func aurralOnly_songsRowFallback() async throws {
        f.library.setSongs((0..<5).map { .init(id: "song:\($0)", title: ["Zebra", "apple", "Mango", "banana", "Kiwi"][$0]) })
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(model.libraryRows.contains(.songs))
        #expect(!model.libraryOffersLetterIndex)
        let page = try await model.songsWindow(from: 0)
        #expect(page.items.count == 5 && page.end, "a short page is the end")
        let search = try #require(f.library.requests.last { $0.url?.path.hasSuffix("/rest/search3") == true })
        let query = URLComponents(url: search.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "query" }?.value == "")
        #expect(query.first { $0.name == "artistCount" }?.value == "0" && query.first { $0.name == "albumCount" }?.value == "0")
        await #expect(throws: NavidromeError.notOnThisServer) { _ = try await model.songOffset(forLetter: "K") }
        #expect(!f.library.methods.contains { $0 != "search3" && !["ping", "getUser", "getOpenSubsonicExtensions"].contains($0) })
        #expect(f.navidromeAsked == 0)
    }

    /// D386: the genre sort and filter hide where the library has no native lists; a genre page still lists its
    /// albums (the Subsonic list, D144's fallback) and plays. Recently added shows only with `newest`.
    @Test func aurralOnly_genreSortHidden() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(!model.libraryOffersGenreSort)
        #expect(model.libraryOffersRecentlyAdded, "Aurral 3.0.1 answers `newest` (D's IT)")
        #expect(!model.libraryListsLibraries)
        #expect(AppModel.nativeListUnsupported(NavidromeError.notOnThisServer), "the Subsonic list, never an error")
        await #expect(throws: NavidromeError.notOnThisServer) { _ = try await model.serverGenreAlbums() }
        #expect(model.libraryRows.contains(.genres))
        #expect(f.navidromeAsked == 0)
        let navidrome = try await f.navidromeWithAurral()
        #expect(navidrome.libraryOffersGenreSort && navidrome.libraryOffersLetterIndex && navidrome.libraryListsLibraries)
    }

    /// D386 (E1's D378): with no Navidrome account, Settings › Navidrome offers Connect Navidrome only; the choice says
    /// why Navidrome (with Aurral) can't be picked.
    @Test func aurralOnly_noNavidromeShowsConnect() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(!model.hasNavidromeAccount && model.mirrorNavidromeClient == nil)
        #expect(model.libraryChoice?.navidrome == .needsNavidromeAccount)
        #expect(model.navidromeLibrariesHidden, "Aurral keeps one library")
        await #expect(throws: NavidromeError.notOnThisServer) { _ = try await model.navidromeLibraries() }
        // Fix round 1 (M1): Settings › Aurral › Your library says so, as a second footer line, in Aurral only.
        #expect(model.librarySourceFooterLines.last == "Aurral keeps one library.")
        #expect(model.librarySourceFooterLines.count == 2)
        let other = AurralOnlyFixture()
        defer { other.clean() }
        let navidrome = try await other.navidromeWithAurral()
        defer { navidrome.signOut() }
        #expect(!navidrome.librarySourceFooterLines.contains("Aurral keeps one library."))
    }

    /// Round 29 P (E2 m1): Navidrome (with Aurral 2.13): the choice shows (Aurral only dimmed) with no footer lines, so
    /// Settings › Aurral › Your library draws no footer block (the view's `if !lines.isEmpty`).
    @Test func librarySourceFooter_noLinesOnAurral213() async throws {
        f.aurral.useAurral213()
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        #expect(model.libraryChoice?.aurralOnly == .needsAurral3)
        #expect(model.librarySourceFooterLines.isEmpty)
    }

    /// Fix round 1 (M2): one Sign In Again on Home: the banner steps aside while Home's own failure offers it.
    @Test func homeBanner_oneSignInAgain() {
        typealias Feed = Loadable<HomeLoad>
        #expect(AppModel.homeShowsSignedOutBanner(block: .signedOut, feed: .loaded(HomeLoad())))
        #expect(AppModel.homeShowsSignedOutBanner(block: .signedOut, feed: Feed.loading))
        #expect(!AppModel.homeShowsSignedOutBanner(block: .signedOut, feed: .failed(BrowseErrorCopy.signedOut)))
        #expect(AppModel.homeShowsSignedOutBanner(block: .signedOut, feed: .failed("Something else")))
        #expect(!AppModel.homeShowsSignedOutBanner(block: nil, feed: .loaded(HomeLoad())))
        #expect(!AppModel.homeShowsSignedOutBanner(block: .awaitingConsent, feed: .loaded(HomeLoad())))
    }

    /// Fix round 1 (M5): Home's Recently added follows the library's `newest` too.
    @Test func homeRecentlyAdded_followsNewest() {
        let sections: [HomeSection] = [.greeting, .recentlyAdded, .favourites]
        #expect(AppModel.homeSections(sections, offersRecentlyAdded: false) == [.greeting, .favourites])
        #expect(AppModel.homeSections(sections, offersRecentlyAdded: true) == sections)
    }

    /// Fix round 1 (M4): pull to refresh on a page in Aurral only asks no scan (no status, no `startScan`): one reload.
    @Test func aurralOnly_pageRefreshScansNothing() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var reloads = 0
        let outcome = await model.refreshPage(coverArtIds: [], reload: { reloads += 1 }, sleep: { _ in })
        #expect(!outcome.scanned && outcome.reloads == 1 && reloads == 1)
        #expect(!f.library.methods.contains("getScanStatus") && !f.library.methods.contains("startScan"))
    }

    /// Plan §2.6: a play is scrobbled to Aurral's `/rest` (Aurral records it), never to Navidrome.
    @Test func aurralOnly_scrobbleGoesToAurral() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        defer { model.signOut() }
        let before = f.navidromeAsked
        try await model.scrobbles.scrobble(Song(id: "song:1", title: "Lullaby", artist: "Low", album: "Things", duration: 200),
                                           submission: true, at: nil)
        #expect(f.library.methods.contains("scrobble"))
        #expect(f.navidromeAsked == before)
    }

    /// D29 (fails closed): a song the finds identity calls a find is never scrobbled, in Aurral only too.
    @Test func aurralOnly_findsNeverScrobbled() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.findsIdentity.markLanded("song:2")
        try await model.scrobbles.scrobble(Song(id: "song:2", title: "Sunday", artist: "Low", album: "Things", duration: 200),
                                           submission: true, at: nil)
        #expect(!f.library.methods.contains("scrobble"))
    }

    /// The round's four setups (Navidrome alone; + Lidarr; + Aurral; all): every E2 gate is as before.
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func fourSetups_aurralModeGates(_ lidarr: Bool, _ aurral: Bool) async throws {
        if lidarr { try withLidarr() }
        let model = f.makeModel()
        try await model.signIn(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        defer { model.signOut() }
        if aurral {
            _ = try await model.connectAurral(base: f.aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
        }
        #expect(!model.hidesFindsAndTries)
        #expect(model.libraryOffersLetterIndex && model.libraryOffersGenreSort && model.libraryOffersRecentlyAdded)
        #expect(model.libraryListsLibraries && !model.navidromeLibrariesHidden)
        #expect(model.outsideSongMenuAvailable == lidarr)
        #expect(f.library.requests.isEmpty, "no Aurral library call outside Aurral only")
    }
}

/// Round 29 E2 (plan §7.2): E2's checks in E1's Aurral-only matrix (`AurralOnlyMatrix.checks`), run in every cell
/// (± Navidrome, ± Lidarr, online, automatic offline, Offline mode): Try, Keep, Let go and Finds never appear, the
/// native-only rows hide or fall back, and Discover is Aurral's own list online (nothing asked offline); Navidrome hears
/// nothing.
@MainActor enum AurralModeMatrix {
    static var checks: [(name: String, check: AurralOnlyMatrix.Check)] {
        [("E2 hidden and explained", { model, _, cell in
            #expect(model.hidesFindsAndTries, "\(cell)")
            for carPlay in [false, true] { #expect(!model.libraryRows(carPlay: carPlay).contains(.finds), "\(cell)") }
            #expect(model.libraryActions == .hidden && !model.outsideSongMenuAvailable, "\(cell)")
            #expect(model.carPlayFinds == nil && model.libraryTrials.isEmpty, "\(cell)")
            #expect(!model.homeShowsFinishSettingUp, "\(cell)")
            #expect(!model.libraryOffersLetterIndex && !model.libraryOffersGenreSort && !model.libraryListsLibraries, "\(cell)")
         }),
         ("E2 Discover from Aurral", { model, f, cell in
            AurralModeItems.seed(f)
            // Fix round 1 (M7): the state is the cell's, as its set-up made it (asserted, never forced).
            #expect(model.isOffline == (cell.state != .online), "\(cell)")
            #expect(model.isForcedOffline == (cell.state == .manual), "\(cell)")
            let before = f.navidromeAsked, asked = f.library.requests.count
            await model.refreshDiscover(force: true)
            let rows = try await model.discoverPlaylists()
            if cell.state == .online {
                #expect(rows.map(\.id) == ["flow:f1", "shared:p5"], "\(cell)")
            } else {
                #expect(rows.isEmpty && f.library.requests.count == asked, "\(cell): offline asks nothing")
            }
            #expect(f.navidromeAsked == before, "\(cell)")
         })]
    }
}
