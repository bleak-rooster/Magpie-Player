import Foundation
import MagpieCore
import NavidromeKit
import Search

/// Round 44 L1 (owner, 2026-12-21; D697): where each letter starts in Library › Songs' and Albums' server order is found
/// in the background (`LetterPositionCache`: at most four seeks at once, the pressed letter first), kept per list,
/// account, library scope and length for the session.
///
/// Round 47 A2 (owner, 2026-12-29: "you move to the position that has that letter then you can scroll up or down in the
/// alphabet"; D719, D721, D725): a letter jumps again. Songs and Albums are one `LetterWindow` each, which opens at the
/// pressed letter's kept start (one page read) and reads earlier pages as the listener scrolls up, later ones as they
/// scroll down. Nothing is filtered (D696's letter filter is gone from the phone).
extension AppModel {
    /// The letter-start cache of a server-paged list (`kind` "songs" or "albums"; `total` as the list knows it).
    func letterPositionCache(kind: String, total: Int?) -> LetterPositionCache {
        let key = letterKey(kind: kind, total: total)
        let names = letterNames(kind: kind, total: total)
        return letterPositions.cache(for: key) { [self] in
            // Fix round 1 (M1): the seek uses these very names, so the straggler forget clears what it reads.
            LetterPositionCache(key: key, names: names) { rank in
                if kind == "songs" {
                    guard await self.libraryOffersLetterIndex else { throw NavidromeError.notOnThisServer }   // D386
                    return try await names.offset(forRank: rank, usesTotal: true)
                }
                return try await names.offset(forRank: rank, usesTotal: false, ignoringArticles: LetterIndex.navidromeArticles)
            }
        }
    }

    private func letterKey(kind: String, total: Int?) -> LetterPositionCache.Key {
        let scope = (libraryScope ?? []).map(String.init).joined(separator: ",")
        return LetterPositionCache.Key(kind: kind, account: navidromeScope ?? "", scope: scope, total: total)
    }

    /// Round 45 LF (owner, 2026-12-22; D709, D710): the names every seek of a list reads through, in aligned blocks of eight
    /// a request and kept for the list (the scan's 27 seeks, the pressed letter and a jump by letter share them), so a
    /// large library's scan stays far under a Magpie server's 1,200 requests a minute instead of tripping its 429.
    /// `total`: the list's length as the caller knows it; a different one than the names last saw clears them (I1).
    func letterNames(kind: String, total: Int?) -> LetterNameBlocks {
        letterPositions.names(for: letterKey(kind: kind, total: total)) { [self] in
            let size = LetterNameBlocks.blockSize
            return kind == "songs"
                ? LetterNameBlocks { start in
                    let block = try await self.request { try await $0.songTitles(from: start, count: size) }
                    return .init(names: block.titles, total: block.total)
                }
                : LetterNameBlocks { start in
                    .init(names: try await self.request { try await $0.albumNames(from: start, count: size) }, total: nil)
                }
        }
    }

    /// The first song offset at or after the letter of `rank` (27: after Z) in title order.
    func songOffset(forRank rank: Int) async throws -> Int {
        guard libraryOffersLetterIndex else { throw NavidromeError.notOnThisServer }   // Round 29 E2 (D386): no A–Z list
        return try await letterNames(kind: "songs", total: nil).offset(forRank: rank, usesTotal: true)
    }

    /// The first album offset at or after the letter of `rank` (27: after Z) in Navidrome's album order (articles dropped).
    func albumOffset(forRank rank: Int) async throws -> Int {
        try await letterNames(kind: "albums", total: nil).offset(forRank: rank, usesTotal: false, ignoringArticles: LetterIndex.navidromeArticles)
    }

    /// Round 47 A2 (D721, D725): Library › Songs as one window a letter jumps into. `first`: the first page, already read
    /// by the screen (it says how long the list is, which the positions are kept by, D697), handed back for the window's
    /// own first read so it isn't asked for twice; any later read of offset 0 asks the server.
    func songsLetterWindow(first: PagedRead<Song>) -> LetterWindow<Song> {
        let handed = HandedPage(first)
        return LetterWindow(pageSize: Self.songsPageSize, articles: [],
                            cache: letterPositionCache(kind: "songs", total: first.total),
                            name: \.title, id: \.id, leadPage: true) { [self] offset in
            if offset == 0, let page = handed.take() {
                return LetterPage(items: page.items, next: page.next, end: page.end, total: page.total)
            }
            let page = try await songsWindow(from: offset)
            return LetterPage(items: page.items, next: page.next, end: page.end, total: page.total)
        }
    }

    /// Round 47 A2 (D721, D725): Library › Albums as one window a letter jumps into (Navidrome's album order, articles
    /// dropped; a short page is the end, no total).
    func albumsLetterWindow() -> LetterWindow<Album> {
        LetterWindow(pageSize: Self.albumsPageSize, articles: LetterIndex.navidromeArticles,
                     cache: letterPositionCache(kind: "albums", total: nil),
                     name: \.name, id: \.id, leadPage: true) { [self] offset in
            let page = try await albumsWindow(from: offset)
            return LetterPage(items: page.items, next: page.next, end: page.end, total: page.total)
        }
    }
}

/// A first page read once, handed over once.
@MainActor private final class HandedPage<Item> {
    private var page: PagedRead<Item>?
    init(_ page: PagedRead<Item>) { self.page = page }
    func take() -> PagedRead<Item>? {
        defer { page = nil }
        return page
    }
}
