import Foundation
import MagpieCore
import Testing
@testable import AurralKit

/// Round 40 A1 (owner, 2026-12-15, D584): which of the user's Aurral playlists is a live chart, and who keeps it.
/// A country's or the worldwide chart on Aurral 3 is Aurral's own synced import of that chart (server-kept); a genre
/// chart, or any chart on 2.13, is a chart flow ("Charts") Magpie keeps (client-kept); a country or worldwide chart
/// flow on Aurral 3 is an old one, offered to be made live.
@Suite struct LiveChartRoleTests {
    static let jordan = AurralUser(id: 1, username: "jordan", role: "user")
    static let table = LiveChartTable(
        playlists: ["1313616925": "country:AU", "3155776842": "worldwide"],
        names: ["Top Australia": "country:AU", "Top Worldwide": "worldwide", "Top Rap/Hip Hop": "genre:116"])

    static func item(_ id: String, _ name: String, owner: Int? = 1, provider: String? = nil, externalId: String? = nil,
                     syncEnabled: Bool = false, sourceName: String? = nil) -> AurralFlow {
        var f = AurralFlow(id: id, name: name, ownerUserId: owner)
        f.importProvider = provider
        f.importExternalId = externalId
        f.syncEnabled = syncEnabled
        f.sourceName = sourceName
        return f
    }

    static func role(_ f: AurralFlow, _ contract: AurralContract, user: AurralUser? = jordan,
                     table: LiveChartTable = table) -> LiveChartRole? {
        LiveChartRole.of(f, user: user, contract: contract, table: table)
    }

    static let australiaImport = item("s1", "Top Australia", provider: "deezer-playlist", externalId: "1313616925",
                                      syncEnabled: true)

    @Test func countryImportIsServerKeptOnContract2() {
        #expect(Self.role(Self.australiaImport, .v2_3x) == .serverKept(chartKey: "country:AU"))
        let worldwide = Self.item("s2", "Top Worldwide (Deezer)", provider: "deezer-playlist", externalId: "3155776842",
                                  syncEnabled: true)
        #expect(Self.role(worldwide, .v2_3x) == .serverKept(chartKey: "worldwide"), "the name doesn't matter, the chart does")
        #expect(Self.role(Self.australiaImport, .v2_3x)?.isLive == true)
    }

    @Test func sameImportOn213IsNotServerKept() {
        #expect(Self.role(Self.australiaImport, .v1_213) == nil, "2.13's status names no chart: never the import path")
        #expect(Self.role(Self.australiaImport, .none) == nil)
    }

    @Test func importNeedsEveryProof() {
        let notSyncing = Self.item("s1", "Top Australia", provider: "deezer-playlist", externalId: "1313616925")
        #expect(Self.role(notSyncing, .v2_3x) == nil, "Aurral doesn't keep it in sync")
        let otherPlaylist = Self.item("s1", "Top Australia", provider: "deezer-playlist", externalId: "999", syncEnabled: true)
        #expect(Self.role(otherPlaylist, .v2_3x) == nil, "a Deezer playlist that isn't a chart")
        let noId = Self.item("s1", "Top Australia", provider: "deezer-playlist", syncEnabled: true)
        #expect(Self.role(noId, .v2_3x) == nil)
        let spotify = Self.item("s1", "Top Australia", provider: "spotify-playlist", externalId: "1313616925", syncEnabled: true)
        #expect(Self.role(spotify, .v2_3x) == nil)
    }

    @Test func genreChartFlowIsClientKept() {
        let genre = Self.item("c1", "Top Rap/Hip Hop", sourceName: "Charts")
        #expect(Self.role(genre, .v2_3x) == .clientKept(chartKey: "genre:116"))
        #expect(Self.role(genre, .v1_213) == .clientKept(chartKey: "genre:116"))
        let second = Self.item("c2", "top rap/hip hop 2", sourceName: "Charts")
        #expect(Self.role(second, .v2_3x) == .clientKept(chartKey: "genre:116"), "Create flow's free name, case folded")
        #expect(Self.role(genre, .none) == nil, "an Aurral Magpie can't vouch for: nothing")
    }

