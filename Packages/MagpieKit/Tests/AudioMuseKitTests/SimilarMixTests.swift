import Testing
@testable import AudioMuseKit

/// Round 41 A1 (D602).
@Suite struct SimilarMixTests {
    @Test func lengthTable() {
        for row in Tables.mix.length { #expect(SimilarMix.length(saved: row.saved.any) == row.expect, "\(row.saved)") }
    }

    @Test func requestTable() {
        for row in Tables.mix.request {
            #expect(SimilarMix.request("s1", length: row.length) == SimilarRequest(id: "s1", n: row.n, oneCopy: true, walk: true))
        }
    }

    @Test(arguments: Tables.mix.mix.indices) func mixTable(_ row: Int) {
        let row = Tables.mix.mix[row]
        let songs = SimilarMix.songs(from: row.seed.similar, answer: row.answer.map(\.similar), length: row.length,
                                     barred: Set(row.barred ?? []))
        #expect(songs.map(\.id) == row.expect, "\(row.name)")
    }
}
