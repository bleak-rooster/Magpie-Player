import DesignSystem
import SwiftUI

/// Now Playing fits one screen at standard text sizes (D43): the art takes the height the rest leaves.
/// If even the smallest art doesn't fit, Up next goes first (Queue still reaches it), then the spacing tightens.
enum NowPlayingLayout {
    struct Plan: Equatable {
        var side: CGFloat
        var showsUpNext: Bool
        var spacing: CGFloat
    }

    /// The art's side: as wide as the content, as tall as `reserved` leaves, at most `maxSide`, never below `minSide`.
    static func artSide(available: CGSize, reserved: CGFloat, maxSide: CGFloat = 360, minSide: CGFloat = 120) -> CGFloat {
        max(minSide, min(available.width, available.height - reserved, maxSide))
    }

    /// Whether the art still gets `minSide` with `reserved` (which includes the Up next row and its gap) taken.
    static func showsUpNext(available: CGSize, reserved: CGFloat, minSide: CGFloat = 120) -> Bool {
        available.height - reserved >= minSide
    }

    /// `parts`: measured heights of everything stacked except the art and Up next, vertical padding included.
    /// `gaps`: the spaces between those parts and the art. `upNext`: the Up next row's height, nil without a next song.
    static func plan(available: CGSize, parts: CGFloat, gaps: Int, upNext: CGFloat?,
                     maxSide: CGFloat = 360, minSide: CGFloat = 120) -> Plan {
        let roomy = Tokens.Spacing.xl, tight = Tokens.Spacing.m
        func reserved(_ spacing: CGFloat, upNext shown: Bool) -> CGFloat {
            parts + CGFloat(gaps) * spacing + (shown ? (upNext ?? 0) + spacing : 0)
        }
        let shows = upNext != nil
            && showsUpNext(available: available, reserved: reserved(roomy, upNext: true), minSide: minSide)
        let spacing = shows || available.height - reserved(roomy, upNext: false) >= minSide ? roomy : tight
        let side = artSide(available: available, reserved: reserved(spacing, upNext: shows), maxSide: maxSide, minSide: minSide)
        return Plan(side: side, showsUpNext: shows, spacing: spacing)
    }

    /// Lyrics mode (P6): the gap between parts. Tight, so the lyrics get the room.
    static let lyricsSpacing = Tokens.Spacing.m

    /// Lyrics mode (P6): the lyrics take everything between the top bar and the compact title line, full width.
    /// `parts`: measured heights of everything else, vertical padding included; `gaps`: the spaces between them and
    /// the lyrics. Never below `minHeight`.
    static func lyricsHeight(available: CGSize, parts: CGFloat, gaps: Int, minHeight: CGFloat = 120) -> CGFloat {
        max(minHeight, available.height - parts - CGFloat(gaps) * lyricsSpacing)
    }

    // MARK: Round 32 I1: regular-width windows (iPad)

    /// Round 32 I1 (owner, 2026-12-06: "identical to the ios version without the carplay features"; PD3, PD4, D443):
    /// how Now Playing is arranged in a window. The window's width decides, never the device: every iPhone, a Split View
    /// half or third, Slide Over and a narrow Stage Manager window get the phone layout exactly; a wider window gets two
    /// columns when it is wider than tall, and the phone layout centred when it is taller.
    enum Arrangement: Equatable { case phone, centred, columns }

    /// D443: the narrowest window laid out for a big screen. An iPad mini's portrait width (744) is in; a Split View half
    /// on a 13-inch iPad (678) and every iPhone (440 at most; portrait only) are not.
    static let regularWidth: CGFloat = 700
    /// PD3: the centred (portrait) page is at most this wide.
    static let centredMaxWidth: CGFloat = 600
    /// PD3: the art's cap in a regular-width window (the phone's is 360, D43).
    static let regularMaxSide: CGFloat = 520
    /// Round 34 I1 (owner, 2026-12-09, D535): the art's cap in two columns. Round 35 I2 (D550): reached on a 13-inch.
    static let columnsMaxSide: CGFloat = 720
    /// D444: the right column's cap, so the transport doesn't spread across a 13-inch screen; the pair is centred.
    static let columnsRightMaxWidth: CGFloat = 560
    /// Round 35 I2 (owner, 2026-12-11, D550): the right column's floor beside the art: 440 pt, or 45% of the width
    /// between the margins in a narrower window, so the art takes the rest of the width up to the room's height.
    static let columnsRightMinWidth: CGFloat = 440
    static let columnsRightMinShare: CGFloat = 0.45
    /// D444: between the art's column and the right one.
    static let columnGap: CGFloat = 2 * Tokens.Spacing.xxl
    /// Round 35 I2 (D550): the page's outer margin either side of the pair, the same as the gap, from a window 1000 pt
    /// wide; it eases down to 24 pt (the phone's page padding) at the narrowest two-column window (700 pt).
    static let columnsMargin: CGFloat = 2 * Tokens.Spacing.xxl
    static let columnsMarginFullWidth: CGFloat = 1000
    /// Round 35 I2 (D550): the least height the lyrics get beside the art before the column grows past it.
    static let columnsLyricsMinHeight: CGFloat = 200
    /// The space between the Up next heading and each of its rows in the right column.
    static let upNextGap: CGFloat = Tokens.Spacing.s

