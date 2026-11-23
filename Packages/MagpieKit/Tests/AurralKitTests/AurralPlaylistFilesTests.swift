import Foundation
import MagpieCore
import Testing
@testable import AurralKit

/// Round 29 B (owner, 2026-11-23): Aurral 3.0.1's playlist file names (`services/playlists/playlistFiles.ts`
/// `playlistDisplayNames`), ported (D359).
@Suite struct AurralPlaylistFilesTests {
    func item(_ id: String, _ name: String, owner: Int, _ username: String, created: TimeInterval?) -> AurralFlow {
        var flow = AurralFlow(id: id, name: name, ownerUserId: owner, ownerUsername: username)
        flow.createdAt = created.map { Date(timeIntervalSince1970: $0) }
        return flow
    }

    @Test func files_oldestOwnerKeepsBareName() {
        let names = AurralPlaylistFiles.names(items: [
            item("b", "Chill", owner: 2, "sam", created: 200),
            item("a", "Chill", owner: 3, "jordan", created: 100),
        ])
        #expect(names["a"] == "Chill")
        #expect(names["b"] == "sam - Chill")
    }

    @Test func files_laterOwnerPrefixed() {
        // Case and the sanitised form fold together: "chill" is "Chill"'s name for the next owner.
        let names = AurralPlaylistFiles.names(items: [
            item("a", "Chill", owner: 3, "jordan", created: 100),
            item("b", "chill", owner: 2, "sam", created: 200),
            item("c", "Focus", owner: 2, "sam", created: 300),
        ])
        #expect(names == ["a": "Chill", "b": "sam - chill", "c": "Focus"])
    }

    @Test func files_copyNumbers() {
        // A second "Mix" of sam's (the name's owner) keeps no prefix but is numbered; a prefixed name still taken too.
        let names = AurralPlaylistFiles.names(items: [
            item("m1", "Mix", owner: 2, "sam", created: 100),
            item("m2", "Mix", owner: 2, "sam", created: 200),
            item("m3", "Mix", owner: 2, "sam", created: 300),
            item("j1", "Mix", owner: 3, "jordan", created: 400),
            item("j2", "Mix", owner: 3, "jordan", created: 500),
        ])
        #expect(names == ["m1": "Mix", "m2": "Mix (2)", "m3": "Mix (3)", "j1": "jordan - Mix", "j2": "jordan - Mix (2)"])
    }

    @Test func files_withoutDateSortLastById() {
        let names = AurralPlaylistFiles.names(items: [
            item("z", "Chill", owner: 2, "sam", created: nil),
            item("y", "Chill", owner: 4, "alex", created: nil),
            item("x", "Chill", owner: 3, "jordan", created: 900),
        ])
        #expect(names == ["x": "Chill", "y": "alex - Chill", "z": "sam - Chill"])
    }

    @Test func files_sanitiseMatchesAurral() {
        #expect(AurralPlaylistFiles.sanitize(#"  AC/DC: "Best" <of> a|b?c*d\e  "#) == "AC_DC_ _Best_ _of_ a_b_c_d_e")
        let names = AurralPlaylistFiles.names(items: [
            item("a", "Rock/Pop", owner: 3, "jordan", created: 1),
            item("b", "Rock:Pop", owner: 2, "sam", created: 2),   // same file name once sanitised
        ])
        #expect(names == ["a": "Rock_Pop", "b": "sam - Rock_Pop"])
    }

    @Test func files_nonAdminCandidates() {
        let mine = item("a", "Chill", owner: 3, "jordan", created: 1)
        let candidates = AurralPlaylistFiles.candidates(for: mine)
        #expect(candidates.first == "Chill")
        #expect(candidates.contains("jordan - Chill"))
        #expect(candidates.contains("Chill (2)") && candidates.contains("Chill (99)"))
        #expect(candidates.contains("jordan - Chill (2)") && candidates.contains("jordan - Chill (99)"))
        #expect(!candidates.contains("Chill (100)") && !candidates.contains("Chill (1)"))
        #expect(candidates.count == 2 * 99)
    }

    @Test func currentFile_onlyAurral3sFolder() {
        #expect(AurralPlaylistFiles.currentFileName(path: "/music/_playlists/Chill.m3u") == "Chill")
        #expect(AurralPlaylistFiles.currentFileName(path: #"D:\Music\_playlists\Chill (2).m3u"#) == "Chill (2)")
        #expect(AurralPlaylistFiles.currentFileName(path: "/music/aurral-weekly-flow/_playlists/Chill.m3u") == nil)
        #expect(AurralPlaylistFiles.currentFileName(path: "/music/_playlists/Chill.nsp") == nil)
        #expect(AurralPlaylistFiles.currentFileName(path: "/music/playlists/Chill.m3u") == nil)
        #expect(AurralPlaylistFiles.currentFileName(path: "") == nil)
        #expect(AurralPlaylistFiles.currentFileName(path: nil) == nil)
        #expect(AurralPlaylistFiles.currentFileName(path: "/music/_playlists/.m3u") == nil)
    }

    /// Seeded: whatever the names, owners and dates, every item gets a file name, no two alike (case folded), each one
    /// either the sanitised name or its owner's prefixed form, with or without a copy number; and each item's own
    /// candidates (a non-admin's) hold its exact name.
    @Test func files_seededNamesAreUniqueAndCandidatesHoldThem() {
        var seed: UInt64 = 0x5EED_2029
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        let words = ["Chill", "chill", "Mix", "Rock/Pop", "Rock:Pop", " Focus ", "Caf\u{E9}", "A|B"]
        let users = [(1, "jordan"), (2, "sam"), (3, "alex")]
        for _ in 0..<200 {
            let items = (0..<next(12) + 1).map { index -> AurralFlow in
                let user = users[next(users.count)]
                return item("i\(index)", words[next(words.count)], owner: user.0, user.1,
                            created: next(4) == 0 ? nil : TimeInterval(next(5)))
            }
            let names = AurralPlaylistFiles.names(items: items)
            #expect(names.count == items.count)
            #expect(Set(names.values.map { $0.lowercased() }).count == names.count, "\(names)")
            for flow in items {
                let name = names[flow.id] ?? ""
                #expect(AurralPlaylistFiles.candidates(for: flow).contains(name), "\(flow.name) → \(name)")
            }
        }
    }

