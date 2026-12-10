import CoreGraphics
import DesignSystem
import Testing
@testable import Magpie

/// Round 34 I1 (owner, 2026-12-09: "the landscape view of the now playing looks terrible and has to be corrected"):
/// the two-column plan for a landscape iPad (D444 as amended by D535). The right column is as tall as the art, so its
/// title lines up with the art's top and its bottom row with the art's bottom, with Up next filling the rows between;
/// the pair is centred both ways; in lyrics mode the column takes the room's full height.
/// Round 35 I2 (owner, 2026-12-11, on an 11-inch iPad: "completely inappropriately arranged. The album art is
/// overlapping the content on the right", D550, D551): the plan takes the whole page and owns its margins: 48 pt outer
/// margins (easing to 24 in a window narrower than 1000 pt) matching the 48 pt gutter, the art as tall as the room allows beside
/// a right column of at least 440 pt (or 45% of the width, in a narrow window), at most 720 pt. The sizes are each
/// iPad's landscape page: the full-screen cover keeps to the safe area (24 pt status bar, 20 pt home indicator).
@Suite struct NowPlayingLandscapePlanTests {
    /// Title and artist 60, scrubber 50, transport 76, bottom row 44: four parts, four gaps (with the filler).
    private static let parts: CGFloat = 60 + 50 + 76 + 44
    private static let xl = Tokens.Spacing.xl
    private static let gap = NowPlayingLayout.columnGap

    private static func plan(_ page: CGSize, lyrics: Bool = false, top: CGFloat = 44,
                             parts: CGFloat = parts, upcoming: Int = 7) -> NowPlayingLayout.ColumnsPlan {
        NowPlayingLayout.columnsPlan(page: page, top: top, rightParts: parts, rightGaps: 4, rowHeight: 52,
                                     headerHeight: 18, upcoming: upcoming, lyrics: lyrics)
    }

    /// The room below the top bar: the page less its 16 pt top and bottom padding, the top bar and its gap.
    private static func room(_ page: CGSize, top: CGFloat = 44) -> CGFloat { page.height - 32 - top - xl }