    static func arrangement(for size: CGSize) -> Arrangement {
        guard size.width.isFinite, size.height.isFinite, size.width >= regularWidth else { return .phone }
        return size.width > size.height ? .columns : .centred
    }

    /// The two-column page (D444, D535): the art's side and column widths, the gap between parts, the right column's
    /// height, and what's left in it for Up next (or the lyrics) with how many Up next songs fit there.
    struct ColumnsPlan: Equatable {
        var side: CGFloat
        var leftWidth: CGFloat
        var rightWidth: CGFloat
        var spacing: CGFloat
        var fillerHeight: CGFloat
        var upNextRows: Int
        /// Fix round 1 (M6): the right column's parts fit even at the tight spacing. When they don't (a short window at a
        /// large standard text size), Now Playing falls back to the centred column, which scrolls.
        var fits: Bool
        /// Round 34 I1 (D535): the art, the gap and the right column side by side; the top bar is this wide too, so its
        /// close button sits over the art's left edge and its menu over the column's right edge.
        var pairWidth: CGFloat
        /// Round 34 I1 (D535): the right column's height: the art's side (taller only when its parts need it), or in
        /// lyrics mode the whole room below the top bar.
        var columnHeight: CGFloat
        /// Round 35 I2 (D550): the page's outer margin either side of the pair (the top bar's too).
        var margin: CGFloat
    }

    /// Round 35 I2 (D550): the outer margin for a page `width` wide: 24 pt at 700, easing to 48 from 1000.
    static func columnsMargin(width: CGFloat) -> CGFloat {
        let low = Tokens.Spacing.xxl
        guard width.isFinite else { return low }
        let eased = low + (columnsMargin - low) * (width - regularWidth) / (columnsMarginFullWidth - regularWidth)
        return min(columnsMargin, max(low, eased))
    }

    /// `page`: the whole page (inside the safe area); the plan takes off its 16 pt top and bottom padding and its
    /// margins. `top`: the top bar's measured height (it spans both columns).
    /// `rightParts`: the right column's measured parts (title, scrubber, any hint or error, transport, bottom row);
    /// `rightGaps`: the spaces between them and the filler. `rowHeight`/`headerHeight`: one Up next row and its heading.
    /// D43/D47 per column: nothing scrolls. If the parts don't fit the room below the top bar at the roomy spacing, the
    /// spacing tightens (as D43's does); if not even then, `fits` is false (the page falls back to one column).
    /// Round 34 I1 (owner, 2026-12-09: "the landscape view of the now playing looks terrible", D535, amending D444): the
    /// right column is as tall as the art, so its title starts at the art's top and its bottom row ends at the art's
    /// bottom, with Up next filling the rows between (it grows past the art only when its parts need it); in `lyrics` mode
    /// it takes the whole room. The view centres the pair both ways.
    /// Round 35 I2 (owner, 2026-12-11, on an 11-inch iPad: "completely inappropriately arranged. The album art is
    /// overlapping the content on the right", D550, amending D535): the margins match the gutter (`columnsMargin(width:)`);
    /// the art is as tall as the room allows, up to `columnsMaxSide`, beside a column of at least `columnsRightMinWidth`
    /// (or 45% of the width in a narrow window), in whole points: 720 / 626 / 596 / 549 pt on a 13-inch / 11-inch Pro /
    /// 11-inch Air and iPad / mini. The pair always fits between the margins, and the art never shrinks as a window widens.
    /// In lyrics mode the column also matches the art (its title at the art's top, its bottom row at the art's bottom),
    /// growing past it only to give the lyrics at least `columnsLyricsMinHeight`.
    static func columnsPlan(page: CGSize, top: CGFloat, rightParts: CGFloat, rightGaps: Int, rowHeight: CGFloat,
                            headerHeight: CGFloat, upcoming: Int, lyrics: Bool = false) -> ColumnsPlan {
        let margin = columnsMargin(width: page.width)
        let height = max(0, page.height - 2 * Tokens.Spacing.l)
        let width = max(0, page.width - 2 * margin - columnGap)
        let gaps = CGFloat(max(0, rightGaps))
        func spare(_ spacing: CGFloat) -> CGFloat { height - top - spacing - rightParts - gaps * spacing }
        let spacing = spare(Tokens.Spacing.xl) >= 0 ? Tokens.Spacing.xl : Tokens.Spacing.m
        let fits = spare(Tokens.Spacing.m) >= 0
        let room = max(0, height - top - spacing)
        let minRight = min(columnsRightMinWidth, (width * columnsRightMinShare).rounded(.down))
        let side = max(120, min(columnsMaxSide, width - minRight, room).rounded(.down))
        let right = max(0, min(columnsRightMaxWidth, width - side))
        let parts = rightParts + gaps * spacing
        let column = min(room, max(side, parts + (lyrics ? columnsLyricsMinHeight : 0)))
        let filler = max(0, column - parts)
        // The heading, then rows with `upNextGap` between them and above the first: header + n × (row + gap) ≤ filler.
        let fit = ((filler - headerHeight) / max(1, rowHeight + upNextGap)).rounded(.down)
        let rows = lyrics || !fit.isFinite ? 0 : min(max(0, upcoming), Int(min(max(fit, 0), 1000)))
        return ColumnsPlan(side: side, leftWidth: side, rightWidth: right, spacing: spacing, fillerHeight: filler,
                           upNextRows: rows, fits: fits, pairWidth: side + columnGap + right, columnHeight: column,
                           margin: margin)
    }
}
extension EnvironmentValues {
    /// Tests only: told each Now Playing part's frame in window coordinates as it lays out.
    @Entry var nowPlayingFrameProbe: (@MainActor (String, CGRect) -> Void)?
    /// Tests only: told each height Now Playing stores for its plan (a store lays the page out again).
    @Entry var nowPlayingHeightProbe: (@MainActor (String, CGFloat) -> Void)?
}

