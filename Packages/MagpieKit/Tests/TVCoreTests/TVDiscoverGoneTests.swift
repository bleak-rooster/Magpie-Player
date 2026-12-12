import AurralKit
import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 37 A (owner, 2026-12-13): "Old and deleted aurral playlists/flows are still visible and can be clicked. It should
/// match aurral for that user and not persist old playlists/flows" (D570, D575). On the TV, a playlist an earlier read
/// left out that no Aurral item is named as now was a Discover tile of its own for as long as the music server listed it
/// (fix round 1's M3), and kept itself out of Playlists read after read, so a flow deleted in Aurral whose Navidrome
/// playlist lingered stayed a tile for good. Now, once Aurral has answered for a known user, such a playlist is a tile
/// only when a saved claim (D204) ties it to an item Aurral still lists (a flow renamed before its playlist); otherwise
/// it is gone: no tile under All or Yours, still out of Playlists while the server lists it.

private func playlist(_ id: String, _ name: String, songs: Int = 10, owner: String? = "jordan") -> Playlist {
    Playlist(id: id, name: name, songCount: songs, duration: TimeInterval(songs * 200), coverArtId: "pl-\(id)", owner: owner)
}

private let jordan = AurralUser(id: 1, username: "jordan", role: "admin")

private let navidrome = [
    playlist("p1", "Weekly Flow"),
    playlist("p2", "jordan - Chill Mix"),
    playlist("p4", "Road Trip"),
]

@Suite struct TVDiscoverGoneTests {
    /// jordan deleted "Weekly Flow" in Aurral; Navidrome still lists its playlist. The next read shows no tile for it,
    /// under All or Yours, and keeps it out of Playlists.
    @Test func aDeletedFlowsPlaylistIsNoTileAnywhere() {
        let before = AurralStatus(flows: [AurralFlow(id: "f1", name: "Weekly Flow", ownerUserId: 1, ownerUsername: "jordan"),
                                          AurralFlow(id: "f2", name: "Fresh Finds", ownerUserId: 1, ownerUsername: "jordan")])
            .scoped(to: jordan)
        let first = TVDiscoverSplit(status: before, playlists: navidrome)
        #expect(first.items.contains { $0.playlist?.id == "p1" }, "precondition: the flow's playlist is a tile")

        let after = AurralStatus(flows: [AurralFlow(id: "f2", name: "Fresh Finds", ownerUserId: 1, ownerUsername: "jordan")])
            .scoped(to: jordan)
        let evidence = TVDiscoverEvidence(savedClaims: first.provenClaims, navidromeUsername: "jordan")
        let split = TVDiscoverSplit(status: after, playlists: navidrome, keeping: first.aurralPlaylistIds, evidence: evidence)
        #expect(!split.items.contains { $0.playlist?.id == "p1" }, "no tile under All")
        #expect(!split.yours.contains { $0.playlist?.id == "p1" }, "no tile under Yours")
        #expect(split.items.map(\.name) == ["Fresh Finds"])
        #expect(split.aurralPlaylistIds.contains("p1"), "still out of Playlists while the server lists it")
        #expect(split.playlistsShown(navidrome).map(\.id) == ["p2", "p4"])
    }

    /// Everything deleted: Aurral answers for jordan with nothing. No tile is left, and the saved claims are emptied
    /// (nil would keep the old ones).
    @Test func everythingDeletedLeavesNoTileAndNoClaim() {
        let empty = AurralStatus(flows: []).scoped(to: jordan)
        let split = TVDiscoverSplit(status: empty, playlists: navidrome, keeping: ["p1", "p2"],
                                    evidence: TVDiscoverEvidence(savedClaims: ["f1": "p1", "s1": "p2"]))
        #expect(split.items.isEmpty && split.yours.isEmpty)
        #expect(split.provenClaims == [:], "the claims of items Aurral no longer lists go")
        #expect(split.aurralPlaylistIds == ["p1", "p2"], "still out of Playlists while the server lists them")
    }

    /// A flow renamed before its playlist: the saved claim ties the playlist to an item Aurral still lists, so it stays a
    /// tile (the phone's D75 rule for a renamed flow).
    @Test func aRenamedFlowKeepsItsPlaylistByItsSavedClaim() {
        let renamed = AurralStatus(flows: [AurralFlow(id: "f1", name: "Monday Flow", ownerUserId: 1, ownerUsername: "jordan")])
            .scoped(to: jordan)
        let split = TVDiscoverSplit(status: renamed, playlists: navidrome, keeping: ["p1"],
                                    evidence: TVDiscoverEvidence(savedClaims: ["f1": "p1"], navidromeUsername: "jordan"))
        #expect(split.items.contains { $0.playlist?.id == "p1" })
        #expect(split.yours.contains { $0.playlist?.id == "p1" })
    }

    /// R37A fix round 1 (I1): a 2xx `{}` scoped to jordan proves nothing: what was kept stays a tile, claims untouched.
    @Test func anEmptyBodyProvesNothing() throws {
        let empty = try AurralStatus.decode(Data("{}".utf8)).scoped(to: jordan)
        let split = TVDiscoverSplit(status: empty, playlists: navidrome, keeping: ["p1"],
                                    evidence: TVDiscoverEvidence(savedClaims: ["f1": "p1"]))
        #expect(split.items.contains { $0.playlist?.id == "p1" })
        #expect(split.provenClaims == nil)
    }

    /// A status that isn't known to be the user's whole answer (no user: Z1's fail-closed scoping) proves nothing: what
    /// was kept stays a tile, as before.
    @Test func aStatusWithNoUserProvesNothing() {
        let unknown = AurralStatus(flows: [AurralFlow(id: "f2", name: "Fresh Finds", ownerUserId: 1)])
        let split = TVDiscoverSplit(status: unknown, playlists: navidrome, keeping: ["p1"])
        #expect(split.items.contains { $0.playlist?.id == "p1" })
    }
}
