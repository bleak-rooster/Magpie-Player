import Foundation
import Testing
@testable import MagpieCore

/// Round 29 C (owner, 2026-11-23, item 2): "There should be a setting to ensure it is all within Discover or have it as
/// it currently is." The picker that replaces D188's toggle: In Discover (default, Q5) / In Playlists / In both, what each
/// choice moves, the migration of D188's switch, and the words (D365–D368).
@Suite struct AurralPlaylistPlacementTests {
    // MARK: - D365: the choice and its migration

    @Test func placement_defaultInDiscover() {
        #expect(AurralPlaylistPlacement.defaultValue == .inDiscover)
        #expect(AurralPlaylistPlacement.resolved(saved: nil, legacyShowInPlaylists: nil) == .inDiscover)
        #expect(AurralPlaylistPlacement.resolved(saved: "sideways", legacyShowInPlaylists: nil) == .inDiscover,
                "a value that doesn't read is the default")
        #expect(AurralPlaylistPlacement.allCases == [.inDiscover, .inPlaylists, .inBoth], "the picker's order")
    }

    @Test func placement_d188OnMigratesToBoth() {
        #expect(AurralPlaylistPlacement.resolved(saved: nil, legacyShowInPlaylists: true) == .inBoth)
        #expect(AurralPlaylistPlacement.resolved(saved: nil, legacyShowInPlaylists: false) == .inDiscover)
        #expect(AurralPlaylistPlacement.resolved(saved: "inPlaylists", legacyShowInPlaylists: true) == .inPlaylists,
                "a choice already saved wins over the old switch")
    }

    // MARK: - D366: what moves

    @Test func flowsAlwaysStayInDiscover() {
        for placement in AurralPlaylistPlacement.allCases {
            #expect(placement.listsInDiscover(.flow), "\(placement)")
        }
    }

    @Test func inDiscover_unchanged() {
        let p = AurralPlaylistPlacement.inDiscover
        #expect(p.listsInDiscover(.ownPlaylist))
        for item in [AurralPlaylistPlacement.Item.flow, .ownPlaylist] {
            #expect(!p.listsInPlaylistsAll(item) && !p.listsInYours(item) && !p.listsOnHomePlaylists(item))
        }
    }

    @Test func inPlaylists_ownPlaylistsMove() {
        let p = AurralPlaylistPlacement.inPlaylists
        #expect(!p.listsInDiscover(.ownPlaylist), "leaves Discover")
        #expect(p.listsInPlaylistsAll(.ownPlaylist) && p.listsInYours(.ownPlaylist) && p.listsOnHomePlaylists(.ownPlaylist))
        #expect(!p.listsInPlaylistsAll(.flow) && !p.listsInYours(.flow) && !p.listsOnHomePlaylists(.flow),
                "flows stay in Discover only")
    }

    @Test func inBoth_isD188() {
        let p = AurralPlaylistPlacement.inBoth
        for item in [AurralPlaylistPlacement.Item.flow, .ownPlaylist] {
            #expect(p.listsInDiscover(item) && p.listsInPlaylistsAll(item), "\(item): Discover and Playlists › All")
            #expect(!p.listsInYours(item) && !p.listsOnHomePlaylists(item), "\(item): never Yours or Home's shelf (D188)")
        }
    }

    @Test func othersNeverInPlaylists() {
        for placement in AurralPlaylistPlacement.allCases {
            #expect(!placement.listsInPlaylistsAll(.others) && !placement.listsInYours(.others)
                    && !placement.listsOnHomePlaylists(.others), "\(placement)")
            #expect(placement.listsInDiscover(.others), "\(placement): Discover decides by Show everyone's (D190)")
        }
    }

    // MARK: - Copy (plan §8, final)

    @Test func copyIsThePlans() {
        #expect(AurralPlaylistPlacementCopy.title == "Aurral playlists")
        #expect(AurralPlaylistPlacement.allCases.map(\.title) == ["In Discover", "In Playlists", "In both"])
        #expect(AurralPlaylistPlacement.inDiscover.footer == "Flows and Aurral playlists live in Discover.")
        #expect(AurralPlaylistPlacement.inPlaylists.footer
                == "Flows stay in Discover. Your Aurral playlists move to Library \u{203A} Playlists and the car\u{2019}s Playlists.")
        #expect(AurralPlaylistPlacement.inBoth.footer
                == "Flows and Aurral playlists stay in Discover and also appear in Library \u{203A} Playlists and the car. They can\u{2019}t be changed there.")
    }

    @Test func leftoverLineShownOnlyWithCount() {
        #expect(AurralPlaylistPlacementCopy.oldCopies(0) == nil)
        #expect(AurralPlaylistPlacementCopy.oldCopies(-2) == nil)
        #expect(AurralPlaylistPlacementCopy.oldCopies(1)
                == "1 old copy of a flow is still on your Navidrome server. Magpie hides it; you can delete it in Navidrome.")
        #expect(AurralPlaylistPlacementCopy.oldCopies(3)
                == "3 old copies of your flows are still on your Navidrome server. Magpie hides them; you can delete them in Navidrome.")
        #expect(AurralPlaylistPlacementCopy.footer(.inDiscover, oldCopies: 0) == AurralPlaylistPlacement.inDiscover.footer)
        #expect(AurralPlaylistPlacementCopy.footer(.inBoth, oldCopies: 2)
                == AurralPlaylistPlacement.inBoth.footer + "\n\n" + AurralPlaylistPlacementCopy.oldCopies(2)!)
    }
}
