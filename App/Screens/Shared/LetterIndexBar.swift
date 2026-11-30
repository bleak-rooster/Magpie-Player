import DesignSystem
import Search
import SwiftUI

/// The right-edge A–Z + "#" index (P2) for lists the system index can't serve: scroll views, the album grid and the
/// server-paged lists (the system's `listSectionIndexVisibility` only indexes the sections a `List` holds).
///
/// Touch or drag picks the letter under the finger, with a selection tick on each change, and shows it large in the
/// middle of the screen until shortly after the finger lifts (round 11 R2, `LetterBubble`). VoiceOver reads it as one
/// adjustable "Letter index" (swipe up or down moves through the letters that have items). It steps aside at
/// accessibility text sizes, and when the screen is too short for 27 letters (D15); the list stays usable.
///
/// Round 30 F (owner, 2026-11-30; D424, hardening): a touch picks the letter from where it is in the bar's own frame,
/// the frame the drag reports in. The slots are fixed (`padding`, then `minSlot` a letter), so nothing is measured. The
/// bar used to divide by a height it measured on that same frame (always 367 pt by the time a touch came), so this was
/// not the owner's "#" landing (that was the server's order, D425); it only removes a needless dependency and a
/// conversion that could trap on a huge location.
struct LetterIndexBar: View {
    /// Letters with items: shown in full ink, the rest dimmed (they still go to the nearest letter).
    let available: Set<String>
    let onSelect: (String) -> Void
    /// The bubble the drag drives (R2); VoiceOver's adjusting doesn't show it.
    var bubble: LetterBubbleState?
    @State private var current: String?
    #if DEBUG
    @Environment(\.letterIndexDriver) private var driver
    #endif
    private let themed = Themed()

    /// Below this a letter's slot is too small to read or hit.
    static let minSlot: CGFloat = 13
    /// The bar's padding above the first letter and below the last (part of its touch area).
    static let padding: CGFloat = 8
    static let letters = LetterIndex.letters

    /// D424: the bar's height, 27 fixed slots and the padding: the frame its drag reports in.
    static let barHeight = minSlot * CGFloat(letters.count) + 2 * padding

    /// The height 27 letters need, with the bar's padding.
    static let neededHeight = barHeight

    var body: some View {
        bar.frame(width: 24).frame(maxHeight: .infinity, alignment: .center)
    }

    private var bar: some View {
        let p = themed.palette
        return VStack(spacing: 0) {
            ForEach(Self.letters, id: \.self) { letter in
                Text(letter)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(available.contains(letter) ? p.accentInkColor : p.ink2Color.opacity(0.5))
                    .frame(width: 24, height: Self.minSlot)
            }
        }
        .padding(.vertical, Self.padding)
        .frame(width: 24, height: Self.barHeight)
        .contentShape(Rectangle())
        // D424: the location is in this frame (padding included), the one `letter(atBarY:)` maps.
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { touch(atBarY: $0.location.y) }
            .onEnded { _ in lift() })
        // A tick per letter, not when the finger lifts (`current` back to nil).
        .sensoryFeedback(.selection, trigger: current) { _, new in new != nil }
        .accessibilityElement()
        .accessibilityLabel("Letter index")
        .accessibilityValue(current ?? "")
        .accessibilityAdjustableAction { direction in
            let letters = Self.letters.filter(available.contains)
            guard !letters.isEmpty else { return }
            let i = current.flatMap(letters.firstIndex(of:))
            switch direction {
            case .increment: pick(letters[i.map { min($0 + 1, letters.count - 1) } ?? 0])
            case .decrement: pick(letters[i.map { max($0 - 1, 0) } ?? 0])
            @unknown default: break
            }
        }
        .accessibilityIdentifier("letter-index")
        #if DEBUG
        .onAppear { driver?.attach(touch: { touch(atBarY: $0) }, lift: { lift() }) }
        .onDisappear { driver?.detach() }
        #endif
    }

    /// A finger at `y` in the bar's frame: its letter, a tick and the bubble.
    private func touch(atBarY y: CGFloat) {
        guard let letter = Self.letter(atBarY: y) else { return }
        pick(letter)
        bubble?.dragged(to: letter)
    }

    private func lift() {
        current = nil
        bubble?.released()
    }

    private func pick(_ letter: String) {
        guard letter != current else { return }
        current = letter
        onSelect(letter)
    }

    /// D424: the letter under `y` in the bar's frame (0 at the top of its padding), clamped to the ends; nil for a
    /// location that isn't a number. Bounded before it becomes an index, so no location can trap.
    nonisolated static func letter(atBarY y: CGFloat) -> String? {
        guard y.isFinite else { return nil }
        let slot = (min(max(y, 0), barHeight) - padding) / minSlot
        let i = Int(slot.rounded(.down))
        return letters[min(max(i, 0), letters.count - 1)]
    }
}

