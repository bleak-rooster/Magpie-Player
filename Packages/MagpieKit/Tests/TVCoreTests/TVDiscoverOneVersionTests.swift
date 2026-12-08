import AurralKit
import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 34 D1 (owner, 2026-12-08): "On the tvOS version when I login with aurral, only some of the playlists (ie the
/// last flow I created) comes up. I want you to ensure all of the flows and playlists that are part of Aurral are
/// included in the discover section and are not shown in the playlists section … there should be no double up of
/// playlists and flows based on who the playlists/flow is named under. In Discover, it should only show one version,
/// and there should be a setting to only show your own playlists/flows." Pure rules over fixtures named as Aurral 3
/// names its files; nothing leaves the process.

private let jordan = AurralUser(id: 1, username: "jordan", role: "admin")

private func playlist(_ id: String, _ name: String, songs: Int = 10, owner: String? = "admin") -> Playlist {
    Playlist(id: id, name: name, songCount: songs, duration: TimeInterval(songs * 200), coverArtId: "pl-\(id)", owner: owner)
}

private func item(_ id: String, _ name: String, owner: Int, _ username: String, day: Int) -> AurralFlow {
    var flow = AurralFlow(id: id, name: name, ownerUserId: owner, ownerUsername: username)
    flow.createdAt = Date(timeIntervalSince1970: TimeInterval(day) * 86_400)
    return flow
}

/// The owner's server (admin jordan, Aurral 3): four of jordan's flows share their names with other users' (Aurral's
/// default flows and the same chart), made first by jordan so jordan's files keep the bare names; one flow jordan just
/// made ("Fresh Finds Today"); sam's own "Late Night"; and jordan's own playlist "Road Trip" (no file).
enum OwnersServer {
    static func status() -> AurralStatus {
        AurralStatus(flows: [
            item("f1", "Weekly Flow", owner: 1, "jordan", day: 1),
            item("f2", "Daily Mix", owner: 1, "jordan", day: 2),
            item("f3", "Chill", owner: 1, "jordan", day: 3),
            item("f4", "Top 40", owner: 1, "jordan", day: 4),
            item("f5", "Fresh Finds Today", owner: 1, "jordan", day: 40),
            item("o1", "Weekly Flow", owner: 2, "sam", day: 10),
            item("o2", "Daily Mix", owner: 2, "sam", day: 11),
            item("o3", "Chill", owner: 3, "alex", day: 12),
            item("o4", "Top 40", owner: 3, "alex", day: 13),
            item("o5", "Late Night", owner: 2, "sam", day: 14),
        ]).scoped(to: jordan)
    }

    static let playlists = [
        playlist("p1", "Weekly Flow"), playlist("p2", "sam - Weekly Flow"),
        playlist("p3", "Daily Mix"), playlist("p4", "sam - Daily Mix"),
        playlist("p5", "Chill"), playlist("p6", "alex - Chill"),
        playlist("p7", "Top 40"), playlist("p8", "alex - Top 40"),
        playlist("p9", "Fresh Finds Today"), playlist("p11", "Late Night"),
        playlist("p10", "Road Trip", owner: "jordan"),
    ]

    /// Navidrome's native list: each Aurral copy at Aurral 3's `_playlists/<file>.m3u`; Road Trip has no file.
    static let paths: [String: String] = {
        var paths = ["p10": ""]
        for list in playlists where list.id != "p10" { paths[list.id] = "/music/_playlists/\(list.name).m3u" }
        return paths
    }()
}

@Suite struct TVDiscoverOwnersBugTests {
    /// The owner's bug: a flow whose name another user's flow shares never reached Discover (D203 claims nothing on a
    /// shared bare name, D272 then withheld the flow's tile, R-M4 left the playlist in Playlists). Every Aurral item is
    /// now in Discover under All, one tile per name, and none of their playlists stays in Playlists.
    @Test func everyAurralItemReachesDiscoverOncePerName() {
        let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: OwnersServer.playlists)
        let names = split.items.map { DiscoverRules.normalised($0.name) }
        #expect(Set(names) == ["weekly flow", "daily mix", "chill", "top 40", "fresh finds today", "late night"])
        #expect(names.count == Set(names).count, "one tile per name")
        #expect(split.playlistsShown(OwnersServer.playlists).map(\.id) == ["p10"], "only jordan's own playlist stays")
    }
}

