import CoreGraphics
import DesignSystem
import Testing
@testable import Magpie

/// Round 34 I1 (owner, 2026-12-09: "the landscape view of the now playing looks terrible and has to be corrected"):
/// the two-column plan for a landscape iPad (D444 as amended by D535). The art is the big half (at most half the width
/// beside the gap, at most 720 pt, as tall as the room below the top bar allows, whole points); the right column is as
/// tall as the art, so its title lines up with the art's top and its bottom row with the art's bottom, with Up next
/// filling the rows between; the pair is centred both ways; in lyrics mode the column takes the room's full height.
/// The sizes are each review iPad's landscape page (the full-screen cover keeps to the safe area: 24 pt status bar,
/// 20 pt home indicator) less the page's 24 pt side and 16 pt top and bottom padding.
@Suite struct NowPlayingLandscapePlanTests {
    /// Title and artist 60, scrubber 50, transport 76, bottom row 44: four parts, four gaps (with the filler).
    private static let parts: CGFloat = 60 + 50 + 76 + 44
    private static let xl = Tokens.Spacing.xl

    private static func plan(_ available: CGSize, lyrics: Bool = false, top: CGFloat = 44,
                             parts: CGFloat = parts, upcoming: Int = 7) -> NowPlayingLayout.ColumnsPlan {
        NowPlayingLayout.columnsPlan(available: available, top: top, rightParts: parts, rightGaps: 4, rowHeight: 52,
                                     headerHeight: 18, upcoming: upcoming, lyrics: lyrics)
    }

    /// iPad Pro 13-inch, landscape (1376 × 1032; page 1376 × 988).
    @Test func pro13() {
        let p = Self.plan(CGSize(width: 1376 - 48, height: 988 - 32))
        #expect(p.side == 640, "half of 1280 beside the gap, under the room's 892")
        #expect(p.leftWidth == 640)
        #expect(p.rightWidth == 560)
        #expect(p.pairWidth == 640 + NowPlayingLayout.columnGap + 560)
        #expect(p.columnHeight == 640, "the column is as tall as the art")
        #expect(p.fillerHeight == 640 - Self.parts - 4 * Self.xl)
        #expect(p.upNextRows == 5)
        #expect(p.spacing == Self.xl && p.fits)
    }

    /// iPad Pro 11-inch, landscape (1210 × 834; page 1210 × 790).
    @Test func pro11() {
        let p = Self.plan(CGSize(width: 1210 - 48, height: 790 - 32))
        #expect(p.side == 557)
        #expect(p.rightWidth == 557)
        #expect(p.pairWidth == 557 + NowPlayingLayout.columnGap + 557)
        #expect(p.columnHeight == 557)
        #expect(p.upNextRows == 3)
    }

    /// iPad mini, landscape (1133 × 744; page 1133 × 700).
    @Test func mini() {
        let p = Self.plan(CGSize(width: 1133 - 48, height: 700 - 32))
        #expect(p.side == 518, "whole points")
        #expect(p.rightWidth == 519)
        #expect(p.columnHeight == 518)
        #expect(p.upNextRows == 3)
    }

    /// A short, wide window: the room below the top bar sets the art, and the column still matches it.
    @Test func shortWindowTheHeightSetsTheArt() {
        let p = Self.plan(CGSize(width: 1328, height: 500))
        let room = 500 - 44 - Self.xl
        #expect(p.side == room)
        #expect(p.columnHeight == room)
        #expect(p.upNextRows == 1)
    }

    /// Lyrics fill the room's full height in the right column; the art keeps its size, centred beside them.
    @Test func lyricsTakeTheRoomsFullHeight() {
        let size = CGSize(width: 1133 - 48, height: 700 - 32)
        let p = Self.plan(size, lyrics: true)
        let room = size.height - 44 - Self.xl
        #expect(p.side == 518)
        #expect(p.columnHeight == room)
        #expect(p.fillerHeight == room - Self.parts - 4 * Self.xl)
        #expect(p.upNextRows == 0, "no Up next beside the lyrics")
    }

    /// The largest standard text: parts taller than the art make the column taller (up to the room), never cut.
    @Test func partsTallerThanTheArtGrowTheColumn() {
        let size = CGSize(width: 1133 - 48, height: 700 - 32)
        let tall: CGFloat = 480
        let p = Self.plan(size, parts: tall)
        #expect(p.side == 518)
        #expect(p.columnHeight == tall + 4 * Self.xl)
        #expect(p.fillerHeight == 0 && p.upNextRows == 0)
        #expect(p.fits)
    }

    /// The art never goes above 720 pt, however big the window.
    @Test func artCap() {
        let p = Self.plan(CGSize(width: 2400, height: 1400))
        #expect(p.side == 720)
        #expect(p.rightWidth == NowPlayingLayout.columnsRightMaxWidth)
    }
}