#if DEBUG
/// Tests only (Round 30 F, D424): touches the A–Z bar over a list as a finger does, through the bar's own mapping and
/// pick, so hosted tests can jump the real screens. Set with `.environment(\.letterIndexDriver, …)`; the app never sets
/// it. Fix round 1 (M3): Debug builds only (the hosted Release leg builds with DEBUG too), so a shipped app has no hook.
@MainActor final class LetterIndexDriver {
    private var touch: ((CGFloat) -> Void)?
    private var lift: (() -> Void)?

    /// The bar is on screen.
    var isLive: Bool { touch != nil }

    fileprivate func attach(touch: @escaping (CGFloat) -> Void, lift: @escaping () -> Void) {
        self.touch = touch
        self.lift = lift
    }

    fileprivate func detach() {
        touch = nil
        lift = nil
    }

    /// A tap at `y` in the bar's frame: down, then up.
    func touch(atBarY y: CGFloat) {
        touch?(y)
        lift?()
    }
}
#endif

extension EnvironmentValues {
    /// Round 24 (owner, 2026-11-08): the A–Z bar is on screen over this list (set by `.letterIndex`), so a list of more
    /// than 25 items shows letter headers (`LetterSectionHeader`, D225).
    @Entry var letterIndexShown = false
    /// Round 24 fix round 1 (M1): something covers this list (a kind search's results, D224). The bar goes (from sight,
    /// touch and VoiceOver) but the list keeps its layout: margins and headers stay as they were, so nothing under the
    /// results is rebuilt or reflowed, and clearing finds it as it was.
    @Entry var letterIndexCovered = false
    #if DEBUG
    /// Round 30 F (D424): tests only (Debug builds), the driver of the bar over this list.
    @Entry var letterIndexDriver: LetterIndexDriver?
    #endif
}

extension View {
    /// The letter index along the right edge, over this scroll view, which keeps its rows clear of it.
    func letterIndex(available: Set<String>, hidden: Bool = false,
                     onSelect: @escaping (String) -> Void) -> some View {
        modifier(LetterIndexOverlay(available: available, hidden: hidden, onSelect: onSelect))
    }
}

private struct LetterIndexOverlay: ViewModifier {
    let available: Set<String>
    let hidden: Bool
    let onSelect: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.letterIndexCovered) private var covered
    @State private var height: CGFloat = .infinity
    @State private var bubble = LetterBubbleState()

    /// D427: the bar's width and its trailing padding, so the scroll indicator runs beside the bar.
    static let indicatorInset: CGFloat = 24 + 2

    func body(content: Content) -> some View {
        // Hidden at accessibility sizes and when 27 letters don't fit (D15); then rows keep their full width too.
        let shown = !hidden && !typeSize.isAccessibilitySize && height >= LetterIndexBar.neededHeight
        content
            .environment(\.letterIndexShown, shown)   // D225: the rows' letter headers follow the bar
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .contentMargins(.trailing, shown ? 14 : 0, for: .scrollContent)
            // Round 30 F (owner, 2026-11-30; D427): the list's own scroll indicator, which thickens under a finger and
            // drags the list fast, runs just left of the bar instead of under it, so both can be used.
            .contentMargins(.trailing, shown ? Self.indicatorInset : 0, for: .scrollIndicators)
            .overlay(alignment: .trailing) {
                if shown, !covered { LetterIndexBar(available: available, onSelect: onSelect, bubble: bubble).padding(.trailing, 2) }
            }
            .overlay { LetterBubble(state: bubble) }
    }
}
