import CoreGraphics
import Foundation
import Testing
@testable import Magpie

/// Round 32 I3 (owner, 2026-12-06; iPad design critique M5, D497): what counts as the swipe down that closes Now
/// Playing shown full screen: mostly vertical, downward, at least 80 pt (or flicked that far).
@Suite struct SwipeDownToCloseTests {
    @Test func onlyADownwardSwipeCloses() {
        #expect(SwipeDownToClose.closes(translation: CGSize(width: 4, height: 120), predictedEnd: CGSize(width: 4, height: 160)))
        #expect(SwipeDownToClose.closes(translation: CGSize(width: 0, height: 40), predictedEnd: CGSize(width: 0, height: 300)),
                "a flick")
        #expect(!SwipeDownToClose.closes(translation: CGSize(width: 0, height: 40), predictedEnd: CGSize(width: 0, height: 60)),
                "too short")
        #expect(!SwipeDownToClose.closes(translation: CGSize(width: 0, height: -150), predictedEnd: CGSize(width: 0, height: -300)),
                "upwards")
        #expect(!SwipeDownToClose.closes(translation: CGSize(width: 200, height: 120), predictedEnd: CGSize(width: 300, height: 200)),
                "mostly sideways")
    }

    /// Fix round 1 (I2): only a full-screen page that doesn't scroll closes on a swipe down; where the page scrolls
    /// (accessibility sizes, or a short wide window's fallback column) a downward drag scrolls it instead.
    @Test func onlyAPageThatDoesNotScrollClosesOnASwipe() throws {
        #expect(SwipeDownToClose.isEnabled(fullScreen: true, pageScrolls: false))
        #expect(!SwipeDownToClose.isEnabled(fullScreen: true, pageScrolls: true))
        #expect(!SwipeDownToClose.isEnabled(fullScreen: false, pageScrolls: false), "the phone's sheet has its own drag")
        #expect(!SwipeDownToClose.isEnabled(fullScreen: false, pageScrolls: true))
        // Now Playing's scrolling branch says so to the swipe.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("App/Screens/NowPlaying/NowPlayingView.swift"),
                                encoding: .utf8)
        #expect(source.contains(".environment(\\.nowPlayingPageScrolls, true)"))
    }
}
