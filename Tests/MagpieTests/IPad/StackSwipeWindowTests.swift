import CoreGraphics
import Foundation
import Testing
@testable import Magpie

/// Round 32 I1 (owner, 2026-12-06; PD4): the row swipe measures "from the leading edge" against the window it is in,
/// not the whole screen. In Split View, Slide Over or a Stage Manager window on iPad the screen is far wider than the
/// window, so in a right-to-left language a touch beside the window's edge (the back swipe's) used to count as mid-row.
extension StackSwipeTests {
    @Test func usesWindowWidthNotScreen() throws {
        // A 507 pt Split View window on a 1210 pt wide screen, right to left: 12 pt from the window's leading edge.
        let x = StackSwipeRules.distanceFromLeadingEdge(x: 495, windowWidth: 507, rightToLeft: true)
        #expect(x == 12)
        #expect(!StackSwipeRules.shouldBegin(translation: CGSize(width: -30, height: 0), startX: x), "the back swipe's")
        // Mid-row in that window: a swipe.
        let mid = StackSwipeRules.distanceFromLeadingEdge(x: 250, windowWidth: 507, rightToLeft: true)
        #expect(StackSwipeRules.shouldBegin(translation: CGSize(width: -30, height: 0), startX: mid))
        // Left to right, the window's own x is the distance, whatever the width.
        #expect(StackSwipeRules.distanceFromLeadingEdge(x: 40, windowWidth: 507, rightToLeft: false) == 40)
        // Before the window has been measured (0), a right-to-left touch isn't mistaken for the edge.
        #expect(StackSwipeRules.distanceFromLeadingEdge(x: 40, windowWidth: 0, rightToLeft: true) >= StackSwipeRules.leadingEdgeInset)
        // And the screen's width is read nowhere in the swipe.
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Screens/Shared/StackSwipe.swift"), encoding: .utf8)
        #expect(!source.contains("UIScreen.main"), "StackSwipe still reads the screen's width")
    }
}