private let aurral3 = AurralBootstrap(appVersion: "3.0.1", apiVersion: 2, features: [], user: jordan)
private let aurral213 = AurralBootstrap(appVersion: "2.13.0", apiVersion: 1, features: ["discover", "flows"], user: jordan)

extension TVDiscoverOwnersBugTests {
    /// With Aurral 3's file paths (D361 step 0) every one of jordan's flows has its own copy: Yours lists the four that
    /// share a name and the new one, each with its own playlist; All lists one per name, sam's "Late Night" with "sam"
    /// under it; none of them stays in Playlists; step 0's claims are kept for the next read (D204).
    @Test func aurral3PathsGiveEachFlowItsOwnCopy() {
        let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: OwnersServer.playlists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral3, paths: OwnersServer.paths))
        let yours = split.items(for: .yours).map { "\($0.id)=\($0.playlist?.id ?? "none")" }
        #expect(Set(yours) == ["f1=p1", "f2=p3", "f3=p5", "f4=p7", "f5=p9"])
        let all = split.items(for: .all).map { "\($0.id)=\($0.playlist?.id ?? "none")" }
        #expect(Set(all) == ["f1=p1", "f2=p3", "f3=p5", "f4=p7", "f5=p9", "o5=p11"])
        #expect(split.items(for: .all).allSatisfy { $0.id == "o5" ? $0.owner == "sam" : $0.owner == nil },
                "only another user's tile says whose it is")
        #expect(split.playlistsShown(OwnersServer.playlists).map(\.id) == ["p10"])
        #expect(split.provenClaims?["f1"] == "p1" && split.provenClaims?["o1"] == "p2" && split.provenClaims?["f4"] == "p7")
    }
}

@Suite struct TVDiscoverOneVersionTests {
    private func tile(_ id: String, _ rank: TVDiscoverCandidate.Rank, group: String = "chill", day: Int? = nil,
                      yours: Bool = false) -> TVDiscoverCandidate {
        TVDiscoverCandidate(item: TVDiscoverItem(id: id, name: id, kind: .flow, playlist: nil), rank: rank,
                            createdAt: day.map { Date(timeIntervalSince1970: TimeInterval($0) * 86_400) }, group: group,
                            yours: yours)
    }

    /// One tile per group, chosen: the user's own claimed > the user's own without a playlist > another user's claimed >
    /// an unclaimed playlist with songs > another user's item with no playlist; ties by the oldest, then the id.
    @Test func theChoiceOrder() {
        let ranks: [TVDiscoverCandidate] = [
            tile("others", .others), tile("unclaimed", .unclaimedWithSongs), tile("othersClaimed", .othersClaimed),
            tile("mine", .mine, yours: true), tile("mineClaimed", .mineClaimed, yours: true),
        ]
        for count in (1...ranks.count).reversed() {
            let chosen = TVDiscoverOneVersion.choose(Array(ranks.prefix(count)), yoursOnly: false).map(\.id)
            #expect(chosen == [ranks[count - 1].item.id], "\(count) candidates")
        }
        let dated = [tile("b", .mineClaimed, day: 5, yours: true), tile("a", .mineClaimed, day: 9, yours: true),
                     tile("c", .mineClaimed, yours: true)]
        #expect(TVDiscoverOneVersion.choose(dated, yoursOnly: false).map(\.id) == ["b"], "the oldest")
        let undated = [tile("b", .mineClaimed, yours: true), tile("a", .mineClaimed, yours: true)]
        #expect(TVDiscoverOneVersion.choose(undated, yoursOnly: false).map(\.id) == ["a"], "then the id")
        // Two groups, one tile each; Yours chooses among the user's own only.
        let two = ranks + [tile("x", .others, group: "late night")]
        #expect(Set(TVDiscoverOneVersion.choose(two, yoursOnly: false).map(\.id)) == ["mineClaimed", "x"])
        #expect(TVDiscoverOneVersion.choose(two, yoursOnly: true).map(\.id) == ["mineClaimed"])
        #expect(TVDiscoverOneVersion.choose(Array(ranks.prefix(3)), yoursOnly: true).isEmpty)
    }

