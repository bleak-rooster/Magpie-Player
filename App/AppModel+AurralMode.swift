import Foundation
import MagpieCore
import NavidromeKit

/// Round 29 E2 (owner, 2026-11-23, item 1 "do everything through Aurral"; Q2 "Hide them."; plan §2.6; D386, D387): the
/// feature gates for Aurral only. Every control works, is hidden, or says why, read from what the library server offers
/// (`LibraryCapabilities`, D369), never from the flavour itself (except Q2's choice, which is the owner's):
/// - **Hidden (no reason line, Q2):** Try, Keep, Let go and Finds (Library › Finds, Listen to the full song, Keep, Not
///   for me on a find, Home's Finish setting up card for Finds and Try, the car's Finds). `startScan` is never called
///   (Aurral scans itself; D's client refuses it before sending too).
/// - **Fallbacks:** Library › Songs pages through an empty `search3` (D's `AurralLibraryIT`: it lists every song) with no
///   letter index (no native A–Z list); the car's Songs reads them all (at most `aurralOnlyCarSongCap`) and puts them in
///   title order on the phone; Library › Artists lists album artists (`getArtists`: no native list of every artist);
///   a genre page lists its albums from the Subsonic list (D144's fallback) and its sort and filter hide.
/// - **Hidden where it can't work:** the libraries list (Aurral keeps one library), Recently added without `newest`.
/// Navidrome (with Aurral) is unchanged: every gate reads as before.
extension AppModel {
    /// What the library server offers. The flavour's own gates (D369); the extensions don't change any of these.
    var libraryGates: LibraryCapabilities {
        isAurralOnly ? .aurral(extensions: []) : .navidrome(extensions: [])
    }

    /// D387 (Q2): Try, Keep, Let go and Finds are hidden in Aurral only, with no reason line.
    var hidesFindsAndTries: Bool { isAurralOnly }

    /// D386: Library › Songs' letter index (a native A–Z list).
    var libraryOffersLetterIndex: Bool { libraryGates.nativeFilters }

    /// D386: a genre page's sort and filter (the native album list, round 15 C4).
    var libraryOffersGenreSort: Bool { libraryGates.nativeFilters }

    /// D386: Library's Recently added grid (`getAlbumList2?type=newest`; Aurral 3.0.1 answers it, D's IT).
    var libraryOffersRecentlyAdded: Bool { libraryGates.supports(.newest) }

    /// D386: several libraries to list and scope to (Navidrome's; Aurral keeps one).
    var libraryListsLibraries: Bool { libraryGates.multipleLibraries }

    /// D386: Settings' libraries list is hidden ("Aurral keeps one library.").
    var navidromeLibrariesHidden: Bool { !libraryListsLibraries }

    /// D387: Home's Finish setting up card (Try and Finds set-up) never shows in Aurral only.
    var homeShowsFinishSettingUp: Bool { !hidesFindsAndTries && showsFinishSettingUp }

    /// D374, D385: in Aurral only only a static playlist (`shared:`) is ever edited, never a flow (`flow:`) or anything
    /// else, whoever Aurral names as its owner (the edit's own-playlist check still runs).
    func aurralOnlyNeverEdits(_ playlist: Playlist) -> Bool {
        isAurralOnly && !playlist.id.hasPrefix("shared:")   // AurralLibraryMethod's edit-id rule, as the app sees it
    }

    // MARK: - Library › Songs and the car's Songs (D386)

    /// The car's Songs read at most this many songs in Aurral only (four `search3` pages of 500).
    nonisolated static let aurralOnlyCarSongCap = 2_000
    nonisolated static let aurralOnlySongPage = 500

    /// Library › Songs in Aurral only: the library's songs in its own order from `start`, through an empty `search3`
    /// (songs only). A short page is the end.
    func aurralOnlySongsWindow(from start: Int) async throws -> PagedRead<Song> {
        let size = Self.songsPageSize
        let songs = try await request {
            try await $0.search("", songCount: size, albumCount: 0, artistCount: 0, songOffset: start)
        }.songs
        return PagedRead(items: songs, next: start + size, end: songs.count < size)
    }

    /// The car's Songs in Aurral only: every song (at most `aurralOnlyCarSongCap`), each once, in the library's order;
    /// the car puts them in title order.
    func aurralOnlyAllSongs() async throws -> [Song] {
        var all: [Song] = [], seen = Set<String>(), offset = 0
        let size = Self.aurralOnlySongPage
        while offset < Self.aurralOnlyCarSongCap {
            let page = try await request { [offset] in
                try await $0.search("", songCount: size, albumCount: 0, artistCount: 0, songOffset: offset)
            }.songs
            all += page.filter { seen.insert($0.id).inserted }
            if page.count < size { break }
            offset += size
        }
        return Array(all.prefix(Self.aurralOnlyCarSongCap))
    }
}

// RED stubs (fix round 1)
extension AppModel {
    var librarySourceFooterLines: [String] { [] }
    nonisolated static func homeShowsSignedOutBanner(block: LibraryBlock?, feed: Loadable<HomeLoad>) -> Bool { block == .signedOut }
    nonisolated static func homeSections(_ sections: [HomeSection], offersRecentlyAdded: Bool) -> [HomeSection] { sections }
}

/// Round 29 E2: the words (plan §8, final; British).
enum AurralModeCopy {
    /// Where a libraries list would be (Settings may name the service).
    static let oneLibrary = "Aurral keeps one library."
    static let moreSongsInSearch = ""
    /// B's non-admin hint's symbol (text plus a symbol, never colour alone).
    static let hintSymbol = "info.circle"
    /// Home's signed-out line's symbol (E1's D378 line, `BrowseErrorCopy.signedOut`).
    static let signedOutSymbol = "person.crop.circle.badge.exclamationmark"
}
