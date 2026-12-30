import Foundation
import MagpieCore
import Testing
@testable import CarPlayUI

/// Round 48 C1 (owner, 2026-12-30): "Previously I could scroll the full length of lists without any issues." A page is
/// laid out for exactly what the car reports (D744); Playlists always open whole (D745); Artists and Albums open whole
/// when they fit and otherwise on one row per letter (D746); a section limit never cuts a page short (D747).
@Suite struct FullListsTests {
    func row(_ id: String) -> CPRowModel { CPRowModel(id: id, title: id, action: .play(.songs([], startAt: 0))) }

    func link(_ link: CPPageLink) -> RowAction {
        .open(.page(CPPageRef(base: nil, baseTitle: "List", title: link.title(listTitle: "List"), start: link.start)))
    }

    func start(_ row: CPRowModel?) -> Int? {
        if case .open(.page(let ref)) = row?.action { return ref.start }
        return nil
    }

    func artists(_ names: [String]) -> [Artist] {
        names.enumerated().map { Artist(id: "ar\($0.offset)", name: $0.element, albumCount: 1) }
    }

    func album(_ id: String, _ name: String, year: Int? = nil) -> Album {
        Album(id: id, name: name, artist: "X", year: year, songCount: 1, duration: 1)
    }

    func playlists(_ names: [String]) -> [Playlist] {
        names.enumerated().map { Playlist(id: "p\($0.offset)", name: $0.element, songCount: 2, duration: 9) }
    }

    /// Names spread over every letter: "A00", "A01", … so letters have `per` entries each.
    func spread(letters: Int, per: Int) -> [String] {
        let all = Array(LetterIndexLetters.all.dropFirst().prefix(letters))
        return all.flatMap { l in (0..<per).map { "\(l)\(String(format: "%02d", $0))" } }
    }

    func opened(_ row: CPRowModel) -> (title: String, sections: [CPSectionModel])? {
        if case .open(.letterGroup(let title, let sections)) = row.action { return (title, sections) }
        return nil
    }

    // MARK: D744: exactly what the car reports

    @Test func reportedNumbersAreUsedAsIs() {
        for reported in [500, 24, 12, 6] {
            let ceiling = ListCeiling.effective(reportedItems: reported, reportedSections: reported, listsLimited: false)
            #expect(ceiling.items == reported && ceiling.sections == reported, "reported \(reported)")
        }
        let mixed = ListCeiling.effective(reportedItems: 500, reportedSections: 12, listsLimited: false)
        #expect(mixed.items == 500 && mixed.sections == 12)
    }

    /// Amendment 1 (owner: "For the risk, make the limit at 10, but in your calculations, include the next and previous
    /// buttons"): while the car limits lists a page holds min(reported, 10); sections stay as reported.
    @Test func limitedCarsAreCappedAtTenItemsAndReportedSections() {
        let big = ListCeiling.effective(reportedItems: 500, reportedSections: 24, listsLimited: true)
        #expect(big.items == 10 && big.sections == 24)
        let small = ListCeiling.effective(reportedItems: 6, reportedSections: 6, listsLimited: true)
        #expect(small.items == 6 && small.sections == 6)
        let free = ListCeiling.effective(reportedItems: 500, reportedSections: 24, listsLimited: false)
        #expect(free.items == 500 && free.sections == 24)
    }

