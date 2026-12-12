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
    /// still nothing is hidden: one tile for the name, both copies out of Playlists, and no old copies. Fix round 1
    /// (F1): the copy carries jordan's own item's name, so it is jordan's tile under All and Yours, with no caption.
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
        #expect(split.yours.map { $0.playlist?.id } == ["p1"])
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

    /// A failed bootstrap or native read is no evidence: no step 0, the name rules decide, nothing fails. Fix round 1
    /// (F1): jordan's own flows still win their names: the bare-named copy no item could claim carries jordan's item's
    /// name, so it is jordan's tile (no caption) under All and Yours, never sam's or alex's "<owner> - <name>" copy.
    /// Covered: Aurral 2.13, a failed bootstrap, a failed native read, a first read with nothing saved.
    @Test func aFailedEvidenceReadIsNoEvidence() {
        let cases: [(String, TVDiscoverEvidence)] = [
            ("2.13", TVDiscoverEvidence(bootstrap: aurral213, paths: nil)),
            ("failed bootstrap", TVDiscoverEvidence(bootstrap: nil, paths: OwnersServer.paths)),
            ("failed native read", TVDiscoverEvidence(bootstrap: aurral3, paths: nil)),
            ("first read, nothing saved", .none),
        ]
        let wins = ["weekly flow": "p1", "daily mix": "p3", "chill": "p5", "top 40": "p7", "fresh finds today": "p9"]
        for (label, evidence) in cases {
            let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: OwnersServer.playlists, evidence: evidence)
            for show in [TVPlaylistShow.all, .yours] {
                let tiles = split.items(for: show)
                for (name, id) in wins {
                    let tile = tiles.first { DiscoverRules.versionKey($0.name.replacingOccurrences(of: "jordan - ", with: ""))
                        == DiscoverRules.versionKey(name) }
                    #expect(tile?.playlist?.id == id, "\(label), \(show): \(name)")
                    #expect(tile?.owner == nil, "\(label), \(show): \(name) is jordan's")
                }
            }
            let reachable = Set(split.yours.compactMap { $0.playlist?.id })
            #expect(reachable.isSuperset(of: ["p1", "p3", "p5", "p7", "p9"]), "\(label): jordan's own copies are reachable")
            #expect(split.items.count == 6, "\(label): one per name under All")
            #expect(split.items.first { $0.playlist?.id == "p11" }?.owner == "sam", "\(label)")
            #expect(split.playlistsShown(OwnersServer.playlists).map(\.id) == ["p10"], "\(label)")
            #expect(split.leftovers?.isEmpty ?? true, "\(label)")
        }
    }
}

/// Round 34 D1 fix round 1 (task and security reviews): F1, F2, F5, F6, F7.
@Suite struct TVDiscoverFixRound1Tests {
    /// sam's "Road Trip" flow (Aurral 3 file "sam - Road Trip") and jordan's own Navidrome playlist "Road Trip" (made
    /// in Navidrome: no file, owned by jordan).
    private func samsRoadTrip() -> (AurralStatus, [Playlist], [String: String]) {
        let status = AurralStatus(flows: [
            item("f1", "Weekly Flow", owner: 1, "jordan", day: 1),
            item("o6", "Road Trip", owner: 2, "sam", day: 2),
        ]).scoped(to: jordan)
        let lists = [playlist("p1", "Weekly Flow"), playlist("p12", "Road Trip"),
                     playlist("p10", "Road Trip", owner: "jordan")]
        let paths = ["p1": "/music/_playlists/Weekly Flow.m3u", "p12": "/music/_playlists/Road Trip.m3u", "p10": ""]
        return (status, lists, paths)
    }

