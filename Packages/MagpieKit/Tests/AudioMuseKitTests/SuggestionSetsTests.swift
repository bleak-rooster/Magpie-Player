import Testing
@testable import AudioMuseKit

/// Round 41 A1 (D602).
@Suite struct SuggestionSetsTests {
    static func songs(_ count: Int, artist: String? = nil) -> [SimilarSong] {
        (1...count).map { SimilarSong(id: "a\($0)", title: "Title a\($0)", artist: artist ?? "Artist a\($0)") }
    }

    @Test(arguments: Tables.random.next.indices) func sameNumbersAsTheWeb(_ row: Int) {
        let row = Tables.random.next[row]
        var random = Random32(seed: row.seed)
        #expect(row.expect.map { _ in random.next() } == row.expect)
    }

    @Test func drawsBelowABound() {
        for row in Tables.random.below {
            var random = Random32(seed: row.seed)
            #expect(row.bounds.map { random.below($0) } == row.expect)
        }
    }

    @Test(arguments: Tables.suggestions.seeds.indices) func seedsTable(_ row: Int) {
        let row = Tables.suggestions.seeds[row]
        let seeds = SuggestionSets.seeds(playlist: row.songs.map(\.id), barred: Set(row.songs.filter { $0.barred == true }.map(\.id)),
                                         used: Set(row.used ?? []), seed: row.seed)
        #expect(seeds == row.expect, "\(row.name)")
    }

    @Test func perSeedTable() {
        for row in Tables.suggestions.perSeed {
            #expect(SuggestionSets.request("s1", seeds: row.seeds) == SimilarRequest(id: "s1", n: row.n, oneCopy: true, walk: false))
        }
    }

    @Test(arguments: Tables.suggestions.sets.indices) func setsTable(_ row: Int) {
        let row = Tables.suggestions.sets[row]
        let sets = SuggestionSets(playlist: row.playlist.map(\.similar), answers: row.answers.map { $0.map(\.similar) },
                                  barred: Set(row.barred ?? []))
        #expect(sets.sets.map { $0.map(\.id) } == row.expect.sets, "\(row.name)")
        #expect(sets.reserve.map(\.id) == row.expect.reserve, "\(row.name)")
        #expect(sets.wantsMore == row.expect.wantsMore, "\(row.name)")
        #expect(sets.shown == 0)
    }

    @Test(arguments: Tables.suggestions.cycle.indices) func cycleTable(_ row: Int) {
        let row = Tables.suggestions.cycle[row]
        var sets = SuggestionSets(playlist: [], answers: [row.songs.map(\.similar)])
        for step in row.steps {
            switch step {
            case .next: sets.refresh()
            case .takeOut(let id): sets.takeOut(id)
            }
        }
        #expect(sets.sets.map { $0.map(\.id) } == row.expect.sets, "\(row.name)")
        #expect(sets.reserve.map(\.id) == row.expect.reserve, "\(row.name)")
        #expect(sets.shown == row.expect.shown, "\(row.name)")
        #expect(sets.songs.map(\.id) == (row.expect.sets.isEmpty ? [] : row.expect.sets[sets.shown]), "\(row.name)")
    }

    @Test func fourthRefreshReturnsToTheFirst() {
        var sets = SuggestionSets(playlist: [], answers: [Self.songs(40)])
        let first = sets.songs
        var shown = [first]
        for _ in 0..<3 { sets.refresh(); shown.append(sets.songs) }
        #expect(shown.map(\.count) == [8, 8, 8, 8])
        #expect(Set(shown.joined()).count == 32)
        sets.refresh()
        #expect(sets.songs == first)
    }

    @Test func twentySongsMakeThreeSets() {
        var sets = SuggestionSets(playlist: [], answers: [Self.songs(20)])
        #expect(sets.sets.map(\.count) == [8, 8, 4])
        #expect(sets.wantsMore && sets.canRefresh)
        let first = sets.songs
        for _ in 0..<3 { sets.refresh() }
        #expect(sets.songs == first)
        #expect(!SuggestionSets(playlist: [], answers: [Self.songs(8)]).canRefresh)
    }

    @Test func addFillsFromTheReserve() {
        var sets = SuggestionSets(playlist: [], answers: [Self.songs(34)])
        let others = Array(sets.sets.dropFirst())
        sets.takeOut("a3")
        #expect(sets.songs.map(\.id) == ["a1", "a2", "a33", "a4", "a5", "a6", "a7", "a8"])
        #expect(Array(sets.sets.dropFirst()) == others)
        #expect(sets.reserve.map(\.id) == ["a34"])
    }

    /// Songs already there count by id and by name both, even when one of the two is taken already: a find in the
    /// playlist still blocks the library's copy, and two copies in it are both known by their ids.
    @Test func leavesOutSecondCopies() {
        func song(_ id: String, _ title: String) -> SimilarSong { SimilarSong(id: id, title: title, artist: "Juniper Static") }
        let playlist = [song("find", "Harbour Lights"), song("p1", "Slow Tide"), song("p2", "Slow Tide (Remastered 2011)")]
        let answer = [song("library", "Harbour lights"), song("p2", "Slow Tide"), song("c", "Slow Tide"), song("new", "Kites"),
                      song("again", "Kites (feat. Sam)")]
        let sets = SuggestionSets(playlist: playlist, answers: [answer], barred: ["find"])
        #expect(sets.songs.map(\.id) == ["new"])
        // The second copy under another name than the first is still known by its id.
        let renamed = SuggestionSets(playlist: playlist, answers: [[SimilarSong(id: "p2", title: "", artist: "")]], barred: ["find"])
        #expect(renamed.songs.isEmpty)
    }
}
