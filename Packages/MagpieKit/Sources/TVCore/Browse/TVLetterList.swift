import Foundation
import MagpieCore
import NavidromeKit

/// Round 32 T2 (owner, 2026-12-06): a server-paged list with a letter rail (plan §5.6; D469). `LibraryPager` stays in
/// Search, which the TV may not link (PD10, D455), so the TV pages its Songs and Albums here against NavidromeKit, as
/// the phone's `AppModel+LetterIndex` does: a window read from any offset of the server's own order, and a letter's
/// first offset found by `LetterIndex.seek` (single-row reads, about 2·log2 of the count; D424, D425).
public struct TVLetterList<Item: Sendable>: Sendable {
    public struct Page: Sendable {
        public var items: [Item]
        /// The offset of the next page.
        public var next: Int
        /// No more after this page.
        public var end: Bool
    }

    public let pageSize: Int
    /// Whether the list offers a letter rail (not Songs in Aurral only, which has no seek; D386).
    public var hasRail = true
    let read: @Sendable (_ start: Int, _ size: Int) async throws -> Page
    let seek: @Sendable (_ letter: String) async throws -> Int
    /// Round 44 L1 (D699): the first offset sorting after Z (other scripts, emoji), for "#"'s second run; nil where the
    /// list has none to find (then "#" is only the run before A).
    var seekPastZ: (@Sendable () async throws -> Int)?

    /// The page from `start`.
    public func page(_ start: Int) async throws -> Page { try await read(max(0, start), pageSize) }

    /// The first offset filed at or after `letter` in the server's order.
    public func offset(for letter: String) async throws -> Int { try await seek(letter) }

    /// Round 44 L1 (D699): the first offset of a seek rank (`LetterFilter.seekRanks`): a letter's, or after Z's.
    public func offset(forRank rank: Int) async throws -> Int {
        if rank >= LetterFilter.pastZ { return try await seekPastZ?() ?? Int.max / 4 }
        return try await seek(LetterIndex.letters[min(max(rank, 0), 26)])
    }

    /// Round 32 TV security fix round (M1; D454): the offset after a page from `start`; nil when it would pass
    /// `Int.max` (a hostile total or offset), which the readers treat as the list's end.
    static func after(_ start: Int, _ size: Int) -> Int? {
        let (next, overflow) = start.addingReportingOverflow(size)
        return overflow ? nil : next
    }

    /// The empty last page an overflowing offset gets.
    static func ended(at start: Int) -> Page { Page(items: [], next: start, end: true) }
}

extension TVLetterList where Item == Song {
    /// Songs by title (`/api/song?_sort=title`, which keeps articles); the seek reads `songTitle(at:)`. In Aurral only
    /// (no native API, D386) the library's order through `search3` with an empty query, as the phone does, and no rail.
    public static func songs(_ client: NavidromeClient, pageSize: Int = 100) -> TVLetterList<Song> {
        if client.flavour.isAurral {
            return TVLetterList(pageSize: pageSize, hasRail: false, read: { start, size in
                guard let next = after(start, size) else { return ended(at: start) }
                let songs = try await client.search("", songCount: size, albumCount: 0, artistCount: 0, songOffset: start).songs
                return Page(items: songs, next: next, end: songs.count < size)
            }, seek: { _ in throw NavidromeError.notOnThisServer })
        }
        return TVLetterList(pageSize: pageSize, read: { start, size in
            guard let next = after(start, size) else { return ended(at: start) }
            let page = try await client.songsPage(start: start, end: next, sort: "title")
            return Page(items: page.songs, next: next, end: next >= page.total)
        }, seek: { letter in
            let total = try await client.songTitle(at: 0).total
            return try await LetterIndex.seek(letter, total: total) { try await client.songTitle(at: $0).title }
        }, seekPastZ: {
            let total = try await client.songTitle(at: 0).total
            return try await LetterIndex.seekPastZ(total: total) { try await client.songTitle(at: $0).title }
        })
    }
}

extension TVLetterList where Item == Album {
    /// Albums A–Z (`getAlbumList2?type=alphabeticalByName`, Navidrome's articles dropped); a short page is the end.
    public static func albums(_ client: NavidromeClient, pageSize: Int = 60) -> TVLetterList<Album> {
        TVLetterList(pageSize: pageSize, read: { start, size in
            guard let next = after(start, size) else { return ended(at: start) }
            let albums = try await client.albumList(.alphabeticalByName, size: size, offset: start)
            return Page(items: albums, next: next, end: albums.count < size)
        }, seek: { letter in
            try await LetterIndex.seek(letter, total: nil, ignoringArticles: LetterIndex.navidromeArticles) {
                try await client.albumList(.alphabeticalByName, size: 1, offset: $0).first?.name
            }
        }, seekPastZ: {
            try await LetterIndex.seekPastZ(total: nil, ignoringArticles: LetterIndex.navidromeArticles) {
                try await client.albumList(.alphabeticalByName, size: 1, offset: $0).first?.name
            }
        })
    }
}

extension TVLetterList {
    /// A list the server gives whole (Artists): the index of `letter`'s first run, else the nearest letter after it,
    /// else before (`LetterIndex.target`), with Navidrome's articles ignored as it files artists.
    public static func index(of letter: String, in names: [String]) -> Int? {
        let sections = LetterIndex.sections(names, ignoringArticles: LetterIndex.navidromeArticles) { $0 }
        return LetterIndex.target(letter, in: sections)?.range.lowerBound
    }
}
