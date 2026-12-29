import Foundation
import MagpieCore
import Testing
@testable import CarPlayUI

/// Round 47 fix round 2 (N1; owner, 2026-12-29: "always be able to scroll more"; Q3: Jump back in first, up to 6): with
/// the ceiling at ten rows the car's Home can't give every shelf a tile, and used to drop the ones past the budget with no
/// way to reach them. Home never drops a shelf: when the rest can't each keep a tile, its last row is "More…" ("4 more
/// shelves"), opening the shelves that didn't fit as their own list (paged with More… again if needed).
@Suite struct HomeMoreShelvesTests {
    func album(_ id: String) -> Album { Album(id: id, name: "Album \(id)", artist: "Low", songCount: 3, duration: 9) }

    /// The phone's nine shelves, four tiles each (Jump back in has eight, as the car reads up to six).
    func nine() -> [CPHomeShelf] {
        let sections: [HomeSection] = [.jumpBackIn, .madeForYou, .recentlyAdded, .mostPlayed, .favourites, .randomAlbums,
                                       .playlists, .genres, .downloaded]
        return sections.map { section in
            let items: [CPHomeShelf.Item] = switch section {
            case .madeForYou: (1...4).map { .madeForYou(id: "m\($0)", title: "Weekly \($0)") }
            case .playlists: (1...4).map { .playlist(Playlist(id: "p\($0)", name: "Playlist \($0)", songCount: 2, duration: 9)) }
            case .genres: (1...4).map { .genreGroup(id: "g\($0)", name: "Genre \($0)", albumCount: 3) }
            default: (1...(section == .jumpBackIn ? 8 : 4)).map { .album(album("\(section.rawValue)\($0)")) }
            }
            return CPHomeShelf(section: section, items: items)
        }
    }

    func link(_ link: CPPageLink) -> RowAction {
        .open(.page(CPPageRef(base: nil, baseTitle: "More on Home", title: link.title(listTitle: "More on Home"),
                              start: link.start)))
    }

    func start(_ row: CPRowModel?) -> Int? {
        if case .open(.page(let ref)) = row?.action { return ref.start }
        return nil
    }

    @Test func everyShelfIsReachableAtTen() throws {
        let shelves = nine()
        let home = CarPlayRows.home(shelves, maxItems: 10, maxSections: 10)
        let rows = home.flatMap(\.rows)
        #expect(rows.count <= 10 && home.count <= 10)
        #expect(home.first?.header == "Jump back in" && home.first?.rows.count == 6, "Jump back in keeps its 6, first")
        let more = try #require(rows.last)
        #expect(more.id == "home.more" && more.title == "More\u{2026}")
        let onHome = home.compactMap(\.header)
        let hidden = 9 - onHome.count
        #expect(hidden > 0 && more.detail == "\(hidden) more shelves")
        guard case .open(.letterGroup(_, let sections)) = more.action else { Issue.record("More… opens a list"); return }

        // Follow the list's own More… to its end.
        var headers = Set(onHome)
        var at = 0, guardCount = 0
        while true {
            guardCount += 1
            #expect(guardCount < 20)
            let page = clamp(sections, maxItems: 10, maxSections: 10, start: at, link: link)
            #expect(page.flatMap(\.rows).count <= 10 && page.count <= 10)
            headers.formUnion(page.compactMap(\.header))
            guard let next = start(page.flatMap(\.rows).first { $0.id == "page.more" }) else { break }
            at = next
        }
        #expect(headers == Set(shelves.map(\.section.title)), "no shelf is dropped")
    }

    @Test func aHomeThatFitsHasNoMore() {
        let few = Array(nine().prefix(3))
        let home = CarPlayRows.home(few, maxItems: 10, maxSections: 10)
        #expect(home.map(\.header) == ["Jump back in", "Made for you", "Recently added"])
        #expect(!home.flatMap(\.rows).contains { $0.id == "home.more" })
        #expect(home.map(\.rows.count) == [6, 1, 3])
    }

    @Test func tooFewSectionsAlsoMakesMore() throws {
        let home = CarPlayRows.home(nine(), maxItems: 24, maxSections: 3)
        #expect(home.count <= 3)
        #expect(home.flatMap(\.rows).last?.id == "home.more")
    }

    @Test func oneShelfLeftReadsOneMoreShelf() throws {
        let shelves = Array(nine().prefix(5))   // 6 + four others: 6 + 4 = 10, but the fifth needs 11 → More with one shelf
        let home = CarPlayRows.home(shelves, maxItems: 10, maxSections: 10)
        let more = try #require(home.flatMap(\.rows).last)
        #expect(more.id == "home.more")
        #expect(more.detail?.hasSuffix(" more shelf") == true || more.detail?.hasSuffix(" more shelves") == true)
        #expect(home.flatMap(\.rows).count <= 10)
    }
}