extension View {
    /// Reports this part's natural height into `heights` under `key`. A part that comes and goes (the hint, the
    /// error) keeps its last height; the caller counts it only while it shows.
    func nowPlayingPart(_ key: String, into heights: Binding<[String: CGFloat]>) -> some View {
        fixedSize(horizontal: false, vertical: true).modifier(NowPlayingPartReport(key: key, heights: heights))
    }

    /// Reports this view's height into `height`, the way `nowPlayingPart` does (Up next, which isn't summed).
    func nowPlayingHeight(_ key: String, into height: Binding<CGFloat>) -> some View {
        modifier(NowPlayingHeightReport(key: key, height: height))
    }

    /// Reports only the frame, to the test probe.
    func nowPlayingProbe(_ key: String) -> some View {
        modifier(NowPlayingPartReport(key: key, heights: nil))
    }

    /// Round 34 I1, UI tests only (`-MagpieUITesting YES`): an element covering this part, named `id`, so an iPad UI test
    /// reads where it sits. It takes no touches; nothing at all is added otherwise (VoiceOver never meets it).
    @ViewBuilder func nowPlayingUITestFrame(_ id: String) -> some View {
        if ArtworkTestMarker.enabled {
            overlay {
                Color.clear
                    .accessibilityElement()
                    .accessibilityLabel(id)
                    .accessibilityIdentifier(id)
                    .allowsHitTesting(false)
            }
        } else {
            self
        }
    }
}

private struct NowPlayingPartReport: ViewModifier {
    let key: String
    let heights: Binding<[String: CGFloat]>?
    @Environment(\.nowPlayingFrameProbe) private var probe
    @Environment(\.nowPlayingHeightProbe) private var heightProbe
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        // The laid-out height, not the window frame's: under the Queue sheet the page is scaled down, and its scaled
        // heights came back a float apart on every pass (QC). The probe still gets the window frame.
        content.onGeometryChange(for: Measure.self) { Measure(height: $0.size.height, frame: $0.frame(in: .global)) } action: { m in
            if let heights, let h = MeasuredHeight.toStore(m.height, over: heights.wrappedValue[key], scale: scale) {
                heights.wrappedValue[key] = h
                heightProbe?(key, h)
            }
            probe?(key, m.frame)
        }
    }

    private struct Measure: Equatable {
        var height: CGFloat
        var frame: CGRect
    }
}

private struct NowPlayingHeightReport: ViewModifier {
    let key: String
    let height: Binding<CGFloat>
    @Environment(\.nowPlayingHeightProbe) private var heightProbe
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
            guard let h = MeasuredHeight.toStore(new, over: height.wrappedValue, scale: scale) else { return }
            height.wrappedValue = h
            heightProbe?(key, h)
        }
    }
}
