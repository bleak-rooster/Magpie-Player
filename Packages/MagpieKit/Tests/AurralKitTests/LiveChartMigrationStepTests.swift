import Foundation
import MagpieCore
import Testing
@testable import AurralKit

/// Round 40 A1 (owner, 2026-12-15, Q2 and Q4; D587): the steps that make an old country or worldwide chart flow live
/// on Aurral 3, keeping its name: the old playlist is removed first, then Aurral's synced import of the chart is added
/// under the same name. Each step is saved before its send; after a relaunch a fresh status (the user's whole list)
/// decides the next one, and nothing is sent again on a guess. Pure: A2's runner sends and saves.
@Suite struct LiveChartMigrationStepTests {
    typealias Migration = LiveChartMigration
    static let jordan = AurralUser(id: 1, username: "jordan", role: "user")
    static let table = LiveChartRoleTests.table
    static let now = Date(timeIntervalSince1970: 1_797_000_000)

    static let oldFlow = LiveChartRoleTests.item("c1", "Top Australia", sourceName: "Charts")
    static let live = LiveChartRoleTests.australiaImport

    static func status(_ items: [AurralFlow], known: Bool = true) -> AurralStatus {
        var s = AurralStatus(flows: [])
        s.sharedPlaylists = items
        s.userKnown = known
        return s
    }

    static func next(_ entry: Migration.Entry, _ items: [AurralFlow], known: Bool = true,
                     contract: AurralContract = .v2_3x, user: AurralUser? = jordan, at now: Date = now) -> Migration.Action {
        Migration.next(entry, status: status(items, known: known), user: user, contract: contract, table: table, now: now)
    }

