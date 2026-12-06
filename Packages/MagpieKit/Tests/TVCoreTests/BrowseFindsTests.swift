import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 32 T2 (owner, 2026-12-06): Finds on the TV (plan §5.7, PD16, §2.3; D470): the Finds library's songs,
/// read-only, newest first; "New" until played on this TV, then the days left.
@Suite struct TVFindsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func song(_ id: String, daysAgo: Double?) -> Song {
        Song(id: id, title: "Song \(id)", artist: "Sam", album: "A", duration: 200, libraryId: 3,
             createdAt: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) })
    }

    /// Newest first (a song without a date last); a find not played on this TV says "New", a played one its days
    /// left (7 − whole days since the server listed it, 0 to 7, the phone's D10 rule), each as text plus a symbol.
    @Test func newestFirstNewAndDaysLeft() {
        let songs = [song("old", daysAgo: 6.5), song("undated", daysAgo: nil), song("new", daysAgo: 0.2),
                     song("mid", daysAgo: 4.1), song("gone", daysAgo: 12), song("future", daysAgo: -3)]
        let rows = TVFindsList.rows(songs, played: ["old", "mid", "gone", "undated"], now: now)
        #expect(rows.map(\.song.id) == ["future", "new", "mid", "old", "gone", "undated"])
        #expect(rows.map(\.status) == [.new, .new, .daysLeft(3), .daysLeft(1), .daysLeft(0), .daysLeft(7)])
        #expect(TVFindStatus.new.text == "New")
        #expect(TVFindStatus.new.symbol == "sparkle")
        #expect(TVFindStatus.daysLeft(3).text == "3 days left")
        #expect(TVFindStatus.daysLeft(1).text == "1 day left")
        #expect(TVFindStatus.daysLeft(0).text == "0 days left")
        #expect(TVFindStatus.daysLeft(3).symbol == "hourglass")
        #expect(TVFindsList.newCount(rows) == 2)
        #expect(TVFindsList.newLine(2) == "2 new")
        // A bad date never traps (crash hunt 4: the server's value is bounded).
        let wild = Song(id: "w", title: "W", artist: "S", album: "A", duration: 1, createdAt: Date(timeIntervalSince1970: -1e300))
        #expect(TVFindsList.rows([wild], played: ["w"], now: now).first?.status == .daysLeft(0))
        // The copy.
        #expect(TVFindsCopy.emptyTitle == "No finds right now")
        #expect(TVFindsCopy.emptyLine == "New music you try on your iPhone or iPad lands here, ready to play.")
        #expect(TVFindsCopy.keepLine == "To keep a find or let it go, use Magpie on your iPhone or iPad.")
        #expect(TVFindsCopy.playAll == "Play All")
    }

    /// Finds shows only with a Finds library, and never when the library comes from Aurral only (D387).
    @Test func hiddenWithoutLibraryAndInAurralOnly() {
        #expect(!TVFindsList.isShown(findsLibraryId: nil, source: .navidrome))
        #expect(TVFindsList.isShown(findsLibraryId: 3, source: .navidrome))
        #expect(!TVFindsList.isShown(findsLibraryId: 3, source: .aurral))
        #expect(!TVFindsList.isShown(findsLibraryId: nil, source: .aurral))
        #expect(!TVFindsList.isShown(findsLibraryId: 3, source: nil))
        #expect(!TVBrowseLayout().libraryRows(hasFinds: TVFindsList.isShown(findsLibraryId: 3, source: .aurral)).contains(.finds))
    }

    /// The played-on-this-TV list keeps only the newest ids it was given, bounded, and survives a round trip.
    @Test func playedListIsBounded() {
        var played = TVFindsPlayed()
        for i in 0..<(TVFindsPlayed.limit + 10) { played.insert("s\(i)") }
        #expect(played.ids.count == TVFindsPlayed.limit)
        #expect(played.ids.contains("s\(TVFindsPlayed.limit + 9)"))
        #expect(!played.ids.contains("s0"))
        let restored = TVFindsPlayed(stored: played.stored)
        #expect(restored == played)
        #expect(TVFindsPlayed(stored: nil).ids.isEmpty)
    }
}