    /// F2: the user's own plain playlist sharing a name with another user's Aurral item stays in Playlists: not an old
    /// copy, not claimed by that item, not a tile, under All and Yours. Fix round 2 (N1): only on positive evidence, an
    /// empty path from Navidrome's native list read in this pass (the phone's M7 rule); the set is kept for the next read.
    @Test func theUsersOwnPlainPlaylistStaysInPlaylists() {
        let (status, lists, paths) = samsRoadTrip()
        let split = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral3, paths: paths, navidromeUsername: "jordan"))
        #expect(split.playlistsShown(lists).map(\.id) == ["p10"], "jordan's own Road Trip stays in Playlists")
        #expect(split.leftovers?["p10"] == nil, "never an old copy")
        #expect(split.provenClaims?["o6"] != "p10", "never claimed by sam's item")
        for show in [TVPlaylistShow.all, .yours] {
            #expect(!split.items(for: show).contains { $0.playlist?.id == "p10" }, "not a Discover tile")
        }
        #expect(split.items.first { $0.id == "o6" }?.playlist?.id == "p12", "sam's own copy is sam's tile")
        #expect(split.usersOwnPlainToSave == ["p10"], "saved for a read that can't see the paths")
    }

    /// Fix round 2 (N1, N2): with no path known for it (2.13, a failed native read, a first read without the bootstrap,
    /// or a native list that left it out), another user's bare-named copy the signed-in user's Navidrome account owns
    /// (Aurral publishes through one account) stays Aurral's: out of Playlists, still sam's tile with its playlist.
    @Test func withoutAPathAnotherUsersBareCopyStaysAurrals() throws {
        let lists = OwnersServer.playlists.map { list in
            list.id == "p11" ? playlist("p11", "Late Night", owner: "jordan") : list
        }
        var omitted = OwnersServer.paths
        omitted["p11"] = nil
        let cases: [(String, TVDiscoverEvidence)] = [
            ("2.13", TVDiscoverEvidence(bootstrap: aurral213, paths: nil, navidromeUsername: "jordan")),
            ("failed native read", TVDiscoverEvidence(bootstrap: aurral3, paths: nil, navidromeUsername: "jordan")),
            ("first read, no bootstrap", TVDiscoverEvidence(navidromeUsername: "jordan")),
            ("omitted by the native list", TVDiscoverEvidence(bootstrap: aurral3, paths: omitted, navidromeUsername: "jordan")),
        ]
        for (label, evidence) in cases {
            let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: lists, evidence: evidence)
            #expect(split.playlistsShown(lists).map(\.id) == ["p10"], "\(label)")
            let sams = split.items.first { $0.id == "o5" }
            #expect(sams?.playlist?.id == "p11" && sams?.owner == "sam", "\(label): sam's tile keeps its playlist")
            #expect(!split.yours.contains { $0.playlist?.id == "p11" }, "\(label)")
        }
    }

    /// Fix round 2 (N1): the set an earlier read proved (empty path, owned) is reused while the paths can't be read,
    /// as the phone reuses `discoverLeftoversUncounted`.
    @Test func aSavedOwnPlainSetIsReusedWithoutPaths() {
        let (status, lists, _) = samsRoadTrip()
        let split = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral3, paths: nil, navidromeUsername: "jordan",
                                                                 savedUsersOwnPlain: ["p10", "gone"]))
        #expect(split.playlistsShown(lists).map(\.id) == ["p10"])
        #expect(split.items.first { $0.id == "o6" }?.playlist?.id == "p12")
        #expect(split.usersOwnPlainToSave == nil, "nothing new learnt: the saved set stays")
        let fresh = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral213, paths: nil, navidromeUsername: "jordan"))
        #expect(fresh.playlistsShown(lists).isEmpty, "nothing saved, no path: D182 without proof keeps it Aurral's")
    }

    /// F2's limit: only the plain name is the user's. Aurral publishes through one Navidrome account, which may be the
    /// signed-in user's, so a copy in one of Aurral's own forms ("sam - Road Trip", "[A] Road Trip", "Road Trip (2)")
    /// stays Aurral's even with an empty path and the user as its owner.
    @Test func aurralsOwnFormsAreNeverTheUsersPlainPlaylist() {
        let status = AurralStatus(flows: [item("o6", "Road Trip", owner: 2, "sam", day: 2)]).scoped(to: jordan)
        let lists = [playlist("p1", "sam - Road Trip", owner: "jordan"), playlist("p2", "[A] Road Trip", owner: "jordan"),
                     playlist("p3", "Road Trip (2)", owner: "jordan"), playlist("p10", "Road Trip", owner: "jordan")]
        let paths = ["p1": "", "p2": "", "p3": "", "p10": ""]
        let split = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral3, paths: paths, navidromeUsername: "jordan"))
        #expect(split.playlistsShown(lists).map(\.id) == ["p10"])
    }

    /// F2 with F1: a plain playlist named as one of the user's own items is still Aurral's (out of Playlists).
    @Test func aPlainPlaylistNamedAsTheUsersOwnItemIsStillAurrals() {
        let status = AurralStatus(flows: [item("f1", "Mix", owner: 1, "jordan", day: 1)]).scoped(to: jordan)
        let lists = [playlist("p1", "Mix", owner: "jordan")]
        let split = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral213, navidromeUsername: "jordan"))
        #expect(split.playlistsShown(lists).isEmpty)
        #expect(split.yours.map { $0.playlist?.id } == ["p1"])
    }

    /// F5: a bootstrap kept from an earlier read gives only the contract: a user listed as not an admin now is matched
    /// by their own "<username> - <name>" forms, never by the bare file an admin's names would give them.
    @Test func aKeptBootstrapNeverGivesExactNames() {
        let member = AurralUser(id: 1, username: "jordan", role: "user")
        let status = AurralStatus(flows: [item("f1", "Weekly Flow", owner: 1, "jordan", day: 5)]).scoped(to: member)
        let lists = [playlist("p1", "Weekly Flow"), playlist("p2", "jordan - Weekly Flow")]
        let paths = ["p1": "/music/_playlists/Weekly Flow.m3u", "p2": "/music/_playlists/jordan - Weekly Flow.m3u"]
        let kept = TVDiscoverSplit(status: status, playlists: lists,
                                   evidence: TVDiscoverEvidence(bootstrap: aurral3, bootstrapIsFresh: false, paths: paths))
        #expect(kept.provenClaims?["f1"] == "p2")
        let fresh = TVDiscoverSplit(status: status, playlists: lists,
                                    evidence: TVDiscoverEvidence(bootstrap: aurral3, bootstrapIsFresh: true, paths: paths))
        #expect(fresh.provenClaims?["f1"] == "p1", "an admin's fresh bootstrap: the exact names (the old behaviour)")
    }

    /// F6: another user's tile with no owner name says "someone else", on screen and to VoiceOver.
    @Test func anOwnerWithNoNameIsSomeoneElse() throws {
        var nameless = AurralFlow(id: "o7", name: "Late Night", ownerUserId: 2, ownerUsername: "  ")
        nameless.createdAt = Date(timeIntervalSince1970: 0)
        let status = AurralStatus(flows: [nameless]).scoped(to: jordan)
        let split = TVDiscoverSplit(status: status, playlists: [playlist("p1", "Late Night", songs: 4)])
        let tile = try #require(split.items.first { $0.id == "o7" })
        #expect(tile.owner == "someone else")
        #expect(tile.accessibilityLabel == "Playlist, Late Night, 4 songs, made by someone else")
    }

    /// F7: a D75 kept tile is under Yours only when the music server says the signed-in user owns the playlist.
    /// Round 37 A (D570): each kept playlist still tied by a saved claim to an item Aurral lists (both renamed).
    @Test func aKeptTileIsYoursOnlyWhenYouOwnIt() {
        let status = AurralStatus(flows: [item("f1", "Monday Flow", owner: 1, "jordan", day: 1),
                                          item("o2", "Night Owl", owner: 2, "sam", day: 2)]).scoped(to: jordan)
        let lists = [playlist("p1", "Weekly Flow", owner: "jordan"), playlist("p2", "sam - Late Night", owner: "admin")]
        let split = TVDiscoverSplit(status: status, playlists: lists, keeping: ["p1", "p2"],
                                    evidence: TVDiscoverEvidence(savedClaims: ["f1": "p1", "o2": "p2"],
                                                                 navidromeUsername: "Jordan"))
        let all: Set<String> = Set(split.items.compactMap { $0.playlist?.id })
        #expect(all.isSuperset(of: ["p1", "p2"]), "both under All")
        #expect(split.yours.compactMap { $0.playlist?.id } == ["p1"], "only jordan's under Yours")
    }
}
