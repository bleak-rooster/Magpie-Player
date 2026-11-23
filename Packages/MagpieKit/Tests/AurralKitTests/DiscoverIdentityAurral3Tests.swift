import Foundation
import MagpieCore
import Testing
@testable import AurralKit

/// Round 29 B (owner, 2026-11-23, item 3): "Right now every flow comes up twice since I can see everyone's flows and
/// playlists when I want to only see it once based on whoever the flow/playlist belongs to." Step 0 (a playlist at
/// Aurral 3's file path is that item's) and the old copies left beside it (D361, D362). Pure: no server, no network.

private func item(_ id: String, _ name: String, owner: Int, _ username: String, created: TimeInterval) -> AurralFlow {
    var flow = AurralFlow(id: id, name: name, ownerUserId: owner, ownerUsername: username)
    flow.createdAt = Date(timeIntervalSince1970: created)
    return flow
}

private func playlist(_ id: String, _ name: String) -> Playlist {
    Playlist(id: id, name: name, songCount: 2, duration: 0, owner: "admin")
}

private func song(_ id: String, _ title: String) -> Song {
    Song(id: id, title: title, artist: "Low", album: "A", duration: 200)
}

private func job(_ flowId: String, _ title: String) -> AurralJob {
    AurralJob(id: "job-\(flowId)-\(title)", flowId: flowId, artistName: "Low", trackName: title, durationMs: 200_000)
}

private let chill = item("flow-chill", "Chill", owner: 3, "jordan", created: 100)
private let focus = item("flow-focus", "Focus", owner: 3, "jordan", created: 200)
private let gym = item("flow-gym", "Gym", owner: 2, "sam", created: 300)

@Suite struct DiscoverIdentityAurral3Tests {
    /// Q6's tie (H1): two copies of "Chill" with the same songs, one at `_playlists/Chill.m3u`, one at 2.13's old folder.
    /// D203 alone claims neither; the file path claims the current one, and the old one is a leftover.
    @Test func step0_claimsByFile() {
        let playlists = [playlist("p-new", "Chill"), playlist("p-old", "Chill")]
        let entries = ["p-new": [song("s1", "One"), song("s2", "Two")], "p-old": [song("s1", "One"), song("s2", "Two")]]
        let jobs = [job("flow-chill", "One"), job("flow-chill", "Two")]
        let before = DiscoverIdentity.resolve(aurralItems: [chill], playlists: playlists, jobs: jobs, saved: [:], entries: entries)
        #expect(before.claims.isEmpty, "the tie D203 can't break: \(before.claims)")
        let files = DiscoverIdentity.byFile(items: [chill], playlists: playlists,
                                            paths: ["p-new": "/music/_playlists/Chill.m3u",
                                                    "p-old": "/music/aurral-weekly-flow/_playlists/Chill.m3u"],
                                            exactNames: true)
        #expect(files.claims == ["flow-chill": "p-new"])
        #expect(files.leftovers == ["p-old": "flow-chill"])
        let after = DiscoverIdentity.resolve(aurralItems: [chill], playlists: playlists.filter { files.leftovers[$0.id] == nil },
                                             jobs: jobs, saved: [:], entries: entries, fileClaims: files.claims)
        #expect(after.claims == ["flow-chill": "p-new"])
        #expect(after.proven == ["flow-chill": "p-new"], "saved like a proven claim (D204)")
    }

    /// Q6's whole Navidrome: three flows twice, each claimed by its file; three leftovers, each named as its item.
    @Test func step0_q6EveryFlowOnce() {
        let items = [chill, focus, gym]
        var playlists: [Playlist] = [], paths: [String: String] = [:]
        for flow in items {
            playlists += [playlist("new-" + flow.name, flow.name), playlist("old-" + flow.name, flow.name)]
            paths["new-" + flow.name] = "/music/_playlists/\(flow.name).m3u"
            paths["old-" + flow.name] = "/music/aurral-weekly-flow/_playlists/\(flow.name).m3u"
        }
        let files = DiscoverIdentity.byFile(items: items, playlists: playlists, paths: paths, exactNames: true)
        #expect(files.claims == ["flow-chill": "new-Chill", "flow-focus": "new-Focus", "flow-gym": "new-Gym"])
        #expect(files.leftovers == ["old-Chill": "flow-chill", "old-Focus": "flow-focus", "old-Gym": "flow-gym"])
    }

