import Foundation
import Search
import Testing

/// Round 30 F fix round 1 (owner item 13, 2026-11-30; D425): a real library's A–Z order is the server's, not ours.
/// Navidrome sorts albums by a sort name: its sort tag when there is one, leading articles dropped, lower case, accents
/// folded, and leading quotes, brackets and Spanish marks ("¡", "¿", "“") dropped. So "¡Forward, Russia!" sits among
/// the F's while its own letter is "#" (rank 27, after Z), and "(What's the Story)" among the W's (rank 0). A seek that
/// trusts every probe's rank lands before the letter when a probe hits such an album, and the list showed "#".
struct LetterIndexServerOrderTests {
    /// Navidrome's sort key, as modelled from its sanitising: sort tag, leading marks, articles, case, accents.
    static func serverKey(_ name: String, sortName: String?) -> String {
        let s = (sortName ?? name).drop { "“”‘’'\"([{¡¿ ".contains($0) }
        let plain = String(LetterIndex.sortName(String(s), ignoringArticles: LetterIndex.navidromeArticles))
        return plain.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// 12 albums a letter, plus the names a real library has, in the server's order.
    static let albums: [String] = {
        var rows: [(String, String?)] = (1...9).map { ("\($0)0 Days", nil) }
        for c in UInt8(ascii: "A")...UInt8(ascii: "Z") {
            rows += (1...12).map { (String(format: "%@ane %02d", String(UnicodeScalar(c)), $0), nil) }
        }
        rows += [("The Beatles", nil), ("a-ha Hunting High and Low", nil), ("Ágætis byrjun", nil), ("10cc", nil),
                 ("bjork post", nil), ("¡Forward, Russia!", nil), ("“Heroes”", nil), ("¿Quién Será?", nil),
                 ("¡Viva la Vida!", nil), ("(What's the Story) Morning Glory?", nil), ("[Mirror Ball]", nil),
                 ("\"Kids\"", nil), ("'74 Jailbreak", nil), ("Magical Mystery Tour", "Beatles Magical Mystery Tour")]
        return rows.sorted { serverKey($0.0, sortName: $0.1) < serverKey($1.0, sortName: $1.1) }.map(\.0)
    }()

    /// The albums whose sort tag differs from their name.
    static let sortNames = ["Magical Mystery Tour": "Beatles Magical Mystery Tour"]

    /// Where a jump to `letter` should start: the first album the server sorts at or after the letter that is filed
    /// under a letter itself (one filed under "#" for a mark the server ignores doesn't count), else the end.
    static func expected(_ letter: String, in albums: [String] = albums) -> Int {
        let wanted = LetterIndex.letters.firstIndex(of: letter) ?? 0
        return albums.firstIndex { name in
            let r = LetterIndex.rank(name, LetterIndex.navidromeArticles)
            let server = LetterIndex.rank(serverKey(name, sortName: sortNames[name]))
            return (1...26).contains(r) && server >= wanted
        } ?? albums.count
    }

    @Test(arguments: [true, false])
    func everyLetterSeeksToItsFirstAlbumInTheServersOrder(knownTotal: Bool) async throws {
        let albums = Self.albums
        @Sendable func at(_ i: Int) async -> String? { i >= 0 && i < albums.count ? albums[i] : nil }
        for letter in LetterIndex.letters.dropFirst() {
            let found = try await LetterIndex.seek(letter, total: knownTotal ? albums.count : nil,
                                                   ignoringArticles: LetterIndex.navidromeArticles, nameAt: at)
            #expect(found == Self.expected(letter),
                    "\(letter): \(found) (\(found < albums.count ? albums[found] : "end")), not \(Self.expected(letter))")
        }
        #expect(try await LetterIndex.seek("#", total: albums.count, nameAt: at) == 0)
    }

    /// The same over libraries of other sizes (a probe meets different names), with and without a known total.
    @Test(arguments: [0, 3, 4, 13, 17, 30, 61])
    func everyLetterSeeksRightWhateverTheLibrarySize(extraHash: Int) async throws {
        let albums = (0..<extraHash).map { String(format: "%03d Nights", $0) } + Self.albums
        @Sendable func at(_ i: Int) async -> String? { i >= 0 && i < albums.count ? albums[i] : nil }
        for known in [true, false] {
            for letter in LetterIndex.letters.dropFirst() {
                let found = try await LetterIndex.seek(letter, total: known ? albums.count : nil,
                                                       ignoringArticles: LetterIndex.navidromeArticles, nameAt: at)
                let want = Self.expected(letter, in: albums)
                #expect(found == want, "\(extraHash) \(known) \(letter): \(found) (\(found < albums.count ? albums[found] : "end")), not \(want)")
            }
        }
    }

    /// The hosted tests' library (13 "#" albums first): every letter, galloping as Library › Albums does.
    @Test func theHostedLibrarySeeksRight() async throws {
        var rows: [(String, String?)] = (1...13).map { (String(format: "%02d Days", $0), nil) }
        for c in UInt8(ascii: "A")...UInt8(ascii: "Z") {
            rows += (1...12).map { (String(format: "%@ane %02d", String(UnicodeScalar(c)), $0), nil) }
        }
        rows += [("The Beatles", nil), ("a-ha Hunting High and Low", nil), ("Ágætis byrjun", nil), ("10cc", nil),
                 ("bjork post", nil), ("¡Forward, Russia!", nil), ("“Heroes”", nil), ("¿Quién Será?", nil),
                 ("¡Viva la Vida!", nil), ("(What's the Story) Morning Glory?", nil), ("[Mirror Ball]", nil),
                 ("\"Kids\"", nil), ("'74 Jailbreak", nil), ("Magical Mystery Tour", "Beatles Magical Mystery Tour")]
        let albums = rows.sorted { Self.serverKey($0.0, sortName: $0.1) < Self.serverKey($1.0, sortName: $1.1) }.map(\.0)
        @Sendable func at(_ i: Int) async -> String? { i >= 0 && i < albums.count ? albums[i] : nil }
        for letter in LetterIndex.letters.dropFirst() {
            let found = try await LetterIndex.seek(letter, total: nil, ignoringArticles: LetterIndex.navidromeArticles,
                                                   nameAt: at)
            let want = Self.expected(letter, in: albums)
            #expect(found == want, "\(letter): \(found) (\(found < albums.count ? albums[found] : "end")), not \(want)")
        }
    }

    /// A paged list's loaded runs: an album whose sort tag files it elsewhere ("Magical Mystery Tour" among the B's)
    /// makes an M run out of place; a jump to M goes to the M run in order, not that one.
    @Test func aLoadedLetterSkipsARunOutOfOrder() {
        let names = ["Bane 01", "Magical Mystery Tour", "Bane 02", "Lane 01", "Mane 01", "Nane 01"]
        let sections = LetterIndex.sections(names) { $0 }
        #expect(LetterIndex.loadedTarget("M", sections: sections, windowStart: 0, complete: false) == 4)
        #expect(LetterIndex.loadedTarget("B", sections: sections, windowStart: 0, complete: false) == 0)
        #expect(LetterIndex.loadedTarget("N", sections: sections, windowStart: 0, complete: false) == 5)
    }
}
