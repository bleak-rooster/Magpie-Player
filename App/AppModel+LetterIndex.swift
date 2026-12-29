import Foundation
import MagpieCore
import NavidromeKit
import Search

/// One read of a server-paged list: the items from `offset`, where the next read starts, and whether that was the end.
struct PagedRead<Item> {
    var items: [Item]
    var next: Int
    var end: Bool
    /// Round 44 L1 (D697): how many items the whole list has, when the read says (songs do).
    var total: Int?
}

extension PagedRead: Sendable where Item: Sendable {}

/// The A–Z index over the server-paged lists (priority round P2): Library › Songs and Albums read a window from any
/// offset, and a letter's first offset is found by binary search over the server's own sort
/// (`LetterIndex.seek`), so a jump never pages through everything before it. Round 47 A2 (D725): the window is a
/// `LetterWindow` (`AppModel+LetterJump.swift`).
///
/// Verified on the dev Navidrome (0.64): `/api/song?_sort=title` orders by the folded title (case and diacritics off,
/// "œ" as "oe", digits and most symbols first, other scripts after "z") and keeps leading articles; `order_title=d`
/// filters by prefix but gives no offset, so the seek reads single rows instead (about log2 of the song count).
/// `getAlbumList2?type=alphabeticalByName` orders albums with Navidrome's default articles dropped ("The Cat Is Out"
/// under C), so albums are sectioned the same way.
extension AppModel {
    /// Albums per page of Library › Albums.
    static let albumsPageSize = 60

    /// Songs in title order from server offset `start`.
    func songsWindow(from start: Int) async throws -> PagedRead<Song> {
        if isAurralOnly { return try await aurralOnlySongsWindow(from: start) }   // Round 29 E2 (D386)
        let end = start + Self.songsPageSize
        let page = try await request { try await $0.songsPage(start: start, end: end, sort: "title") }
        return PagedRead(items: page.songs, next: end, end: end >= page.total, total: page.total)
    }

    /// Albums A–Z from offset `start`. A short page is the end.
    func albumsWindow(from start: Int) async throws -> PagedRead<Album> {
        let size = Self.albumsPageSize
        let albums = try await request { try await $0.albumList(.alphabeticalByName, size: size, offset: start) }
        return PagedRead(items: albums, next: start + size, end: albums.count < size)
    }

    /// The first song offset at or after `letter` in title order. Round 45 LF (D710): through the list's shared names.
    func songOffset(forLetter letter: String) async throws -> Int {
        guard libraryOffersLetterIndex else { throw NavidromeError.notOnThisServer }   // Round 29 E2 (D386): no A–Z list
        return try await letterNames(kind: "songs", total: nil).offset(forRank: LetterIndex.letters.firstIndex(of: letter) ?? 0, usesTotal: true)
    }

    /// The first album offset at or after `letter` in Navidrome's album order (articles dropped).
    func albumOffset(forLetter letter: String) async throws -> Int {
        try await letterNames(kind: "albums", total: nil).offset(forRank: LetterIndex.letters.firstIndex(of: letter) ?? 0, usesTotal: false,
                                                      ignoringArticles: LetterIndex.navidromeArticles)
    }
}
