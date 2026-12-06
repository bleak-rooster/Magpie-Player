import CoreGraphics
import SwiftUI
import UIKit
import Foundation
import Testing
@testable import Magpie

/// Round 32 I1 (owner, 2026-12-06; PD4): the row swipe measures "from the leading edge" against the window it is in,
/// not the whole screen. In Split View, Slide Over or a Stage Manager window on iPad the screen is far wider than the
/// window, so in a right-to-left language a touch beside the window's edge (the back swipe's) used to count as mid-row.
extension StackSwipeTests {
    @Test func usesWindowWidthNotScreen() throws {
        // A 507 pt Split View window on a 1210 pt wide screen, right to left: 12 pt from the window's leading edge.
        let x = StackSwipeRules.distanceFromLeadingEdge(x: 495, columnWidth: 507, rightToLeft: true)
        #expect(x == 12)
        #expect(!StackSwipeRules.shouldBegin(translation: CGSize(width: -30, height: 0), startX: x), "the back swipe's")
        // Mid-row in that window: a swipe.
        let mid = StackSwipeRules.distanceFromLeadingEdge(x: 250, columnWidth: 507, rightToLeft: true)
        #expect(StackSwipeRules.shouldBegin(translation: CGSize(width: -30, height: 0), startX: mid))
        // Left to right, the window's own x is the distance, whatever the width.
        #expect(StackSwipeRules.distanceFromLeadingEdge(x: 40, columnWidth: 507, rightToLeft: false) == 40)
        // Before the window has been measured (0), a right-to-left touch isn't mistaken for the edge.
        #expect(StackSwipeRules.distanceFromLeadingEdge(x: 40, columnWidth: 0, rightToLeft: true) >= StackSwipeRules.leadingEdgeInset)
        // And the screen's width is read nowhere in the swipe.
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Screens/Shared/StackSwipe.swift"), encoding: .utf8)
        #expect(!source.contains("UIScreen.main"), "StackSwipe still reads the screen's width")
        // Fix round 1 (M3): the drag is measured in the column's own space, not the window's.
        #expect(source.contains("coordinateSpace: .named(StackSwipeRules.columnSpace)"))
        #expect(!source.contains("coordinateSpace: .global"))
    }

    /// Round 32 I1 fix round 1 (M3): beside the iPad's sidebar (here 320 pt), a row at the column's leading edge is at
    /// 0 in the column's space, so the 24 pt guard for the back swipe still applies; the column's width is what rows
    /// see. Outside any column (a sheet), the space falls back to window coordinates, as the swipe always measured.
    @MainActor @Test func columnSpaceStartsAtTheColumnBesideASidebar() async throws {
        @MainActor final class Probe {
            var inColumn: CGRect?
            var inWindow: CGRect?
            var width: CGFloat?
            var unnamed: CGRect?
        }
        struct Row: View {
            let probe: Probe
            @Environment(\.stackSwipeColumnWidth) private var width
            var body: some View {
                Color.red.frame(height: 44)
                    .onGeometryChange(for: [CGRect].self) {
                        [$0.frame(in: .named(StackSwipeRules.columnSpace)), $0.frame(in: .global)]
                    } action: { frames in
                        probe.inColumn = frames[0]
                        probe.inWindow = frames[1]
                    }
                    .onChange(of: width, initial: true) { _, w in probe.width = w }
            }
        }
        let probe = Probe()
        let view = HStack(spacing: 0) {
            Color.blue.frame(width: 320)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(StackSwipeRules.columnSpace)) } action: {
                    probe.unnamed = $0
                }
            VStack { Row(probe: probe); Spacer() }.stackSwipeColumn()
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1210, height: 834)
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        #expect(await eventually { host.view.layoutIfNeeded(); return probe.width == 890 && probe.inColumn != nil })
        #expect(probe.inColumn?.minX == 0, "the row's leading edge in the column: \(String(describing: probe.inColumn))")
        #expect(probe.inWindow?.minX == 320, "and in the window: \(String(describing: probe.inWindow))")
        #expect(probe.width == 890, "rows see the column's width")
        // Outside a named column: window coordinates (the old behaviour, e.g. in a sheet).
        #expect(probe.unnamed?.minX == 0)
        // So a touch 12 pt into the column is the back swipe's, though it is 332 pt into the window.
        #expect(!StackSwipeRules.shouldBegin(translation: CGSize(width: 30, height: 0), startX:
            StackSwipeRules.distanceFromLeadingEdge(x: 12, columnWidth: 890, rightToLeft: false)))
    }

    /// Fix round 2 (m2): the tabs name a column for what's presented over them, and each tab's stack names its own
    /// inside it. A row resolves to the nearest one: its space and its width, not the outer one's.
    @MainActor @Test func nearestColumnWins() async throws {
        @MainActor final class Probe {
            var inColumn: CGRect?
            var width: CGFloat?
            var outer: CGRect?
        }
        struct Row: View {
            let probe: Probe
            @Environment(\.stackSwipeColumnWidth) private var width
            var body: some View {
                Color.red.frame(height: 44)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(StackSwipeRules.columnSpace)) } action: {
                        probe.inColumn = $0
                    }
                    .onChange(of: width, initial: true) { _, w in probe.width = w }
            }
        }
        let probe = Probe()
        // The outer column starts 100 pt into the window; the inner one 320 pt further in (a sidebar's width).
        let view = HStack(spacing: 0) {
            Color.blue.frame(width: 320)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(StackSwipeRules.columnSpace)) } action: {
                    probe.outer = $0
                }
            VStack { Row(probe: probe); Spacer() }.stackSwipeColumn()
        }
        .stackSwipeColumn()
        .padding(.leading, 100)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1210, height: 834)
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        #expect(await eventually { host.view.layoutIfNeeded(); return probe.width == 790 && probe.inColumn != nil })
        #expect(probe.inColumn?.minX == 0, "the row in the inner column: \(String(describing: probe.inColumn))")
        #expect(probe.width == 790, "the inner column's width, not the outer's 1110")
        #expect(probe.outer?.minX == 0, "the sidebar sits at the outer column's edge: \(String(describing: probe.outer))")
    }
}
