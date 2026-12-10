import DesignSystem
import Foundation
import MagpieCore
import SwiftUI
import Testing
import UIKit
@testable import Magpie

/// Round 32 I1 (owner, 2026-12-06: "identical to the ios version without the carplay features"; PD3, PD4): Now Playing
/// in a regular-width window. Landscape gets two columns (the art left, at most 520 pt; title, scrubber, transport, then
/// Up next or the lyrics filling the right); portrait gets the phone layout centred, at most 600 pt wide; a compact
/// window (Split View, Slide Over, a narrow Stage Manager window) keeps the phone layout exactly. The width decides,
/// never the device. D43/D47 hold per column: no page scroll at the default text size. Hosted in real windows of each
/// size, like `NowPlayingSmallPhoneTests`, so it runs on an iPhone or an iPad simulator alike.
@MainActor @Suite(.serialized) struct NowPlayingIPadLayoutTests {
    @MainActor final class Frames {
        var byPart: [String: CGRect] = [:]
        /// The frames stopped changing before the host's deadline (fix round 2, R1: no flip between arrangements).
        var settled = false
    }

    private func makeModel(_ defaults: UserDefaults) -> AppModel {
        let model = AppModel(store: SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)")),
                             matchIndexDirectory: nil, dataDirectory: nil, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false)
        let titles = ["North by Northwest", "Compass Rose", "Low Tide", "Salt Roads", "Paper Lanterns", "Night Ferry",
                      "Harbour Lights", "Long Way Round"]
        model.player.play(titles.enumerated().map { i, title in
            Song(id: "s\(i + 1)", title: title, artist: "The Midnight Cartographers", album: "Atlas of Small Hours",
                 duration: 200)
        }, startAt: 0)
        return model
    }

    // MARK: - The arrangement each window gets (pure)

    @Test func arrangementFollowsWidthNotDevice() {
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 1376, height: 1032)) == .columns)
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 1210, height: 834)) == .columns)
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 1032, height: 1376)) == .centred)
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 744, height: 1133)) == .centred)
        // Split View halves, Slide Over and every iPhone: the phone layout.
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 375, height: 1000)) == .phone)
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 507, height: 834)) == .phone)
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 678, height: 1032)) == .phone)
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 440, height: 956)) == .phone)
        #expect(NowPlayingLayout.arrangement(for: CGSize(width: 375, height: 667)) == .phone)
    }

    @Test func columnsPlanCapsTheArtAndFillsTheRight() {
        let plan = NowPlayingLayout.columnsPlan(page: CGSize(width: 1376, height: 1032), top: 44,
                                                rightParts: 60 + 50 + 76 + 44, rightGaps: 4, rowHeight: 52,
                                                headerHeight: 18, upcoming: 7)
        // Round 34 I1 (D535): the art is the big part, no longer capped at 520. Round 35 I2 (D550): up to 720 beside a
        // column of at least 440, inside 48 pt margins.
        #expect(plan.side == 720)
        #expect(plan.leftWidth == 720)
        #expect(plan.rightWidth <= NowPlayingLayout.columnsRightMaxWidth)
        #expect(plan.fillerHeight > 300)
        #expect(plan.upNextRows >= 3 && plan.upNextRows <= 7)
        // A short window: the art shrinks with the height, never below 120; rows that don't fit go.
        let short = NowPlayingLayout.columnsPlan(page: CGSize(width: 1048, height: 432), top: 44,
                                                 rightParts: 60 + 50 + 76 + 44, rightGaps: 4, rowHeight: 52,
                                                 headerHeight: 18, upcoming: 7)
        #expect(short.side < 400 && short.side >= 120)
        #expect(short.upNextRows == 0)
        // Never more rows than songs to come.
        let few = NowPlayingLayout.columnsPlan(page: CGSize(width: 1376, height: 1032), top: 44,
                                               rightParts: 230, rightGaps: 4, rowHeight: 52, headerHeight: 18, upcoming: 1)
        #expect(few.upNextRows == 1)
    }

    // MARK: - Hosted, at each review size

    /// iPad Pro 13-inch, landscape: two columns, the art left, the right column top to bottom.
    /// Round 34 I1 (owner, 2026-12-09, D535): the art is the big half (over 520 pt, at most 720), and the right column is
    /// as tall as the art: the title starts at the art's top and the bottom row ends at its bottom.
    @Test func landscape1376x1032ArtIsTheBigHalf() async throws {
        let size = CGSize(width: 1376, height: 1032)
        let (model, cleanup) = makeFixture("landscape")
        defer { cleanup() }
        let frames = Frames()
        let (window, host) = try await Self.host(model, frames, size: size)
        defer { window.isHidden = true }

        #expect(!Self.containsScrollView(host.view), "the page scrolls at the default text size")
        let art = try #require(frames.byPart["art"], "art never laid out: \(frames.byPart.keys.sorted())")
        #expect(art.width > 520.5 && art.width <= 720.5, "art \(art.size)")
        #expect(abs(art.width - art.height) < 1, "the art is square")
        let meta = try #require(frames.byPart["meta"]), bottom = try #require(frames.byPart["bottom"])
        #expect(abs(meta.minY - art.minY) <= 1, "the title starts at the art's top: meta \(meta), art \(art)")
        #expect(abs(bottom.maxY - art.maxY) <= 1, "the bottom row ends at the art's bottom: \(bottom), art \(art)")
        // The right column: title, scrubber, transport, Up next filling, then the bottom row; all beside the art.
        Self.expectFits(frames, in: window.bounds, order: ["top", "meta", "scrubber", "transport", "upNextList", "bottom"])
        for key in ["meta", "scrubber", "transport", "upNextList", "bottom"] {
            guard let frame = frames.byPart[key] else { continue }
            #expect(frame.minX >= art.maxX - 0.5, "\(key) \(frame) isn't right of the art \(art)")
        }
        #expect(art.minY >= (frames.byPart["top"]?.maxY ?? 0) - 0.5, "the art sits below the top bar")
        #expect(window.bounds.contains(art))
        // Up next fills the room the right column leaves: several songs, not one row.
        let list = try #require(frames.byPart["upNextList"])
        #expect(list.height >= 3 * 52, "Up next \(list.height) pt")
        #expect(frames.byPart["upNext"] == nil, "the phone's single Up next row stays out")
        try Self.render(window, "now-playing-ipad-1376x1032.png")

        // Lyrics take the filler's place in the right column; the art stays left.
        let lyricsFrames = Frames()
        let (lyricsWindow, lyricsHost) = try await Self.host(model, lyricsFrames, size: size, lyrics: true)
        defer { lyricsWindow.isHidden = true }
        let lyrics = try #require(lyricsFrames.byPart["lyrics"], "lyrics never laid out: \(lyricsFrames.byPart.keys.sorted())")
        let lyricsArt = try #require(lyricsFrames.byPart["art"], "the art stays beside the lyrics")
        #expect(lyrics.minX >= lyricsArt.maxX - 0.5)
        #expect(lyrics.height >= 300, "lyrics \(lyrics.height) pt")
        Self.expectFits(lyricsFrames, in: lyricsWindow.bounds, order: ["top", "meta", "scrubber", "transport", "lyrics", "bottom"])
        for scroll in Self.scrollViews(lyricsHost.view) {
            let frame = scroll.convert(scroll.bounds, to: lyricsWindow)
            #expect(lyrics.insetBy(dx: -0.5, dy: -0.5).contains(frame), "a scroll view at \(frame) outside the lyrics \(lyrics)")
        }
        try Self.render(lyricsWindow, "now-playing-ipad-1376x1032-lyrics.png")
    }

    /// Round 35 I2 (owner, 2026-12-11, on an 11-inch iPad: "The album art is overlapping the content on the right";
    /// D550): the iPad Air 11-inch's landscape page (1180 × 776 inside the safe area). The art is square, as tall as the
    /// room allows beside a 440 pt column; nothing in the column reaches the art; 48 pt margins match the gutter; the top
    /// bar spans the pair; the pair is centred down the room below the top bar.
    @Test func landscape1180x776IsBalanced() async throws {
        let size = CGSize(width: 1180, height: 776)
        let (model, cleanup) = makeFixture("air11")
        defer { cleanup() }
        let frames = Frames()
        let (window, host) = try await Self.host(model, frames, size: size)
        defer { window.isHidden = true }
        #expect(!Self.containsScrollView(host.view), "the page scrolls at the default text size")
        let art = try #require(frames.byPart["art"], "art never laid out: \(frames.byPart.keys.sorted())")
        let top = try #require(frames.byPart["top"])
        // The host's safe area (none on an iPad simulator; an iPhone's status bar and home indicator on an iPhone).
        let insets = host.view.safeAreaInsets
        let room = (size.height - insets.top - insets.bottom - 32 - top.height - Tokens.Spacing.xl).rounded(.down)
        #expect(abs(art.width - art.height) < 1 && abs(art.width - min(596, room)) < 1, "art \(art.size), room \(room)")
        #expect(art.minX >= 47, "at least a 48 pt margin left of the art: \(art)")
        #expect(abs(top.minX - art.minX) <= 1, "the top bar starts over the art: \(top), art \(art)")
        var right: CGFloat = 0
        for key in ["meta", "scrubber", "transport", "upNextList", "bottom"] {
            let frame = try #require(frames.byPart[key], "\(key) never laid out")
            #expect(frame.minX >= art.maxX + 47.5, "\(key) \(frame) keeps the 48 pt gutter from the art \(art)")
            #expect(!frame.intersects(art), "\(key) \(frame) overlaps the art \(art)")
            right = max(right, frame.maxX)
        }
        #expect(abs((size.width - right) - art.minX) <= 1, "the margins match: \(art.minX) and \(size.width - right)")
        #expect(abs(art.minX - 48) <= 1 || room < 596, "48 pt margins when the width sets the art: \(art)")
        #expect(abs(top.maxX - right) <= 1, "the top bar ends over the column: \(top)")
        let meta = try #require(frames.byPart["meta"]), bottom = try #require(frames.byPart["bottom"])
        #expect(abs(meta.minY - art.minY) <= 1 && abs(bottom.maxY - art.maxY) <= 1, "the column matches the art")
        let above = art.minY - top.maxY, below = size.height - insets.bottom - art.maxY
        #expect(abs(above - below) <= 24, "centred down the room: \(above) above, \(below) below")
        Self.expectFits(frames, in: window.bounds, order: ["top", "meta", "scrubber", "transport", "upNextList", "bottom"])
        try Self.render(window, "now-playing-ipad-1180x776.png")
    }

    /// iPad Pro 13-inch, portrait: the phone layout centred in at most 600 pt.
    @Test func portrait1032x1376Centred600() async throws {
        try await expectCentred(size: CGSize(width: 1032, height: 1376), name: "portrait")
    }

    /// iPad mini, portrait: still regular width, so centred too.
    @Test func mini744x1133() async throws {
        try await expectCentred(size: CGSize(width: 744, height: 1133), name: "mini")
    }

    /// A compact window on any device (here a Split View third on a tall iPad): exactly the phone layout, with the
    /// phone's 360 pt art cap and its full-width parts.
    @Test func compact375x1000UsesPhoneLayout() async throws {
        let size = CGSize(width: 375, height: 1000)
        let (model, cleanup) = makeFixture("compact")
        defer { cleanup() }
        let frames = Frames()
        let (window, host) = try await Self.host(model, frames, size: size)
        defer { window.isHidden = true }
        #expect(!Self.containsScrollView(host.view), "the page scrolls at the default text size")
        Self.expectFits(frames, in: window.bounds, order: ["top", "art", "meta", "scrubber", "transport", "upNext", "bottom"])
        let art = try #require(frames.byPart["art"])
        #expect(art.width <= 360.5, "the phone's cap: art \(art.width)")
        let transport = try #require(frames.byPart["transport"])
        #expect(abs(transport.width - (size.width - 2 * Tokens.Spacing.xxl)) < 1, "full-width parts: \(transport)")
        #expect(frames.byPart["upNextList"] == nil)
    }

    /// Fix round 1 (M6): a short, wide window at the largest standard text size, with the hint and the error showing:
    /// the right column can't hold its parts, so rather than run off the window with nothing to scroll, the page falls
    /// back to the centred single column, which scrolls (as accessibility sizes do, D15). Nothing is cut off.
    @Test func shortWideWindowAtLargestTextFallsBackToScrolling() async throws {
        let size = CGSize(width: 1000, height: 480)
        #expect(NowPlayingLayout.arrangement(for: size) == .columns)
        let (model, cleanup) = makeFixture("short-wide")
        defer { cleanup() }
        model.playbackHint = AppModel.transcodeHint
        let entry = try #require(model.player.queue.current?.id)
        model.player.handle(.failed(entry, "The server stopped answering."))
        let frames = Frames()
        let (window, host) = try await Self.host(model, frames, size: size, typeSize: .xxxLarge)
        defer { window.isHidden = true }
        #expect(Self.containsScrollView(host.view), "the overflowing page must scroll")
        // The single column's own Up next row (the probes keep the first, still hidden, two-column pass's frames, so
        // "upNextList" may linger there); the order below rules the two columns out: there the art sits beside the title.
        #expect(frames.byPart["upNext"] != nil, "the single column's Up next: \(frames.byPart.keys.sorted())")
        // The single column, top to bottom, without overlap; inside the window's width.
        var previous: (String, CGRect)?
        for key in ["top", "art", "meta", "scrubber", "hint", "error", "transport", "bottom"] {
            guard let frame = frames.byPart[key] else { Issue.record("\(key) never laid out"); continue }
            #expect(frame.minX >= -0.5 && frame.maxX <= size.width + 0.5, "\(key) \(frame)")
            if let (prevKey, prev) = previous { #expect(frame.minY >= prev.maxY - 0.5, "\(key) overlaps \(prevKey)") }
            previous = (key, frame)
        }
        try Self.render(window, "now-playing-ipad-1000x480-xxxl.png")
    }

    /// Fix round 2 (R1): in the band of heights just above the 480 pt case, the single column (wider, so its text wraps
    /// less) used to measure the parts shorter than the right column does, so "fits" flipped back to two columns, which
    /// measured taller and flipped again: a loop. Whatever each height settles on, it settles (frames stop changing), and
    /// whichever arrangement it is, nothing runs off a page that doesn't scroll.
    @Test(arguments: stride(from: 485, through: 700, by: 5).map { CGFloat($0) })
    func shortWideWindowsSettle(_ height: CGFloat) async throws {
        let size = CGSize(width: 1000, height: height)
        let (model, cleanup) = makeFixture("settle-\(Int(height))")
        defer { cleanup() }
        // A title that wraps in the 452 pt right column but not in the 552 pt single column, so the two measure apart.
        model.player.play([
            Song(id: "w1", title: "North by Northwest, Under the Lighthouse", artist: "The Midnight Cartographers",
                 album: "Atlas of Small Hours", duration: 200),
            Song(id: "w2", title: "Compass Rose", artist: "The Midnight Cartographers", album: "Atlas of Small Hours",
                 duration: 180),
        ], startAt: 0)
        model.playbackHint = AppModel.transcodeHint
        let entry = try #require(model.player.queue.current?.id)
        model.player.handle(.failed(entry, "The server stopped answering."))
        let frames = Frames()
        let (window, host) = try await Self.host(model, frames, size: size, typeSize: .xxxLarge)
        defer { window.isHidden = true }
        #expect(frames.settled, "Now Playing at 1000 × \(height) kept changing its layout")
        // The probes keep frames from earlier passes; nudge the window so every part reports from where it settled.
        try await Self.resettle(window, host, frames)
        #expect(frames.settled, "Now Playing at 1002 × \(height + 2) kept changing its layout")
        if !Self.containsScrollView(host.view) {
            for key in ["top", "meta", "scrubber", "hint", "error", "transport", "bottom"] {
                guard let frame = frames.byPart[key] else { Issue.record("\(key) never laid out at \(height + 2)"); continue }
                #expect(window.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(key) \(frame) runs off at \(height + 2)")
            }
        }
    }

    /// Fix round 3 (N1): the two columns' measures freeze while the page has fallen back to one column; when the text
    /// gets smaller (or the song or the window's width changes) they're taken afresh, so the columns come back.
    @Test func fallbackReturnsToColumnsWhenTextShrinks() async throws {
        // 500 pt of usable height whatever the simulator's safe area (an iPhone's island and home bar take ~96 pt of a
        // hosted window, an iPad's ~44), so the case is the same on both.
        let usable: CGFloat = 500
        let (model, cleanup) = makeFixture("shrink")
        defer { cleanup() }
        model.playbackHint = AppModel.transcodeHint
        let entry = try #require(model.player.queue.current?.id)
        model.player.handle(.failed(entry, "The server stopped answering."))
        let frames = Frames()
        let box = TypeSizeBox()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 1000, height: usable))
        let host = UIHostingController(rootView: TypeSizeHost(model: model, frames: frames, box: box))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let insets = window.safeAreaInsets
        window.frame.size.height = usable + insets.top + insets.bottom
        // At the largest standard size the right column can't hold its parts: one scrolling column.
        #expect(await eventually(5) { host.view.layoutIfNeeded(); return Self.containsScrollView(host.view) },
                "precondition: 1000 × \(usable) usable at xxxLarge falls back")
        try await Self.resettle(window, host, frames)
        #expect(frames.byPart["upNext"] != nil, "the single column: \(frames.byPart.keys.sorted())")

        // Back at the default size: two columns again, nothing scrolls, the art beside the title.
        box.size = .large
        #expect(await eventually(5) { host.view.layoutIfNeeded(); return !Self.containsScrollView(host.view) },
                "the columns didn't come back at the default size")
        try await Self.resettle(window, host, frames)
        let art = try #require(frames.byPart["art"], "\(frames.byPart.keys.sorted())")
        let meta = try #require(frames.byPart["meta"])
        #expect(meta.minX >= art.maxX - 0.5, "two columns: meta \(meta) beside art \(art)")
        #expect(frames.byPart["upNextList"] != nil || frames.byPart["upNext"] == nil)
    }

    @Test func columnsPlanSaysWhenTheRightColumnCannotFit() {
        let roomy = NowPlayingLayout.columnsPlan(page: CGSize(width: 1376, height: 1032), top: 44, rightParts: 230,
                                                 rightGaps: 4, rowHeight: 52, headerHeight: 18, upcoming: 7)
        #expect(roomy.fits)
        let tight = NowPlayingLayout.columnsPlan(page: CGSize(width: 1000, height: 480), top: 56, rightParts: 420,
                                                 rightGaps: 6, rowHeight: 52, headerHeight: 18, upcoming: 7)
        #expect(!tight.fits)
        #expect(tight.fillerHeight == 0 && tight.upNextRows == 0)
    }

    // MARK: - Helpers

    private func makeFixture(_ name: String) -> (AppModel, () -> Void) {
        let suite = "now-playing-ipad-\(name)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (makeModel(defaults), { defaults.removePersistentDomain(forName: suite) })
    }

    private func expectCentred(size: CGSize, name: String) async throws {
        let (model, cleanup) = makeFixture(name)
        defer { cleanup() }
        let frames = Frames()
        let (window, host) = try await Self.host(model, frames, size: size)
        defer { window.isHidden = true }
        #expect(!Self.containsScrollView(host.view), "the page scrolls at the default text size")
        Self.expectFits(frames, in: window.bounds, order: ["top", "art", "meta", "scrubber", "transport", "upNext", "bottom"])
        let column = CGRect(x: (size.width - 600) / 2, y: 0, width: 600, height: size.height).insetBy(dx: -0.5, dy: -0.5)
        for (key, frame) in frames.byPart {
            #expect(column.contains(frame), "\(key) \(frame) is outside the centred 600 pt column \(column)")
        }
        let art = try #require(frames.byPart["art"])
        #expect(art.width <= 520.5 && art.width > 360, "art \(art.width)")
        #expect(abs(art.midX - size.width / 2) < 1, "the art is centred")
        try Self.render(window, "now-playing-ipad-\(Int(size.width))x\(Int(size.height)).png")
    }

    private static func expectFits(_ frames: Frames, in bounds: CGRect, order: [String]) {
        var previous: (String, CGRect)?
        for key in order {
            guard let frame = frames.byPart[key] else { Issue.record("\(key) never laid out: \(frames.byPart.keys.sorted())"); continue }
            #expect(bounds.contains(frame), "\(key) at \(frame) is off the \(bounds.size) window")
            if let (prevKey, prev) = previous {
                #expect(frame.minY >= prev.maxY - 0.5, "\(key) \(frame) overlaps \(prevKey) \(prev)")
            }
            previous = (key, frame)
        }
    }

    /// A window of `size`, laid out until its parts' frames stop changing (polled, with a deadline).
    private static func host(_ model: AppModel, _ frames: Frames, size: CGSize, lyrics: Bool = false,
                             typeSize: DynamicTypeSize = .large) async throws -> (UIWindow, UIViewController) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let view = NowPlayingView(showingLyrics: lyrics).environment(model).magpieTheme(model.theme)
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.nowPlayingFrameProbe) { key, frame in frames.byPart[key] = frame }
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.isHidden = false
        var last: [String: CGRect] = [:]
        var steady = 0
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline, steady < 4 {
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
            steady = !frames.byPart.isEmpty && frames.byPart == last ? steady + 1 : 0
            last = frames.byPart
        }
        frames.settled = steady >= 4
        return (window, host)
    }

    /// Fix round 2 (R1): clears the frames, nudges the window and polls again until they stop changing, so what's left is
    /// only where the page settled. Round 34 I1 (D535): two points wider and taller, so every part moves (the probes
    /// report only a change): the art, whose side is set by the room's height or by the width, changes either way.
    private static func resettle(_ window: UIWindow, _ host: UIViewController, _ frames: Frames) async throws {
        frames.byPart = [:]
        window.frame.size.width += 2
        window.frame.size.height += 2
        var last: [String: CGRect] = [:]
        var steady = 0
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline, steady < 4 {
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
            steady = !frames.byPart.isEmpty && frames.byPart == last ? steady + 1 : 0
            last = frames.byPart
        }
        frames.settled = steady >= 4
    }

    private static func render(_ window: UIWindow, _ file: String) throws {
        let bounds = window.bounds
        let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(file)
        try image.pngData()?.write(to: out)
        print("R32 I1 iPad render: \(out.path)")
    }

    private static func containsScrollView(_ view: UIView) -> Bool {
        view is UIScrollView || view.subviews.contains(where: containsScrollView)
    }

    private static func scrollViews(_ view: UIView) -> [UIScrollView] {
        ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
    }
}

/// Fix round 3 (N1): a text size a test can change while the same Now Playing stays on screen.
@MainActor @Observable private final class TypeSizeBox { var size: DynamicTypeSize = .xxxLarge }

private struct TypeSizeHost: View {
    let model: AppModel
    let frames: NowPlayingIPadLayoutTests.Frames
    let box: TypeSizeBox
    var body: some View {
        NowPlayingView().environment(model).magpieTheme(model.theme)
            .environment(\.dynamicTypeSize, box.size)
            .environment(\.nowPlayingFrameProbe) { key, frame in frames.byPart[key] = frame }
    }
}