    @Test func aLimitedThirtySongListPagesAtTenWithTheButtonsCounted() {
        let songs = [CPSectionModel(header: nil, rows: (0..<30).map { row("s\($0)") })]
        let ceiling = ListCeiling.effective(reportedItems: 500, reportedSections: 500, listsLimited: true)
        var seen: [String] = []
        var at = 0, pages = 0
        while true {
            pages += 1
            let rows = clamp(songs, maxItems: ceiling.items, maxSections: ceiling.sections, start: at, link: link)
                .flatMap(\.rows)
            #expect(rows.count <= 10)
            if pages == 1 { #expect(rows.count == 10 && rows.last?.id == "page.more" && rows.dropLast().count == 9) }
            if pages == 2 {
                #expect(rows.count == 10 && rows.first?.id == "page.previous" && rows.last?.id == "page.more")
                #expect(rows.filter { !$0.id.hasPrefix("page.") }.count == 8, "a middle page: 8 songs and 2 buttons")
            }
            seen += rows.filter { !$0.id.hasPrefix("page.") }.map(\.id)
            guard let next = start(rows.first { $0.id == "page.more" }) else {
                #expect(rows.first?.id == "page.previous", "the last page keeps Previous…")
                break
            }
            at = next
        }
        #expect(seen == (0..<30).map { "s\($0)" })
    }

    @Test func nothingOrNegativeLeavesOneRowAndOneSection() {
        let zero = ListCeiling.effective(reportedItems: 0, reportedSections: 0, listsLimited: false)
        #expect(zero.items == 1 && zero.sections == 1)
        let negative = ListCeiling.effective(reportedItems: -4, reportedSections: -2, listsLimited: true)
        #expect(negative.items == 1 && negative.sections == 1)
    }

    @Test func aPlaylistUnderTheMaximumIsOnePageWithNoMore() {
        let songs = [CPSectionModel(header: nil, rows: (0..<300).map { row("s\($0)") })]
        let page = clamp(songs, maxItems: 500, maxSections: 500, link: link)
        #expect(page.flatMap(\.rows).count == 300)
        #expect(!page.flatMap(\.rows).contains { $0.id.hasPrefix("page.") })
    }

    @Test func aPlaylistOverTheMaximumHasMoreAsItsLastRowAndEverySongIsReachable() throws {
        let songs = [CPSectionModel(header: nil, rows: (0..<700).map { row("s\($0)") })]
        var seen: [String] = []
        var at = 0
        for _ in 0..<5 {
            let rows = clamp(songs, maxItems: 500, maxSections: 500, start: at, link: link).flatMap(\.rows)
            #expect(rows.count <= 500)
            #expect(rows.filter { $0.id == "page.more" }.count <= 1)
            if at == 0 {
                #expect(rows.count == 500, "the first page is filled to the maximum")
                #expect(rows.last?.id == "page.more", "More… is the 500th row only")
            }
            seen += rows.filter { !$0.id.hasPrefix("page.") }.map(\.id)
            guard let next = start(rows.first { $0.id == "page.more" }) else { break }
            at = next
        }
        #expect(seen == (0..<700).map { "s\($0)" })
    }

    @Test func underTwelvePagesAreTwelve() {
        let songs = [CPSectionModel(header: nil, rows: (0..<40).map { row("s\($0)") })]
        let first = clamp(songs, maxItems: 12, maxSections: 12, link: link).flatMap(\.rows)
        #expect(first.count == 12 && first.last?.id == "page.more")
        let second = clamp(songs, maxItems: 12, maxSections: 12, start: 11, link: link).flatMap(\.rows)
        #expect(second.count == 12 && second.first?.id == "page.previous")
    }

    // MARK: D745: Playlists are always whole

    @Test func playlistsOverTheMaximumAreStillAWholePagedList() {
        let names = (0..<40).map { "Mix \($0)" }
        let sections = CarPlayRows.playlistBands(playlists(names), maxItems: 12, maxSections: 12)
        #expect(sections.flatMap(\.rows).count == 40)
        #expect(sections.allSatisfy { $0.indexTitle != nil })
        #expect(!sections.flatMap(\.rows).contains { opened($0) != nil }, "never a letters screen")
        let page = clamp(sections, maxItems: 12, maxSections: 12, link: link).flatMap(\.rows)
        #expect(page.count == 12 && page.last?.id == "page.more")
    }

    @Test func playlistsWithManyLettersMergeSectionsNotPages() {
        let sections = CarPlayRows.playlistBands(playlists(spread(letters: 26, per: 3)), maxItems: 500, maxSections: 12)
        #expect(sections.count <= 12)
        #expect(sections.flatMap(\.rows).count == 78)
        let page = clamp(sections, maxItems: 500, maxSections: 12, link: link)
        #expect(page.flatMap(\.rows).count == 78, "one page, no row cut by the section limit")
        #expect(!page.flatMap(\.rows).contains { $0.id.hasPrefix("page.") })
    }

    @Test func twentySevenLettersUnderTwelveSectionsOnePageInOrder() {
        let names = (["1 step"] + spread(letters: 26, per: 2))
        let sections = CarPlayRows.playlistBands(playlists(names), maxItems: 500, maxSections: 12)
        #expect(sections.count <= 12)
        #expect(sections.compactMap(\.indexTitle).first == "#")
        let page = clamp(sections, maxItems: 500, maxSections: 12, link: link)
        #expect(page.count <= 12)
        let titles = page.flatMap(\.rows).map(\.title)
        #expect(titles == ["1 step"] + spread(letters: 26, per: 2))
    }

    // MARK: D746: Artists and Albums

    @Test func artistsThatFitOpenWhole() {
        let names = spread(letters: 5, per: 4)   // 20 artists
        let sections = CarPlayRows.artistBands(artists(names), maxItems: 20, maxSections: 12)
        #expect(sections.flatMap(\.rows).count == 20)
        #expect(sections.map(\.header) == ["A", "B", "C", "D", "E"])
        #expect(sections.map(\.indexTitle) == ["A", "B", "C", "D", "E"])
        #expect(sections.flatMap(\.rows).allSatisfy { opened($0) == nil })
    }

    @Test func artistsOneOverTheMaximumGetARowPerLetter() throws {
        let names = spread(letters: 5, per: 4) + ["Zed"]   // 21
        let sections = CarPlayRows.artistBands(artists(names), maxItems: 20, maxSections: 12)
        #expect(sections.count == 1)
        let rows = sections[0].rows
        #expect(rows.map(\.title) == ["A", "B", "C", "D", "E", "Z"])
        #expect(rows.map(\.detail) == ["4 artists", "4 artists", "4 artists", "4 artists", "4 artists", "1 artist"])
        let a = try #require(opened(rows[0]))
        #expect(a.sections.flatMap(\.rows).count == 4)
    }

    @Test func albumsFitWholeWithNewestCountedAmongTheItems() throws {
        let albums = (0..<9).map { album("a\($0)", "Album \($0)", year: 2000 + $0) }
        let whole = CarPlayRows.albumBands(albums, maxItems: 10, maxSections: 12)
        #expect(whole.first?.header == nil)
        #expect(whole.first?.rows.map(\.title) == ["Newest"])
        #expect(whole.flatMap(\.rows).count == 10, "Newest plus nine albums")
        #expect(whole.dropFirst().allSatisfy { $0.indexTitle != nil })
        let tenAlbums = albums + [album("a9", "Zed")]
        let letters = CarPlayRows.albumBands(tenAlbums, maxItems: 10, maxSections: 12)
        #expect(letters.count == 1)
        #expect(letters[0].rows.map(\.title) == ["Newest", "A", "Z"])
        let newest = try #require(opened(letters[0].rows[0]))
        #expect(newest.sections.flatMap(\.rows).count == 10)
    }

    @Test func aLetterOverTheMaximumIsOneRowNeverSplit() throws {
        let names = (0..<50).map { String(format: "S%02d", $0) } + ["Abba"]
        let rows = CarPlayRows.artistBands(artists(names), maxItems: 12, maxSections: 12)[0].rows
        #expect(rows.map(\.title) == ["A", "S"])
        #expect(rows[1].detail == "50 artists")
        let s = try #require(opened(rows[1]))
        #expect(s.sections.flatMap(\.rows).count == 50, "the whole letter; the pager cuts it")
        let page = clamp(s.sections, maxItems: 12, maxSections: 12, link: link).flatMap(\.rows)
        #expect(page.count == 12 && page.last?.id == "page.more")
    }

    @Test func lettersMergeOnlyWhenTheyDoNotFitTheRows() {
        let names = spread(letters: 26, per: 30)
        let rows = CarPlayRows.artistBands(artists(names), maxItems: 12, maxSections: 12)[0].rows
        #expect(rows.count == 12)
        #expect(rows.contains { $0.title.contains("\u{2013}") })
        let roomy = CarPlayRows.artistBands(artists(names), maxItems: 30, maxSections: 12)[0].rows
        #expect(roomy.map(\.title) == Array(LetterIndexLetters.all.dropFirst()))
    }

    @Test func albumsKeepNewestAndTheNoteRowOnTheLettersScreen() {
        let albums = (0..<30).map { album("a\($0)", "\(["A", "B", "C"][$0 % 3])lbum \($0)") }
        let rows = CarPlayRows.albumBands(albums, maxItems: 10, maxSections: 12, total: 99)[0].rows
        #expect(rows.first?.title == "Newest")
        #expect(rows.last?.title == "Showing 30 of 99")
        #expect(rows.map(\.title).dropFirst().dropLast() == ["A", "B", "C"])
    }

    @Test func lettersAreInThePhonesOrderHashFirst() {
        let rows = CarPlayRows.artistBands(artists(["Zed", "2Pac", "Abba"]), maxItems: 2, maxSections: 12)[0].rows
        #expect(rows.map(\.title) == ["#\u{2013}A", "Z"], "# leads, as the phone's index; the smallest neighbours merge")
        let whole = CarPlayRows.artistBands(artists(["Zed", "2Pac", "Abba"]), maxItems: 10, maxSections: 12)
        #expect(whole.map(\.header) == ["#", "A", "Z"])
    }

    // MARK: D747: section limits never cut a page short

    @Test func tooManyLetterSectionsMergeTheSmallestNeighbours() {
        let names = spread(letters: 26, per: 2)
        let sections = CarPlayRows.artistBands(artists(names), maxItems: 500, maxSections: 12)
        #expect(sections.count <= 12)
        #expect(sections.flatMap(\.rows).map(\.title) == names)
        #expect(sections.allSatisfy { $0.header != nil && $0.indexTitle != nil })
        #expect(sections.contains { ($0.header ?? "").contains("\u{2013}") })
    }

    @Test func sectionMergeKeepsOrderAndHeadersRange() {
        let sections = (["A", "B", "C", "D"]).map { letter in
            CPSectionModel(header: letter, rows: [row(letter + "1")], indexTitle: letter)
        }
        let merged = CarPlayRows.fitSections(sections, limit: 3)
        #expect(merged.map(\.header) == ["A\u{2013}B", "C", "D"])
        #expect(merged.map(\.indexTitle) == ["A", "C", "D"])
        #expect(merged.flatMap(\.rows).map(\.id) == ["A1", "B1", "C1", "D1"])
    }

    // MARK: No row lost or duplicated

    @Test func seededPropertyEveryRowOnceWhateverTheSizesAndLimits() {
        var rng = SplitMix64(seed: 0x48C1)
        for _ in 0..<300 {
            let count = Int.random(in: 1...120, using: &rng)
            let names = (0..<count).map { i in
                "\(LetterIndexLetters.all[Int.random(in: 0..<27, using: &rng)])\(String(format: "%03d", i))"
            }
            let items = Int.random(in: 1...60, using: &rng), sections = Int.random(in: 1...30, using: &rng)
            let screen = CarPlayRows.artistBands(artists(names), maxItems: items, maxSections: sections)
            let ids = Set(artists(names).map { "artist.\($0.id)" })
            func leaves(_ sections: [CPSectionModel]) -> [String] {
                sections.flatMap(\.rows).flatMap { row -> [String] in
                    if let group = opened(row) { return leaves(group.sections) }
                    return row.id.hasPrefix("artist.") ? [row.id] : []
                }
            }
            #expect(Set(leaves(screen)) == ids && leaves(screen).count == ids.count, "items \(items) sections \(sections)")
            // The screen itself fits the car's rows when the letters allow (never more rows than items, bar one letter).
            let rows = screen.flatMap(\.rows)
            if screen.count == 1, rows.allSatisfy({ opened($0) != nil }) { #expect(rows.count <= max(1, items)) }
            let playlists = CarPlayRows.playlistBands(self.playlists(names), maxItems: items, maxSections: sections)
            #expect(playlists.flatMap(\.rows).count == count)
            #expect(Set(playlists.flatMap(\.rows).map(\.id)).count == count)
        }
    }
}