    // MARK: - Fix round 1 (review I1, M1): Aurral 3.0.1's `playlistDisplayNames` exactly

    /// I1 (a): equal `createdAt` keeps Aurral's own order (its stable sort over flows, then static playlists, as listed),
    /// never the ids' order. Here the ids sort the other way round.
    @Test func files_tiedCreatedAtFollowListedOrder() {
        let names = AurralPlaylistFiles.names(items: [
            item("z-jordan", "Chill", owner: 3, "jordan", created: 100),
            item("a-sam", "Chill", owner: 2, "sam", created: 100),
        ])
        #expect(names == ["z-jordan": "Chill", "a-sam": "sam - Chill"])
        let undated = AurralPlaylistFiles.names(items: [
            item("z-jordan", "Chill", owner: 3, "jordan", created: nil),
            item("a-sam", "Chill", owner: 2, "sam", created: nil),
        ])
        #expect(undated == ["z-jordan": "Chill", "a-sam": "sam - Chill"])
    }

    /// I1 (b): a later owner without a username keeps the bare name (`prefixedName`'s fallback), numbered, and holds
    /// its place in the numbering.
    @Test func files_noUsernameFallsBackToBareAndNumbers() {
        var anonymous = AurralFlow(id: "b", name: "Chill", ownerUserId: 2, ownerUsername: nil)
        anonymous.createdAt = Date(timeIntervalSince1970: 200)
        let names = AurralPlaylistFiles.names(items: [
            item("a", "Chill", owner: 3, "jordan", created: 100), anonymous,
            item("c", "Chill", owner: 3, "jordan", created: 300),
        ])
        #expect(names == ["a": "Chill", "b": "Chill (2)", "c": "Chill (3)"])
    }

    /// M1: Aurral adds " (n)" to the name as given and sanitises (and trims) after: a trailing space stays inside.
    @Test func files_copyNumberOnUnsanitisedName() {
        let names = AurralPlaylistFiles.names(items: [
            item("a", "Chill ", owner: 3, "jordan", created: 1),
            item("b", "Chill ", owner: 3, "jordan", created: 2),
            item("c", "A/B", owner: 3, "jordan", created: 3),
            item("d", "A:B", owner: 3, "jordan", created: 4),
        ])
        #expect(names == ["a": "Chill", "b": "Chill  (2)", "c": "A_B", "d": "A_B (2)"])
    }

    /// M1: the keys are JavaScript's `toLowerCase()`, with no Unicode-equivalence folding: "Café" written precomposed and
    /// decomposed are two names to Aurral, so the second owner keeps it bare.
    @Test func files_keysWithoutUnicodeFolding() {
        let names = AurralPlaylistFiles.names(items: [
            item("a", "Caf\u{E9}", owner: 3, "jordan", created: 1),
            item("b", "Cafe\u{301}", owner: 2, "sam", created: 2),
        ])
        #expect(names["a"].map { Array($0.unicodeScalars) } == Array("Caf\u{E9}".unicodeScalars))
        #expect(names["b"].map { Array($0.unicodeScalars) } == Array("Cafe\u{301}".unicodeScalars))
    }

    /// M1: the bound is applied after sorting: the oldest owner listed last still keeps the bare name.
    @Test func files_capAfterSorting() {
        let many = (0..<AurralPlaylistFiles.maxItems).map {
            item("j\($0)", $0 == 0 ? "Chill" : "Song \($0)", owner: 3, "jordan", created: TimeInterval(1000 + $0))
        }
        let names = AurralPlaylistFiles.names(items: many + [item("s", "Chill", owner: 2, "sam", created: 0)])
        #expect(names["s"] == "Chill")
        #expect(names["j0"] == "jordan - Chill")
        #expect(names.count == AurralPlaylistFiles.maxItems, "the newest one is past the bound")
        #expect(names["j\(AurralPlaylistFiles.maxItems - 1)"] == nil)
    }

    /// M1: owners compare by Aurral user id only (`ownerUserId ?? null`): two items with no owner id are one owner's.
    @Test func files_noOwnerIdIsOneOwner() {
        let first = AurralFlow(id: "a", name: "Chill", ownerUserId: nil, ownerUsername: "jordan")
        let second = AurralFlow(id: "b", name: "Chill", ownerUserId: nil, ownerUsername: "sam")
        #expect(AurralPlaylistFiles.names(items: [first, second]) == ["a": "Chill", "b": "Chill (2)"])
    }

    @Test func contract2_isAurral3WithApiVersion2() {
        #expect(AurralPlaylistFiles.isContract2(appVersion: "3.0.1", apiVersion: 2))
        #expect(AurralPlaylistFiles.isContract2(appVersion: "v3.1.0", apiVersion: 2))
        #expect(!AurralPlaylistFiles.isContract2(appVersion: "2.13.0", apiVersion: 1))
        #expect(!AurralPlaylistFiles.isContract2(appVersion: "2.13.0", apiVersion: 2))
        #expect(!AurralPlaylistFiles.isContract2(appVersion: "3.0.1", apiVersion: 3))
        #expect(!AurralPlaylistFiles.isContract2(appVersion: nil, apiVersion: 2))
    }
}
