import Foundation
import Testing
@testable import AudioMuseKit

/// Round 41 A1 (D603).
@Suite struct KeepPlayingPlanTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func song(_ id: String, _ artist: String? = nil) -> SimilarSong {
        SimilarSong(id: id, title: "Title \(id)", artist: artist ?? "Artist \(id)")
    }

    static func picks(_ answer: [SimilarSong], queue: [SimilarSong] = [], recent: [String] = [], wanted: Int,
                      barred: Set<String> = []) -> [String] {
        KeepPlayingPlan.picks(answers: [WeightedAnswer(songs: answer)], queue: queue,
                              recent: recent.map { .init(id: $0, at: now.addingTimeInterval(-60)) }, now: now, skippedArtists: [],
                              barred: barred, wanted: wanted).map(\.id)
    }

    @Test func countTable() {
        for row in Tables.keepPlaying.count { #expect(KeepPlayingPlan.count(saved: row.saved.any) == row.expect, "\(row.saved)") }
    }

    @Test func wantedTable() {
        for row in Tables.keepPlaying.wanted {
            #expect(KeepPlayingPlan.songsToLineUp(count: row.count, upcoming: row.upcoming) == row.expect, "\(row)")
        }
    }

    @Test func asks60ForEachSeed() {
        #expect(KeepPlayingPlan.request("s1") == SimilarRequest(id: "s1", n: 60, oneCopy: true, walk: false))
    }

    @Test(arguments: Tables.keepPlaying.seeds.indices) func seedsTable(_ row: Int) {
        let row = Tables.keepPlaying.seeds[row]
        let seeds = KeepPlayingPlan.seeds(queue: row.queue.map { .init(id: $0.id, chosen: $0.chosen == true) }, heard: row.heard,
                                          skipped: Set(row.skipped), barred: Set(row.barred ?? []))
        #expect(seeds.asks.map(\.id) == row.expect.asks.map(\.id), "\(row.name)")
        #expect(seeds.asks.map(\.weight) == row.expect.asks.map(\.weight), "\(row.name)")
        #expect(seeds.earlier == row.expect.earlier, "\(row.name)")
    }

    @Test(arguments: Tables.keepPlaying.picks.indices) func picksTable(_ row: Int) {
        let row = Tables.keepPlaying.picks[row]
        let date = { (milliseconds: Double) in Date(timeIntervalSince1970: milliseconds / 1_000) }
        let picks = KeepPlayingPlan.picks(
            answers: row.answers.map { WeightedAnswer(weight: $0.weight, songs: $0.songs.map(\.similar)) }, queue: row.queue.map(\.similar),
            recent: row.recent.map { .init(id: $0.id, at: date($0.at)) }, now: date(row.now), skippedArtists: row.skippedArtists,
            barred: Set(row.barred ?? []), wanted: row.wanted)
        #expect(picks.map(\.id) == row.expect, "\(row.name)")
    }

    @Test func noArtistTwiceInFour() throws {
        let answer = (1...12).map { Self.song("a\($0)", ["Wren", "Sam", "Juniper Static", "The Tides"][($0 - 1) / 3]) }
        let queue = [Self.song("q1", "Wren")]
        let artists = Dictionary(uniqueKeysWithValues: (answer + queue).map { ($0.id, $0.artist) })
        let heard = (["q1"] + Self.picks(answer, queue: queue, wanted: 8)).compactMap { artists[$0] }
        try #require(heard.count == 9)
        for start in 0...5 { #expect(Set(heard[start..<(start + 4)]).count == 4, "songs \(start + 1) to \(start + 4)") }
    }

    @Test func memoryShrinksOnlyWhenShort() {
        // 30 songs played: the first five are past the last 25, so they alone may return, and only when nothing new is left.
        let played = (1...30).map { "r\($0)" }
        let answer = played.map { Self.song($0) } + [Self.song("new1"), Self.song("new2")]
        #expect(Self.picks(answer, recent: played, wanted: 2) == ["new1", "new2"])
        #expect(Self.picks(answer, recent: played, wanted: 4) == ["new1", "new2", "r1", "r2"])
        #expect(Self.picks(answer, recent: played, wanted: 20) == ["new1", "new2", "r1", "r2", "r3", "r4", "r5"])
    }

    @Test func skippedSongNeverSeeds() {
        let queue = [KeepPlayingPlan.Entry(id: "q1", chosen: true), .init(id: "q2", chosen: true), .init(id: "k1", chosen: false)]
        let seeds = KeepPlayingPlan.seeds(queue: queue, heard: ["q1", "q2"], skipped: ["q2", "k1"])
        #expect(seeds == .init(asks: [.init(id: "q1", weight: 2)], earlier: []))
    }

    /// A find in the queue still blocks the library's copy, and a second copy in the queue is known by its own id.
    @Test func everySongInTheQueueCountsByIdAndName() {
        let queue = [SimilarSong(id: "find", title: "Harbour Lights", artist: "Sam"), SimilarSong(id: "q1", title: "Kites", artist: "Wren"),
                     SimilarSong(id: "q2", title: "Kites", artist: "Wren")]
        let answer = [SimilarSong(id: "library", title: "Harbour Lights", artist: "Sam"), SimilarSong(id: "q2", title: "", artist: ""), Self.song("a1")]
        #expect(Self.picks(answer, queue: queue, wanted: 3, barred: ["find"]) == ["a1"])
    }
}