    /// Every plan's shape: the pair fits between the margins, the art is square in the room, the column is wide enough.
    private static func expectWellFormed(_ p: NowPlayingLayout.ColumnsPlan, _ page: CGSize,
                                         sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(p.pairWidth == p.side + gap + p.rightWidth, sourceLocation: sourceLocation)
        #expect(p.pairWidth <= page.width - 2 * p.margin + 0.001, "the pair fits between the margins: \(p) in \(page)",
                sourceLocation: sourceLocation)
        #expect(p.side <= room(page) + 0.001, "the art fits the room: \(p)", sourceLocation: sourceLocation)
        #expect(p.side == p.side.rounded(.down), "whole points", sourceLocation: sourceLocation)
        #expect(p.leftWidth == p.side, sourceLocation: sourceLocation)
        #expect(p.rightWidth >= 0.45 * (page.width - 2 * p.margin - gap) - 1 || p.rightWidth >= 440,
                "the column keeps its width: \(p) in \(page)", sourceLocation: sourceLocation)
        #expect(p.columnHeight <= room(page) + 0.001, sourceLocation: sourceLocation)
    }

    /// iPad Pro 13-inch, landscape (1376 × 1032; page 1376 × 988): the art at its 720 pt cap.
    @Test func pro13() {
        let page = CGSize(width: 1376, height: 988)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.margin == 48)
        #expect(p.side == 720, "the cap, under the room's 892 and the width's 792")
        #expect(p.rightWidth == 512)
        #expect(p.pairWidth == 1280, "48 pt margins either side")
        #expect(p.columnHeight == 720, "the column is as tall as the art")
        #expect(p.fillerHeight == 720 - Self.parts - 4 * Self.xl)
        #expect(p.upNextRows == 6)
        #expect(p.spacing == Self.xl && p.fits)
    }

    /// iPad Pro 11-inch, landscape (1210 × 834; page 1210 × 790).
    @Test func pro11() {
        let page = CGSize(width: 1210, height: 790)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.margin == 48)
        #expect(p.side == 626, "the width beside a 440 pt column, under the room's 694")
        #expect(p.rightWidth == 440)
        #expect(p.pairWidth == 1114)
        #expect(p.columnHeight == 626)
        #expect(p.upNextRows == 4)
    }

    /// iPad Air 11-inch and iPad (A16), landscape (1180 × 820; page 1180 × 776): the owner's.
    @Test func air11AndBase() {
        let page = CGSize(width: 1180, height: 776)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.margin == 48)
        #expect(p.side == 596)
        #expect(p.rightWidth == 440)
        #expect(p.pairWidth == 1084, "48 pt margins either side of 1180")
        #expect(p.columnHeight == 596)
        #expect(p.upNextRows == 4)
    }

    /// iPad mini, landscape (1133 × 744; page 1133 × 700).
    @Test func mini() {
        let page = CGSize(width: 1133, height: 700)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.margin == 48)
        #expect(p.side == 549, "whole points")
        #expect(p.rightWidth == 440)
        #expect(p.columnHeight == 549)
        #expect(p.upNextRows == 3)
    }

    /// A Stage Manager window wider than tall but under 1000 pt: the margins ease from 24 pt (at 700) to 48 (at 1000),
    /// and the column is 45% of the width between them.
    @Test func stageManager900x700() {
        let page = CGSize(width: 900, height: 700)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.margin == 40)
        #expect(p.rightWidth == 347)
        #expect(p.side == 425)
        #expect(p.pairWidth == 820)
    }

    /// The narrowest window that gets two columns (700 pt): still side by side, never overlapping.
    @Test func narrowest700x650() {
        let page = CGSize(width: 700, height: 650)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.margin == 24)
        #expect(p.side == 333)
        #expect(p.rightWidth == 271)
    }

    /// A short, wide window: the room below the top bar sets the art, the column takes its 560 pt cap, and the pair is
    /// centred with wider margins.
    @Test func shortWindowTheHeightSetsTheArt() {
        let page = CGSize(width: 1376, height: 532)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.side == Self.room(page))
        #expect(p.columnHeight == Self.room(page))
        #expect(p.rightWidth == NowPlayingLayout.columnsRightMaxWidth)
        #expect(p.upNextRows == 1)
    }

    /// Round 35 I2 (D550): in lyrics mode the column matches the art too (the lyrics fill what the parts leave), and
    /// grows past it only to give the lyrics 200 pt, up to the room.
    @Test func lyricsMatchTheArt() {
        let page = CGSize(width: 1133, height: 700)
        let p = Self.plan(page, lyrics: true)
        #expect(p.side == 549)
        #expect(p.columnHeight == 549)
        #expect(p.fillerHeight == 549 - Self.parts - 4 * Self.xl)
        #expect(p.upNextRows == 0, "no Up next beside the lyrics")
        // Tall parts (the largest standard text) and a short art: the column grows to give the lyrics their 200 pt.
        let q = Self.plan(page, lyrics: true, parts: 300)
        #expect(q.columnHeight == 300 + 4 * Self.xl + 200)
        #expect(q.fillerHeight == 200)
    }

    /// The largest standard text: parts taller than the art make the column taller (up to the room), never cut.
    @Test func partsTallerThanTheArtGrowTheColumn() {
        let page = CGSize(width: 1133, height: 700)
        let tall: CGFloat = 520
        let p = Self.plan(page, parts: tall)
        #expect(p.side == 549)
        #expect(p.columnHeight == tall + 4 * Self.xl)
        #expect(p.fillerHeight == 0 && p.upNextRows == 0)
        #expect(p.fits)
    }

    /// The art never goes above 720 pt, however big the window.
    @Test func artCap() {
        let page = CGSize(width: 2400, height: 1400)
        let p = Self.plan(page)
        Self.expectWellFormed(p, page)
        #expect(p.side == 720)
        #expect(p.rightWidth == NowPlayingLayout.columnsRightMaxWidth)
    }

    /// Every window that gets two columns, 700 to 2000 pt wide in 7 pt steps, at several heights: the plan is well
    /// formed (the art and the column never overlap or leave the page) and the art never shrinks as the window widens.
    @Test func everyWidthIsWellFormed() {
        for height in stride(from: 460.0, through: 1300.0, by: 120) {
            var last: CGFloat = 0
            for width in stride(from: 700.0, through: 2000.0, by: 7) where width > height + 44 {
                let page = CGSize(width: width, height: height)
                let p = Self.plan(page)
                Self.expectWellFormed(p, page)
                #expect(p.side >= last, "the art shrank as the window widened: \(page) \(p.side) < \(last)")
                last = p.side
            }
        }
    }
}
