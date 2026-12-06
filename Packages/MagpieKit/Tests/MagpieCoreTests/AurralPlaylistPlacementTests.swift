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

    /// Fix round 1 (design H2): In both is the union of In Discover and In Playlists; flows also in All, as D188.
    @Test func inBoth_isTheUnion() {
        let p = AurralPlaylistPlacement.inBoth
        #expect(p.listsInDiscover(.ownPlaylist) && p.listsInPlaylistsAll(.ownPlaylist) && p.listsInYours(.ownPlaylist)
                && p.listsOnHomePlaylists(.ownPlaylist), "own playlists: Discover and everywhere In Playlists puts them")
        #expect(p.listsInDiscover(.flow) && p.listsInPlaylistsAll(.flow), "flows: Discover and Playlists › All (D188)")
        #expect(!p.listsInYours(.flow) && !p.listsOnHomePlaylists(.flow), "flows: never Yours or Home's Playlists shelf")
        for item in [AurralPlaylistPlacement.Item.flow, .ownPlaylist, .others] {
            let union = AurralPlaylistPlacement.inDiscover.listsInDiscover(item) || AurralPlaylistPlacement.inPlaylists.listsInDiscover(item)
            #expect(p.listsInDiscover(item) == union, "\(item)")
            #expect(p.listsInYours(item) == AurralPlaylistPlacement.inPlaylists.listsInYours(item), "\(item)")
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
        #expect(AurralPlaylistPlacement.allCases.map(\.title) == ["In Discover", "In Playlists", "In Discover and Playlists"])
        #expect(AurralPlaylistPlacement.allCases.map(\.accessibilityLabel)
                == ["Aurral playlists in Discover", "Aurral playlists in Playlists", "Aurral playlists in Discover and Playlists"])
        #expect(AurralPlaylistPlacement.inBoth.rawValue == "inBoth", "the saved value stays (D188's migration)")
        #expect(AurralPlaylistPlacement.inDiscover.footer == "Flows and Aurral playlists live in Discover.")
        #expect(AurralPlaylistPlacement.inPlaylists.footer
                == "Flows stay in Discover. Your Aurral playlists move to Library \u{203A} Playlists, Home\u{2019}s Playlists shelf and the car\u{2019}s Playlists. They can\u{2019}t be changed there.")
        #expect(AurralPlaylistPlacement.inBoth.footer
                == "Flows and Aurral playlists stay in Discover and also appear in Library \u{203A} Playlists and the car\u{2019}s Playlists. Your Aurral playlists show on Home\u{2019}s Playlists shelf too. They can\u{2019}t be changed there.")
    }

    /// Round 32 I3 (owner, 2026-12-06; iPad design critique M1, D494): an iPad has no car, so its footers leave the
    /// car's Playlists out; the iPhone's are word for word the plan's.
    @Test func footersWithoutTheCar() {
        for placement in AurralPlaylistPlacement.allCases {
            #expect(placement.footer(withCar: true) == placement.footer)
            #expect(!placement.footer(withCar: false).lowercased().contains("car"), "\(placement)")
        }
        #expect(AurralPlaylistPlacement.inDiscover.footer(withCar: false) == "Flows and Aurral playlists live in Discover.")
        #expect(AurralPlaylistPlacement.inPlaylists.footer(withCar: false)
                == "Flows stay in Discover. Your Aurral playlists move to Library \u{203A} Playlists and Home\u{2019}s Playlists shelf. They can\u{2019}t be changed there.")
        #expect(AurralPlaylistPlacement.inBoth.footer(withCar: false)
                == "Flows and Aurral playlists stay in Discover and also appear in Library \u{203A} Playlists. Your Aurral playlists show on Home\u{2019}s Playlists shelf too. They can\u{2019}t be changed there.")
        #expect(AurralPlaylistPlacementCopy.footer(.inBoth, oldCopies: 0, withCar: false)
                == AurralPlaylistPlacement.inBoth.footer(withCar: false))
        #expect(AurralPlaylistPlacementCopy.footer(.inPlaylists, oldCopies: 2, withCar: false)
                == AurralPlaylistPlacement.inPlaylists.footer(withCar: false) + "\n\n" + AurralPlaylistPlacementCopy.oldCopies(2)!)
        #expect(AurralPlaylistPlacementCopy.footer(.inBoth, oldCopies: 2)
                == AurralPlaylistPlacementCopy.footer(.inBoth, oldCopies: 2, withCar: true))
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