    /// H2: a "jordan - Chill" copy Aurral 2.13 made through Navidrome's API (no file, `sync` false) beside the file copy:
    /// D203's step 1 would give the prefixed one to jordan's item; step 0 gives the file copy, and the API copy is a
    /// leftover, never claimed.
    @Test func h2_prefixedLeftoverNeverWins() {
        let playlists = [playlist("p-api", "jordan - Chill"), playlist("p-file", "Chill")]
        let before = DiscoverIdentity.resolve(aurralItems: [chill], playlists: playlists, jobs: [], saved: [:], entries: [:])
        #expect(before.claims == ["flow-chill": "p-api"], "today: the dead copy wins")
        let files = DiscoverIdentity.byFile(items: [chill], playlists: playlists,
                                            paths: ["p-api": "", "p-file": "/music/_playlists/Chill.m3u"], exactNames: true)
        #expect(files.claims == ["flow-chill": "p-file"])
        #expect(files.leftovers == ["p-api": "flow-chill"])
        let after = DiscoverIdentity.resolve(aurralItems: [chill], playlists: playlists.filter { files.leftovers[$0.id] == nil },
                                             jobs: [], saved: ["flow-chill": "p-api"], entries: [:], fileClaims: files.claims)
        #expect(after.claims == ["flow-chill": "p-file"], "a saved claim on the old copy never wins: \(after.claims)")
    }

    /// H4: sam's two "Mix" items are "Mix.m3u" and "Mix (2).m3u": each claims its own file, so neither is a row of its
    /// own beside its copy.
    @Test func h4_noItemRowBesideItsCopy() {
        let first = item("mix-1", "Mix", owner: 2, "sam", created: 10)
        let second = item("mix-2", "Mix", owner: 2, "sam", created: 20)
        let playlists = [playlist("p-mix", "Mix"), playlist("p-mix2", "Mix (2)")]
        let files = DiscoverIdentity.byFile(items: [first, second], playlists: playlists,
                                            paths: ["p-mix": "/music/_playlists/Mix.m3u", "p-mix2": "/music/_playlists/Mix (2).m3u"],
                                            exactNames: true)
        #expect(files.claims == ["mix-1": "p-mix", "mix-2": "p-mix2"])
        #expect(files.leftovers.isEmpty)
        let rows = DiscoverRules.itemRows(items: [first, second], linked: Set(files.claims.keys), unclaimed: [], empty: [])
        #expect(rows.items.isEmpty)
    }

    /// Others' playlists on v3 (D364): sam's file copy is sam's item's, by its file (Aurral named it "sam - Chill"
    /// because jordan's "Chill" is older).
    @Test func step0_othersByTheirFile() {
        let samsChill = item("sp-sam", "Chill", owner: 2, "sam", created: 500)
        let playlists = [playlist("p-j", "Chill"), playlist("p-s", "sam - Chill")]
        let files = DiscoverIdentity.byFile(items: [chill, samsChill], playlists: playlists,
                                            paths: ["p-j": "/music/_playlists/Chill.m3u", "p-s": "/music/_playlists/sam - Chill.m3u"],
                                            exactNames: true)
        #expect(files.claims == ["flow-chill": "p-j", "sp-sam": "p-s"])
    }

    /// NFC and NFD both match (Navidrome keeps the file system's form).
    @Test func step0_unicodeForms() {
        let cafe = item("flow-cafe", "Caf\u{E9}", owner: 3, "jordan", created: 1)
        let playlists = [playlist("p1", "Cafe\u{301}")]
        let files = DiscoverIdentity.byFile(items: [cafe], playlists: playlists,
                                            paths: ["p1": "/music/_playlists/Cafe\u{301}.m3u"], exactNames: true)
        #expect(files.claims == ["flow-cafe": "p1"])
    }

