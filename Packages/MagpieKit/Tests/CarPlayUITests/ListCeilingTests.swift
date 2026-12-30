import Foundation
import MagpieCore
import Testing
@testable import CarPlayUI

/// Round 47 (owner, 2026-12-29): "On some CarPlay setups you can't scroll more than 10 items." The car's Search ends with
/// "More results…" instead of cutting its rows off (D734); the ceiling itself (ten while the car limits lists, as reported
/// otherwise, D744) is pinned in FullListsTests.
@Suite struct ListCeilingTests {
    func row(_ id: String) -> CPRowModel { CPRowModel(id: id, title: id, action: .play(.songs([], startAt: 0))) }

    func link(_ link: CPPageLink) -> RowAction {
        .open(.page(CPPageRef(base: nil, baseTitle: "List", title: link.title(listTitle: "List"), start: link.start)))
    }

    func start(_ row: CPRowModel?) -> Int? {
        if case .open(.page(let ref)) = row?.action { return ref.start }
        return nil
    }

    // MARK: D734: Search's More results…

    @Test func searchOverTheCeilingEndsWithMoreResults() throws {
        let rows = (0..<30).map { row("song.\($0)") } + (0..<6).map { row("notyet.\($0)") }
        let fitted = CarPlayRows.fitSearchItems(rows, maxItems: 10, query: "abba")
        #expect(fitted.count == 10)
        let last = try #require(fitted.last)
        #expect(last.title == "More results\u{2026}")
        #expect(last.detail == "\(36 - 9) more")
        #expect(last.action == .open(.searchResults(query: "abba")))
        #expect(fitted.dropLast().contains { $0.id.hasPrefix("notyet.") }, "a third is kept for songs outside the library")
        #expect(fitted.dropLast().first?.id == "song.0", "library rows first (D4)")
    }

    @Test func searchThatFitsHasNoMoreRow() {
        let rows = (0..<10).map { row("song.\($0)") }
        #expect(CarPlayRows.fitSearchItems(rows, maxItems: 10, query: "abba") == rows)
    }

    @Test func oneHiddenResultReadsOneMore() throws {
        let rows = (0..<11).map { row("song.\($0)") }
        let fitted = CarPlayRows.fitSearchItems(rows, maxItems: 10, query: "abba")
        #expect(fitted.last?.detail == "2 more", "9 shown, 2 left")
        #expect(fitted.count == 10)
    }

    // MARK: D231 at ten (a car that limits lists, D744)

    /// Property: at a ceiling of ten, and with the car's reported maximum changing between taps (a page is found again by
    /// its first row), following "More…" visits every row once and every page holds at most ten rows.
    @Test func carList_everyRowReachableThroughMore_atTen() {
        var rng = SplitMix64(seed: 0x47C1)
        for _ in 0..<400 {
            let sections = (0..<Int.random(in: 0...12, using: &rng)).map { s in
                CPSectionModel(header: rng.next() % 3 == 0 ? nil : "S\(s)",
                               rows: (0..<Int.random(in: 0...40, using: &rng)).map { row("s\(s).\($0)") },
                               indexTitle: rng.next() % 2 == 0 ? "S\(s)" : nil)
            }
            let all = sections.flatMap(\.rows).map(\.id)
            var seen: [String] = []
            var at = 0, pages = 0
            while true {
                pages += 1
                guard pages <= all.count + 1 else { Issue.record("no end"); return }
                let reported = Int.random(in: 2...30, using: &rng)
                let ceiling = ListCeiling.effective(reportedItems: reported, reportedSections: reported, listsLimited: true)
                #expect(ceiling.items <= 10)
                let page = clamp(sections, maxItems: ceiling.items, maxSections: ceiling.sections, start: at, link: link)
                let rows = page.flatMap(\.rows)
                #expect(rows.count <= ceiling.items)
                #expect(page.count <= ceiling.sections)
                let content = rows.filter { !$0.id.hasPrefix("page.") }
                // A page found again after a flip may start a little before `at`: only rows from `at` on are new.
                let known = Set(seen)
                seen += content.map(\.id).filter { !known.contains($0) }
                guard let next = start(rows.first { $0.id == "page.more" }) else { break }
                #expect(next > at)
                at = next
            }
            #expect(seen == all, "every row reachable, in order")
        }
    }
}