    @Test func countryChartFlowIsClientKeptOn213AndOldOnContract2() {
        let flow = Self.item("c1", "Top Australia", sourceName: "Charts")
        #expect(Self.role(flow, .v1_213) == .clientKept(chartKey: "country:AU"))
        #expect(Self.role(flow, .v2_3x) == .oldChartFlow(chartKey: "country:AU"))
        #expect(Self.role(flow, .v2_3x)?.isLive == false)
        let worldwide = Self.item("c2", "Top Worldwide 3", sourceName: "Charts")
        #expect(Self.role(worldwide, .v2_3x) == .oldChartFlow(chartKey: "worldwide"))
    }

    /// A chart flow this device made is known by its playlist id (the book), whatever it is called now.
    @Test func theBookNamesTheChartFirst() {
        var table = Self.table
        table.flows = ["c9": "genre:132"]
        let renamed = Self.item("c9", "Road songs", sourceName: "Charts")
        #expect(Self.role(renamed, .v2_3x, table: table) == .clientKept(chartKey: "genre:132"))
        #expect(Self.role(renamed, .v2_3x) == nil, "no book entry and no chart of that name")
    }

    @Test func anotherUsersImportIsNil() {
        let theirs = Self.item("s9", "Top Australia", owner: 2, provider: "deezer-playlist", externalId: "1313616925",
                               syncEnabled: true)
        #expect(Self.role(theirs, .v2_3x) == nil)
        let theirFlow = Self.item("c9", "Top Rap/Hip Hop", owner: 2, sourceName: "Charts")
        #expect(Self.role(theirFlow, .v1_213) == nil)
        let admin = AurralUser(id: 1, username: "jordan", role: "admin")
        #expect(Self.role(theirs, .v2_3x, user: admin) == nil, "an admin sees it, but it isn't theirs")
        let ownerless = Self.item("s8", "Top Australia", owner: nil, provider: "deezer-playlist", externalId: "1313616925",
                                  syncEnabled: true)
        #expect(Self.role(ownerless, .v2_3x, user: admin) == nil, "no owner: when in doubt, don't (D212)")
        #expect(Self.role(Self.australiaImport, .v2_3x, user: nil) == nil, "no user: nothing (fails closed)")
    }

    @Test func notAChartIsNil() {
        #expect(Self.role(Self.item("p1", "Road Trip"), .v2_3x) == nil, "made by hand")
        #expect(Self.role(Self.item("p2", "Road Trip", sourceName: "Charts"), .v2_3x) == nil, "a chart Magpie can't name")
        #expect(Self.role(Self.item("p3", "Top Australia", sourceName: "Flows"), .v2_3x) == nil)
        let both = Self.item("p4", "Top Australia", provider: "spotify-playlist", sourceName: "Charts")
        #expect(Self.role(both, .v1_213) == nil, "an import is never a chart flow")
        let bad = LiveChartTable(playlists: ["1": "country:australia"], names: ["Top Oz": "nowhere"])
        #expect(Self.role(Self.item("p5", "Top Oz", sourceName: "Charts"), .v1_213, table: bad) == nil, "not a chart key")
        #expect(Self.role(Self.item("p6", "x", provider: "deezer-playlist", externalId: "1", syncEnabled: true), .v2_3x,
                          table: bad) == nil)
    }

    /// The table: each chart's Deezer playlist (for Add flow), and every own item's role in a status, in its order.
    @Test func rolesInAStatus() {
        #expect(Self.table.deezerPlaylistId(forChartKey: "country:AU") == "1313616925")
        #expect(Self.table.deezerPlaylistId(forChartKey: "genre:116") == nil)
        var status = AurralStatus(flows: [])
        status.sharedPlaylists = [Self.australiaImport, Self.item("p1", "Road Trip"),
                                  Self.item("c1", "Top Rap/Hip Hop", sourceName: "Charts")]
        let roles = LiveChartRole.roles(in: status, user: Self.jordan, contract: .v2_3x, table: Self.table)
        #expect(roles.map(\.item.id) == ["s1", "c1"])
        #expect(roles.map(\.role) == [.serverKept(chartKey: "country:AU"), .clientKept(chartKey: "genre:116")])
    }
}