    /// No file evidence (no paths: an older Navidrome, a failed read): nothing claimed by file and no leftover, so D203
    /// decides as before.
    @Test func noPaths_noEvidence() {
        let playlists = [playlist("p-new", "Chill"), playlist("p-old", "Chill")]
        let files = DiscoverIdentity.byFile(items: [chill], playlists: playlists, paths: [:], exactNames: true)
        #expect(files == .none)
    }

    /// A user who isn't an admin sees only their own items: candidates (bare, prefixed, numbered). One file copy is
    /// claimed; two of their candidates both present claim nothing (never a guess).
    @Test func step0_nonAdminCandidates() {
        let playlists = [playlist("p1", "jordan - Chill")]
        let one = DiscoverIdentity.byFile(items: [chill], playlists: playlists,
                                          paths: ["p1": "/music/_playlists/jordan - Chill.m3u"], exactNames: false)
        #expect(one.claims == ["flow-chill": "p1"])
        let two = DiscoverIdentity.byFile(items: [chill], playlists: [playlist("p1", "Chill"), playlist("p2", "Chill (2)")],
                                          paths: ["p1": "/music/_playlists/Chill.m3u", "p2": "/music/_playlists/Chill (2).m3u"],
                                          exactNames: false)
        #expect(two.claims.isEmpty && two.leftovers.isEmpty)
    }

    // MARK: - Fix round 1

    /// I1 (c): jordan's and sam's "Chill" made at the same moment, listed sam's first here but written by Aurral the other
    /// way round (the order Magpie sees isn't the one Aurral sorted): Magpie predicts sam bare and jordan prefixed, finds
    /// "Chill" and "sam - Chill". The prediction "jordan - Chill" is missing and "sam - Chill" is unexplained: the group
    /// claims nothing (D203 decides), never sam's file for jordan.
    @Test func guard_crossOwnerMispredictionClaimsNothing() {
        let jordans = item("flow-j", "Chill", owner: 3, "jordan", created: 100)
        let sams = item("flow-s", "Chill", owner: 2, "sam", created: 100)
        let playlists = [playlist("p-bare", "Chill"), playlist("p-sam", "sam - Chill")]
        let paths = ["p-bare": "/music/_playlists/Chill.m3u", "p-sam": "/music/_playlists/sam - Chill.m3u"]
        let wrong = DiscoverIdentity.byFile(items: [sams, jordans], playlists: playlists, paths: paths, exactNames: true)
        #expect(wrong.claims.isEmpty, "\(wrong.claims)")
        let right = DiscoverIdentity.byFile(items: [jordans, sams], playlists: playlists, paths: paths, exactNames: true)
        #expect(right.claims == ["flow-j": "p-bare", "flow-s": "p-sam"])
    }

    /// I1 (c): a two-owner group with one predicted file missing claims nothing, not even the file that is there.
    @Test func guard_crossOwnerMissingPredictionClaimsNothing() {
        let jordans = item("flow-j", "Chill", owner: 3, "jordan", created: 100)
        let sams = item("flow-s", "Chill", owner: 2, "sam", created: 200)
        let files = DiscoverIdentity.byFile(items: [jordans, sams], playlists: [playlist("p-bare", "Chill")],
                                            paths: ["p-bare": "/music/_playlists/Chill.m3u"], exactNames: true)
        #expect(files == .none)
    }

    /// I1 (c), candidate mode: jordan (not an admin) sees only his own "Chill"; sam's older "Chill" is public in
    /// Navidrome as `Chill.m3u`. A bare file could be anyone's: it is never claimed for jordan.
    @Test func candidates_samsPublicChillNeverJordans() {
        let files = DiscoverIdentity.byFile(items: [chill], playlists: [playlist("p-sam", "Chill")],
                                            paths: ["p-sam": "/music/_playlists/Chill.m3u"], exactNames: false)
        #expect(files.claims.isEmpty)
        // Beside jordan's own prefixed file, the unexplained bare one holds the whole group back.
        let both = DiscoverIdentity.byFile(items: [chill], playlists: [playlist("p-sam", "Chill"), playlist("p-j", "jordan - Chill")],
                                           paths: ["p-sam": "/music/_playlists/Chill.m3u", "p-j": "/music/_playlists/jordan - Chill.m3u"],
                                           exactNames: false)
        #expect(both.claims.isEmpty)
    }