    /// The name a tile groups by: folded (case, diacritics), no " (n)" copy number, no D181 older prefix, the file-name
    /// form; "<owner> - <name>" goes through the items a playlist is named as.
    @Test func versionKeys() {
        let key = DiscoverRules.versionKey
        #expect(key("Weekly Flow") == key("weekly flow"))
        #expect(key("Café Mix") == key("Cafe Mix"))
        #expect(key("Chill (2)") == key("Chill"))
        #expect(key("[A] Chill") == key("Chill"))
        #expect(key("Aurral Shared Chill") == key("Chill"))
        #expect(key("Rock/Pop") == key("Rock_Pop"))
        #expect(key("Chill") != key("Chill Out"))
    }

    /// A flow and an Aurral playlist of the same name are one version; another user's tile carries its owner, VoiceOver
    /// hears "made by sam"; the user's own never does.
    @Test func ownerOnlyOnAnotherUsersTile() throws {
        var status = AurralStatus(flows: [
            item("f1", "Road Mix", owner: 1, "jordan", day: 1),
            item("o9", "Late Night", owner: 2, "sam", day: 2),
        ])
        status.sharedPlaylists = [item("s1", "Road Mix", owner: 1, "jordan", day: 3)]
        status = status.scoped(to: jordan)
        let lists = [playlist("p1", "Road Mix"), playlist("p9", "sam - Late Night", songs: 4)]
        let split = TVDiscoverSplit(status: status, playlists: lists)
        #expect(split.items.filter { DiscoverRules.versionKey($0.name) == DiscoverRules.versionKey("Road Mix") }.count == 1,
                "a flow and a playlist of one name: one version")
        let sams = try #require(split.items.first { $0.id == "o9" })
        #expect(sams.owner == "sam")
        #expect(sams.playlist?.id == "p9")
        #expect(sams.accessibilityLabel == "Playlist, Late Night, 4 songs, made by sam")
        #expect(split.items.filter { $0.id != "o9" }.allSatisfy { $0.owner == nil })
        #expect(split.yours.allSatisfy { $0.owner == nil } && !split.yours.contains { $0.id == "o9" })
    }

    /// D362: on Aurral 3 a copy with no file (or in 2.13's folder) is an old copy: never a tile, never in Playlists, and
    /// saved for the next read.
    @Test func oldCopiesAreNeverTilesAndNeverInPlaylists() {
        let lists = OwnersServer.playlists + [playlist("q1", "Weekly Flow"), playlist("q2", "[A] Daily Mix")]
        var paths = OwnersServer.paths
        paths["q1"] = ""
        paths["q2"] = "/music/aurral-weekly-flow/_playlists/Daily Mix.m3u"
        let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral3, paths: paths))
        let tiles = Set(split.items.compactMap { $0.playlist?.id } + split.yours.compactMap { $0.playlist?.id })
        #expect(!tiles.contains("q1") && !tiles.contains("q2"))
        #expect(split.playlistsShown(lists).map(\.id) == ["p10"])
        #expect(Set(split.leftovers?.keys.map { $0 } ?? []) == ["q1", "q2"])
        // Navidrome's list unreadable on the next read: the saved old copies and claims stand in.
        let next = TVDiscoverSplit(status: OwnersServer.status(), playlists: lists,
                                   evidence: TVDiscoverEvidence(bootstrap: aurral3, paths: nil,
                                                                savedClaims: split.provenClaims,
                                                                savedLeftovers: split.leftovers ?? [:]))
        #expect(!next.items.contains { ["q1", "q2"].contains($0.playlist?.id ?? "") })
        #expect(Set(next.yours.compactMap { $0.playlist?.id }) == ["p1", "p3", "p5", "p7", "p9"], "the saved claims")
        #expect(next.playlistsShown(lists).map(\.id) == ["p10"])
    }

    /// Aurral 2.13 (contract 1): no step 0, the name rules only. jordan's and sam's "Chill" tie, so neither claims;
    /// still nothing is hidden: one tile for the name under All, both copies out of Playlists, none under Yours (no
    /// owner is guessed), and no old copies.
    @Test func aurral213TieIsOneTileUnderAll() {
        let status = AurralStatus(flows: [item("f1", "Chill", owner: 1, "jordan", day: 1),
                                          item("o1", "Chill", owner: 2, "sam", day: 2)]).scoped(to: jordan)
        let lists = [playlist("p1", "Chill"), playlist("p2", "Chill (2)"), playlist("p3", "Road Trip", owner: "jordan")]
        let split = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral213, paths: nil,
                                                                 savedLeftovers: ["p2": "f1"]))
        #expect(split.items.count == 1)
        #expect(split.items.first?.playlist?.id == "p1")
        #expect(split.items.first?.owner == nil)
        #expect(split.yours.isEmpty)
        #expect(split.playlistsShown(lists).map(\.id) == ["p3"])
        #expect(split.leftovers == [:], "2.13 has no old copies")
    }

    /// A user who isn't an admin sees only their own items; Aurral 3 names theirs "<username> - <name>" when an older
    /// user's has the bare name. Their own is the tile (Yours and All), the other copy stays out of Playlists.
    @Test func aUserWhoIsNotAnAdmin() {
        let member = AurralUser(id: 1, username: "jordan", role: "user")
        let status = AurralStatus(flows: [item("f1", "Weekly Flow", owner: 1, "jordan", day: 5)]).scoped(to: member)
        let lists = [playlist("p1", "Weekly Flow"), playlist("p2", "jordan - Weekly Flow"), playlist("p3", "Road Trip")]
        let paths = ["p1": "/music/_playlists/Weekly Flow.m3u", "p2": "/music/_playlists/jordan - Weekly Flow.m3u", "p3": ""]
        let bootstrap = AurralBootstrap(appVersion: "3.0.1", apiVersion: 2, features: [], user: member)
        let split = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: bootstrap, paths: paths))
        #expect(split.yours.map { "\($0.id)=\($0.playlist?.id ?? "none")" } == ["f1=p2"])
        #expect(split.items.map { "\($0.id)=\($0.playlist?.id ?? "none")" } == ["f1=p2"])
        #expect(split.playlistsShown(lists).map(\.id) == ["p3"])
    }

    /// D204: claims saved by an earlier read are used before any evidence is read (no bootstrap yet).
    @Test func savedClaimsStandInBeforeEvidence() {
        let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: OwnersServer.playlists,
                                    evidence: TVDiscoverEvidence(savedClaims: ["f1": "p1", "f3": "p5"]))
        let yours = Set(split.yours.map { "\($0.id)=\($0.playlist?.id ?? "none")" })
        #expect(yours.isSuperset(of: ["f1=p1", "f3=p5", "f5=p9"]))
        #expect(split.provenClaims?["f1"] == "p1" && split.provenClaims?["f3"] == "p5")
        #expect(split.provenClaims?["f5"] == nil, "a name-only claim is never saved")
    }

    /// A failed bootstrap or native read is no evidence: no step 0, the name rules decide, nothing fails.
    @Test func aFailedEvidenceReadIsNoEvidence() {
        for evidence in [TVDiscoverEvidence(bootstrap: aurral3, paths: nil), TVDiscoverEvidence(bootstrap: nil, paths: OwnersServer.paths)] {
            let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: OwnersServer.playlists, evidence: evidence)
            #expect(split.items.count == 6, "one per name under All, as without evidence")
            #expect(split.yours.map(\.id) == ["f5"], "only the name no one else uses is surely jordan's")
            #expect(split.playlistsShown(OwnersServer.playlists).map(\.id) == ["p10"])
            #expect(split.leftovers?.isEmpty ?? true)
        }
    }
}
