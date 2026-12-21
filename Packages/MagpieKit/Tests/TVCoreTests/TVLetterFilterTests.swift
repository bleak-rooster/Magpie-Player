import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// 300 rows, 30 a letter A to J, in the server's order.
private let tvRows: [String] = (0..<300).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8($0 / 30)))) row \($0 % 30)" }

/// Round 44 L1 (owner, 2026-12-21; D699): the TV rail filters to a letter and Show all (or the same letter again) clears.
@MainActor
@Suite struct TVLetterFilterTests {
    private static func list() -> TVLetterList<String> {
        TVLetterList(pageSize: 20, read: { start, size in
            let end = min(300, start + size)
            return .init(items: Array(tvRows[min(start, 300)..<end]), next: end, end: end >= 300)
        }, seek: { letter in
            let i = (LetterIndex.letters.firstIndex(of: letter) ?? 0) - 1
            return i < 0 ? 0 : min(300, i * 30)
        }, seekPastZ: { 300 })
    }

    @Test func tvRail_filtersAndShowAllClears() async {
        let filter = TVLetterFilter(list: Self.list(), kind: "songs", articles: [], name: { $0 }, id: { $0 })
        filter.startScanning()
        await filter.pick("C")?.value
        #expect(filter.letter == "C")
        #expect(!filter.items.isEmpty && filter.items.allSatisfy { $0.hasPrefix("C ") }, "only C: \(filter.items)")
        await filter.loadMore()
        #expect(filter.items.count == 30 && filter.items.allSatisfy { $0.hasPrefix("C ") }, "stops at the letter's end")
        await filter.pick("E")?.value                                  // another letter replaces it
        #expect(filter.items.allSatisfy { $0.hasPrefix("E ") })
        #expect(filter.pick("E") == nil)                                // the same letter again: Show all
        #expect(filter.letter == nil && filter.items.isEmpty)
        filter.showAll()
        #expect(filter.letter == nil)
    }

    @Test func tvRail_artistsFilterInMemory() {
        let artists = ["The Cat", "Abba", "Cabaret", "13 Ghosts", "Zed"]
        #expect(TVLetterRule.artists(artists, letter: "C") { $0 } == ["The Cat", "Cabaret"])
        #expect(TVLetterRule.artists(artists, letter: "#") { $0 } == ["13 Ghosts"])
        #expect(TVLetterRule.artists(artists, letter: nil) { $0 } == artists)
        #expect(TVLetterRule.choice(current: "C", picked: "C") == nil)
        #expect(TVLetterRule.choice(current: "C", picked: "D") == "D")
        #expect(TVLetterRule.choice(current: nil, picked: "#") == "#")
        #expect(TVLetterRule.showAll == "Show all")
    }
}