    /// M2: a playlist Navidrome's native list didn't give (past the page bound, or dropped for its id) is no evidence,
    /// never an old copy; only one listed with no file (an empty path), or at 2.13's folder, is.
    @Test func unlisted_isNoEvidence() {
        let playlists = [playlist("p-new", "Chill"), playlist("p-unlisted", "Chill"), playlist("p-api", "jordan - Chill")]
        let files = DiscoverIdentity.byFile(items: [chill], playlists: playlists,
                                            paths: ["p-new": "/music/_playlists/Chill.m3u", "p-api": ""], exactNames: true)
        #expect(files.claims == ["flow-chill": "p-new"])
        #expect(files.leftovers == ["p-api": "flow-chill"])
    }

    /// M5: step 0 runs only on Aurral 3's contract (`api.version` 2, Aurral 3.x): never on 2.13, a contract 3, or before
    /// the bootstrap is read.
    @Test func step0_onlyOnContract2() {
        let playlists = [playlist("p-new", "Chill"), playlist("p-old", "Chill")]
        let paths = ["p-new": "/music/_playlists/Chill.m3u", "p-old": "/music/aurral-weekly-flow/_playlists/Chill.m3u"]
        func evidence(_ bootstrap: AurralBootstrap?) -> DiscoverIdentity.FileEvidence? {
            DiscoverIdentity.fileEvidence(bootstrap: bootstrap, items: [chill], playlists: playlists, paths: paths, exactNames: true)
        }
        #expect(evidence(AurralBootstrap(appVersion: "3.0.1", apiVersion: 2, features: []))?.claims == ["flow-chill": "p-new"])
        #expect(evidence(AurralBootstrap(appVersion: "2.13.0", apiVersion: 1, features: ["discover", "flows"])) == nil)
        #expect(evidence(AurralBootstrap(appVersion: "3.2.0", apiVersion: 3, features: [])) == nil)
        #expect(evidence(AurralBootstrap(appVersion: "2.10.0", apiVersion: nil, features: [])) == nil)
        #expect(evidence(nil) == nil)
    }

    /// A playlist at a current path no item's file name fits is no leftover (it is still at Aurral's folder): D203's.
    @Test func currentPathUnknownFile_notALeftover() {
        let playlists = [playlist("p-new", "Chill"), playlist("p-odd", "Chill (7)")]
        let files = DiscoverIdentity.byFile(items: [chill], playlists: playlists,
                                            paths: ["p-new": "/music/_playlists/Chill.m3u", "p-odd": "/music/_playlists/Chill (7).m3u"],
                                            exactNames: true)
        #expect(files.claims == ["flow-chill": "p-new"])
        #expect(files.leftovers.isEmpty)
    }

    // MARK: - Fix round 3

    /// m1 (the reviewer's example): jordan's "Chill" (t0) and jordan's item literally named "sam - Chill" (t1), sam's
    /// "Chill" (t1). Which of the two t1 items Aurral took first decides who gets "sam - Chill" and who "sam - Chill (2)";
    /// Magpie can't know. Only an item whose predicted file is the same in both orders may be claimed: jordan's "Chill".
    @Test func m1_tiedOrderAcrossOwnersNeverCrossClaims() {
        let jordansChill = item("j-chill", "Chill", owner: 3, "jordan", created: 0)
        let jordansLiteral = item("j-literal", "sam - Chill", owner: 3, "jordan", created: 1)
        let samsChill = item("s-chill", "Chill", owner: 2, "sam", created: 1)
        let playlists = [playlist("p-chill", "Chill"), playlist("p-sam", "sam - Chill"), playlist("p-sam2", "sam - Chill (2)")]
        let paths = ["p-chill": "/music/_playlists/Chill.m3u", "p-sam": "/music/_playlists/sam - Chill.m3u",
                     "p-sam2": "/music/_playlists/sam - Chill (2).m3u"]
        for (order, alternative) in [([jordansChill, jordansLiteral, samsChill], [jordansChill, samsChill, jordansLiteral]),
                                     ([jordansChill, samsChill, jordansLiteral], [jordansChill, jordansLiteral, samsChill])] {
            let files = DiscoverIdentity.byFile(items: order, playlists: playlists, paths: paths, exactNames: true,
                                                alternativeOrder: alternative)
            #expect(files.claims == ["j-chill": "p-chill"], "\(files.claims)")
        }
    }

