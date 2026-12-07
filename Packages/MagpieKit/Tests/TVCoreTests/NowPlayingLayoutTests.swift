import Foundation
import Testing
@testable import TVCore

/// Round 33 N1 (owner, 2026-12-08): Now Playing is laid out from the space it is given (D508): nothing is a fixed
/// size that can run off a television's screen.
struct NowPlayingLayoutTests {
    /// The 1080p safe area (1920×1080 points less tvOS's 80/60 insets), which a 4K TV shares in points.
    @Test func fitsTheSafeArea() {
        let l = TVNowPlayingLayout(width: 1760, height: 960)
        // The cover and the words beside it, then the scrubber and the transport row, all fit the height.
        #expect(l.coverSide + l.sectionGap * 2 + l.controlsHeight <= 960)
        #expect(l.coverSide + l.columnGap + l.minimumTextWidth <= 1760)
        #expect(l.coverSide >= 400)   // a cover, not a thumbnail
        // The Queue and Lyrics pages: their smaller cover and the list beside it fit the width.
        #expect(l.sideCoverSide + l.columnGap * 2 + l.minimumTextWidth * 1.5 <= 1760)
        #expect(l.sideCoverSide <= 960 * 0.5)
    }

    /// Smaller (an overscan-trimmed or zoomed screen) and odd sizes scale down and never go negative.
    @Test func scalesWithTheSpace() {
        let big = TVNowPlayingLayout(width: 1760, height: 960)
        let small = TVNowPlayingLayout(width: 1200, height: 640)
        #expect(small.coverSide < big.coverSide)
        #expect(small.coverSide + small.sectionGap * 2 + small.controlsHeight <= 640)
        let tall = TVNowPlayingLayout(width: 900, height: 1600)
        #expect(tall.coverSide + tall.columnGap + tall.minimumTextWidth <= 900)
        for (w, h) in [(0.0, 0.0), (-10.0, 300.0), (Double.nan, 400.0), (300.0, Double.infinity)] {
            let l = TVNowPlayingLayout(width: w, height: h)
            #expect(l.coverSide >= 0 && l.coverSide.isFinite)
            #expect(l.sideCoverSide >= 0 && l.sideCoverSide.isFinite)
            #expect(l.columnGap >= 0 && l.sectionGap >= 0)
        }
    }
}