    @Test func offerListsOnlyOwnOldChartFlowsOnAurral3() {
        let theirs = LiveChartRoleTests.item("c9", "Top Worldwide", owner: 2, sourceName: "Charts")
        let genre = LiveChartRoleTests.item("c2", "Top Rap/Hip Hop", sourceName: "Charts")
        let items = [Self.oldFlow, theirs, genre, Self.live]
        #expect(Migration.offer(status: Self.status(items), user: Self.jordan, contract: .v2_3x, table: Self.table)
                == [Migration.Entry(chartKey: "country:AU", oldId: "c1")])
        #expect(Migration.offer(status: Self.status(items), user: Self.jordan, contract: .v1_213, table: Self.table).isEmpty,
                "never on 2.13")
        #expect(Migration.offer(status: Self.status(items), user: nil, contract: .v2_3x, table: Self.table).isEmpty)
    }

    @Test func keepTheNameRemovesFirstThenAdds() {
        var entry = Migration.Entry(chartKey: "country:AU", oldId: "c1")
        #expect(entry.step == .removing && entry.sentAt == nil)
        // 1–2: mark removing (saved), then D212's delete.
        #expect(Self.next(entry, [Self.oldFlow]) == .remove(playlistId: "c1"))
        entry = Migration.mark(entry, for: .remove(playlistId: "c1"), at: Self.now)
        #expect(entry.step == .removing && entry.sentAt == Self.now)
        // 3: until a fresh status no longer lists it, wait.
        #expect(Self.next(entry, [Self.oldFlow], at: Self.now.addingTimeInterval(30)) == .wait)
        // 4–5: gone: mark adding (saved), then Add flow for the chart.
        #expect(Self.next(entry, [], at: Self.now.addingTimeInterval(60)) == .add(deezerPlaylistId: "1313616925"))
        entry = Migration.mark(entry, for: .add(deezerPlaylistId: "1313616925"), at: Self.now.addingTimeInterval(60))
        #expect(entry.step == .adding)
        #expect(Self.next(entry, [], at: Self.now.addingTimeInterval(90)) == .wait)
        // 6: the import is listed: done.
        #expect(Self.next(entry, [Self.live], at: Self.now.addingTimeInterval(120)) == .finish)
        entry = Migration.mark(entry, for: .finish, at: Self.now)
        #expect(entry.step == .done)
        #expect(Self.next(entry, [Self.live]) == .nothing)
    }

    /// After a relaunch the saved step and a fresh status decide: a removal the status still shows past the wait is
    /// proven still there, so it goes again (D212's limit); an add the status doesn't show goes again (Aurral adds one
    /// per user and chart: `alreadyAdded`).
    @Test func resumesFromTheSavedStep() {
        var removing = Migration.Entry(chartKey: "country:AU", oldId: "c1")
        removing = Migration.mark(removing, for: .remove(playlistId: "c1"), at: Self.now)
        let later = Self.now.addingTimeInterval(Migration.resendAfter)
        #expect(Self.next(removing, [Self.oldFlow], at: later) == .remove(playlistId: "c1"))
        var adding = removing
        adding = Migration.mark(adding, for: .add(deezerPlaylistId: "1313616925"), at: Self.now)
        #expect(Self.next(adding, [], at: later) == .add(deezerPlaylistId: "1313616925"))
        #expect(Self.next(adding, [], at: Self.now.addingTimeInterval(-60)) == .wait, "a clock moved back waits")
    }

    @Test func aStatusThatProvesNothingWaits() {
        var entry = Migration.Entry(chartKey: "country:AU", oldId: "c1")
        entry = Migration.mark(entry, for: .remove(playlistId: "c1"), at: Self.now)
        #expect(Self.next(entry, [], known: false, at: Self.now.addingTimeInterval(600)) == .wait,
                "an unscoped or cut-off status (D570) never says it's gone")
    }

    @Test func removesOnlyOwnOldChartFlow() {
        let entry = Migration.Entry(chartKey: "country:AU", oldId: "c1")
        let theirs = LiveChartRoleTests.item("c1", "Top Australia", owner: 2, sourceName: "Charts")
        #expect(Self.next(entry, [theirs]) == .nothing, "another user's")
        let renamed = LiveChartRoleTests.item("c1", "Road songs", sourceName: "Charts")
        #expect(Self.next(entry, [renamed]) == .nothing, "no longer that chart's flow: never deleted on a guess")
        let other = LiveChartRoleTests.item("c1", "Top Worldwide", sourceName: "Charts")
        #expect(Self.next(entry, [other]) == .nothing)
        #expect(Self.next(entry, [Self.oldFlow], user: nil) == .nothing)
    }

    @Test func aChartAlreadyLiveGetsOnlyTheRemoval() {
        var entry = Migration.Entry(chartKey: "country:AU", oldId: "c1")
        #expect(Self.next(entry, [Self.oldFlow, Self.live]) == .remove(playlistId: "c1"))
        entry = Migration.mark(entry, for: .remove(playlistId: "c1"), at: Self.now)
        #expect(Self.next(entry, [Self.live], at: Self.now.addingTimeInterval(10)) == .finish, "no second add")
    }

    @Test func never213() {
        let entry = Migration.Entry(chartKey: "country:AU", oldId: "c1")
        #expect(Self.next(entry, [Self.oldFlow], contract: .v1_213) == .nothing)
        #expect(Self.next(entry, [Self.oldFlow], contract: .none) == .nothing)
        let genre = Migration.Entry(chartKey: "genre:116", oldId: "c2")
        #expect(Self.next(genre, []) == .nothing, "a genre chart can't be imported")
    }

    /// The saved entry reads back; one this build can't read is dropped by the caller's lenient book.
    @Test func entryRoundTrips() throws {
        var entry = Migration.Entry(chartKey: "worldwide", oldId: "c3")
        entry = Migration.mark(entry, for: .remove(playlistId: "c3"), at: Self.now)
        let data = try JSONEncoder().encode(entry)
        #expect(try JSONDecoder().decode(Migration.Entry.self, from: data) == entry)
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(Migration.Entry.self, from: Data(#"{"chartKey":"worldwide","oldId":"c3","step":"flying"}"#.utf8))
        }
    }
}