    /// m2b: the same-named items of a playlist (D182 as amended) through one name index: the same answer as asking every
    /// item one by one (the old `flowPlaylists`-per-item way), on a seeded fixture with prefixes, older forms, file-name
    /// forms and copy numbers.
    @Test func m2b_nameIndexMatchesThePerItemWay() {
        var seed: UInt64 = 0x2029_0B03
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        let names = ["Chill", "chill", "Focus", "Rock/Pop", "Caf\u{E9}", "Mix (2)", "Mix"]
        let users = ["jordan", "sam", "alex"]
        let items = (0..<60).map { item("i\($0)", names[next(names.count)], owner: next(3), users[next(3)], created: 0) }
        func form(_ kind: Int, _ flow: AurralFlow) -> String {
            switch kind {
            case 0: return flow.name
            case 1: return (flow.ownerUsername ?? "") + " - " + flow.name
            case 2: return "[A] " + flow.name
            case 3: return flow.name + " (3)"
            case 4: return "Aurral Shared " + flow.name
            case 5: return flow.name.replacingOccurrences(of: "/", with: "_")
            default: return "Unrelated"
            }
        }
        let index = DiscoverRules.SameNameIndex(items: items)
        for n in 0..<60 {
            let list = playlist("p\(n)", form(next(7), items[next(items.count)]))
            let old = Set(items.filter { !DiscoverRules.flowPlaylists(flows: [$0], playlists: [list]).isEmpty }.map(\.id))
            #expect(index.itemIds(named: list.name) == old, "\(list.name)")
        }
    }

    /// m2b: 500 items × 500 playlists fold each name a bounded number of times per item and per playlist (linear), never
    /// once per pair. Counted through the injected fold, not timed.
    @Test func m2b_fiveHundredSquaredIsLinear() {
        final class Counter: @unchecked Sendable { var calls = 0 }
        let counter = Counter()
        let fold: (String) -> String = { counter.calls += 1; return DiscoverRules.normalised($0) }
        let items = (0..<500).map { item("i\($0)", "Flow \($0)", owner: $0 % 7, "user\($0 % 7)", created: 0) }
        let index = DiscoverRules.SameNameIndex(items: items, normalise: fold)
        var hits = 0
        for n in 0..<500 { hits += index.itemIds(named: "Flow \(n) (2)", normalise: fold).count }
        #expect(hits == 500)
        #expect(counter.calls <= 500 * 20 + 500 * 4, "\(counter.calls) folds")
    }

    /// m1: with no tie across owners the two orders agree and every item is claimed.
    @Test func m1_ordersAgreeClaimEverything() {
        let jordans = item("j", "Chill", owner: 3, "jordan", created: 0)
        let sams = item("s", "Chill", owner: 2, "sam", created: 5)
        let files = DiscoverIdentity.byFile(items: [jordans, sams], playlists: [playlist("p1", "Chill"), playlist("p2", "sam - Chill")],
                                            paths: ["p1": "/music/_playlists/Chill.m3u", "p2": "/music/_playlists/sam - Chill.m3u"],
                                            exactNames: true, alternativeOrder: [sams, jordans])
        #expect(files.claims == ["j": "p1", "s": "p2"])
    }
}
