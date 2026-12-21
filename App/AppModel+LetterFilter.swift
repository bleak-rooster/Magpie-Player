import Foundation
import MagpieCore
import NavidromeKit
import Search

/// Round 44 L1 (owner, 2026-12-21; D697, D698): the A–Z bar over Library › Songs and Albums shows one letter alone. Where
/// each letter starts in the server's order is found in the background (`LetterPositionCache`: at most four seeks at once,
/// the pressed letter first), kept per list, account, library scope and length for the session, and a letter is then one
/// page read from its start (`PagedLetterFilter`).
extension AppModel {
    /// The letter-start cache of a server-paged list (`kind` "songs" or "albums"; `total` as the list knows it).
    func letterPositionCache(kind: String, total: Int?) -> LetterPositionCache {
        let scope = (libraryScope ?? []).map(String.init).joined(separator: ",")
        let key = LetterPositionCache.Key(kind: kind, account: navidromeScope ?? "", scope: scope, total: total)
        return letterPositions.cache(for: key) { [self] in
            LetterPositionCache(key: key) { rank in
                kind == "songs" ? try await self.songOffset(forRank: rank) : try await self.albumOffset(forRank: rank)
            }
        }
    }

    /// The first song offset at or after the letter of `rank` (27: after Z) in title order.
    func songOffset(forRank rank: Int) async throws -> Int {
        guard libraryOffersLetterIndex else { throw NavidromeError.notOnThisServer }   // Round 29 E2 (D386): no A–Z list
        let total = try await request { try await $0.songTitle(at: 0) }.total
        let nameAt: @Sendable (Int) async throws -> String? = { offset in
            try await self.request { try await $0.songTitle(at: offset) }.title
        }
        if rank >= LetterFilter.pastZ { return try await LetterIndex.seekPastZ(total: total, nameAt: nameAt) }
        return try await LetterIndex.seek(LetterIndex.letters[min(max(rank, 0), 26)], total: total, nameAt: nameAt)
    }

    /// The first album offset at or after the letter of `rank` (27: after Z) in Navidrome's album order (articles dropped).
    func albumOffset(forRank rank: Int) async throws -> Int {
        let articles = LetterIndex.navidromeArticles
        let nameAt: @Sendable (Int) async throws -> String? = { offset in
            try await self.request { try await $0.albumList(.alphabeticalByName, size: 1, offset: offset) }.first?.name
        }
        if rank >= LetterFilter.pastZ { return try await LetterIndex.seekPastZ(total: nil, ignoringArticles: articles, nameAt: nameAt) }
        return try await LetterIndex.seek(LetterIndex.letters[min(max(rank, 0), 26)], total: nil, ignoringArticles: articles,
                                          nameAt: nameAt)
    }

    /// One letter of Library › Songs, read within its offsets.
    func songsLetterFilter(total: Int?) -> PagedLetterFilter<Song> {
        PagedLetterFilter(cache: letterPositionCache(kind: "songs", total: total), articles: [], name: \.title, id: \.id) { [self] offset in
            let page = try await songsWindow(from: offset)
            return LetterPage(items: page.items, next: page.next, end: page.end)
        }
    }

    /// One letter of Library › Albums, read within its offsets.
    func albumsLetterFilter() -> PagedLetterFilter<Album> {
        PagedLetterFilter(cache: letterPositionCache(kind: "albums", total: nil), articles: LetterIndex.navidromeArticles,
                          name: \.name, id: \.id) { [self] offset in
            let page = try await albumsWindow(from: offset)
            return LetterPage(items: page.items, next: page.next, end: page.end)
        }
    }
}
