import CoreGraphics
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
}
