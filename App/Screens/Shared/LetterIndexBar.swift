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
    /// Round 32 I1 (D446): each letter's slot, 13 pt but on a tall regular-width window (`slot(width:height:)`).
    var slot: CGFloat = LetterIndexBar.minSlot
    /// Round 44 L1 (owner, 2026-12-21; D696): the letter the list is filtered to: bold, in a capsule and read as
    /// selected (never colour alone). A touch that starts on it and lifts there clears the filter (`onClear`); a drag
    /// that moves on to another letter filters to that one instead.
    var selected: String?
    var onClear: (() -> Void)?
    /// The letter the finger settled on (lifted, or a VoiceOver swipe): announced once (D696).
    var onSettle: ((String) -> Void)?
    @State private var current: String?
    @State private var pendingClear = false
    #if DEBUG
    @Environment(\.letterIndexDriver) private var driver
    #endif
    private let themed = Themed()

    /// Below this a letter's slot is too small to read or hit.
    nonisolated static let minSlot: CGFloat = 13
    /// The bar's padding above the first letter and below the last (part of its touch area).
    nonisolated static let padding: CGFloat = 8
    nonisolated static let letters = LetterIndex.letters

    /// D424: the bar's height, 27 fixed slots and the padding: the frame its drag reports in.
    nonisolated static let barHeight = minSlot * CGFloat(letters.count) + 2 * padding

    /// Round 32 I1 (owner, 2026-12-06; §6, D446): the largest slot a tall regular-width window gives a letter.
    nonisolated static let maxSlot: CGFloat = 20
    /// D446: the share of the list's height the bar may take as its slots grow.
    nonisolated static let regularHeightShare: CGFloat = 0.45

    /// Round 32 I1 (D446): a letter's slot over a list `width` × `height`. A compact width (every iPhone, a Split View
    /// half, Slide Over) keeps D424's 13 pt exactly; a regular-width window (an iPad, `NowPlayingLayout.regularWidth`)
    /// lets the bar take up to `regularHeightShare` of the list's height, in whole points from 13 to `maxSlot`. Fixed per
    /// window size, so the touch mapping stays a fixed-slot one (D424).
    nonisolated static func slot(width: CGFloat, height: CGFloat) -> CGFloat {
        guard width.isFinite, height.isFinite, width >= NowPlayingLayout.regularWidth else { return minSlot }
        let grown = ((height * regularHeightShare - 2 * padding) / CGFloat(letters.count)).rounded(.down)
        return min(maxSlot, max(minSlot, grown))
    }

    /// The bar's height at `slot`: 27 slots and the padding (D424's `barHeight` at 13 pt).
    nonisolated static func barHeight(slot: CGFloat) -> CGFloat { slot * CGFloat(letters.count) + 2 * padding }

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
                    .font(.system(size: Self.fontSize(slot: slot), weight: letter == selected ? .black : .semibold))
                    .foregroundStyle(available.contains(letter) ? p.accentInkColor : p.ink2Color.opacity(0.5))
                    .frame(width: 24, height: slot)
                    .background { if letter == selected { Capsule().fill(p.accentInkColor.opacity(0.18)) } }
            }
        }
        .padding(.vertical, Self.padding)
        .frame(width: 24, height: Self.barHeight(slot: slot))
        .contentShape(Rectangle())
        // D424: the location is in this frame (padding included), the one `letter(atBarY:)` maps.
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { touch(atBarY: $0.location.y) }
            // Round 44 L1 (D696): the letter under the finger where it lifts is the one the list settles on.
            .onEnded { touch(atBarY: $0.location.y); lift() })
        // A tick per letter, not when the finger lifts (`current` back to nil).
        .sensoryFeedback(.selection, trigger: current) { _, new in new != nil }
        .accessibilityElement()
        .accessibilityLabel("Letter index")
        .accessibilityValue(current ?? selected ?? "")
        .accessibilityAddTraits(selected == nil ? [] : .isSelected)
        .accessibilityAdjustableAction { direction in
            let letters = Self.letters.filter(available.contains)
            guard !letters.isEmpty else { return }
            let i = current.flatMap(letters.firstIndex(of:))
            switch direction {
            case .increment: pick(letters[i.map { min($0 + 1, letters.count - 1) } ?? 0])
            case .decrement: pick(letters[i.map { max($0 - 1, 0) } ?? 0])
            @unknown default: break
            }
            if let current { onSettle?(current) }
        }
        .accessibilityIdentifier("letter-index")
        #if DEBUG
        .onAppear { driver?.attach(touch: { touch(atBarY: $0) }, lift: { lift() }) }
        .onDisappear { driver?.detach() }
        #endif
    }

    /// The letters' size: 11 pt in D424's 13 pt slots, growing with a bigger slot (Round 32 I1, D446) up to 14 pt.
    nonisolated static func fontSize(slot: CGFloat) -> CGFloat { min(14, 11 * max(slot, minSlot) / minSlot) }

    /// A finger at `y` in the bar's frame: its letter, a tick and the bubble.
    private func touch(atBarY y: CGFloat) {
        guard let letter = Self.letter(atBarY: y, slot: slot) else { return }
        // Round 44 L1 (D696): a touch that starts on the chosen letter waits: lifting there clears the filter, moving
        // on picks the other letter.
        if current == nil { pendingClear = letter == selected }
        else if letter != current { pendingClear = false }
        if pendingClear { current = letter } else { pick(letter) }
        bubble?.dragged(to: letter)
    }

    private func lift() {
        let settled = current
        let clearing = pendingClear
        pendingClear = false
        current = nil
        bubble?.released()
        guard let settled else { return }
        if clearing { onClear?() } else { onSettle?(settled) }
    }

    private func pick(_ letter: String) {
        guard letter != current else { return }
        current = letter
        onSelect(letter)
    }

    /// D424: the letter under `y` in the bar's frame (0 at the top of its padding), clamped to the ends; nil for a
    /// location that isn't a number. Bounded before it becomes an index, so no location can trap.
    nonisolated static func letter(atBarY y: CGFloat) -> String? { letter(atBarY: y, slot: minSlot) }

    /// The same at `slot` (Round 32 I1, D446: an iPad's bigger slots). A slot below 13 pt (or not a number) is 13.
    nonisolated static func letter(atBarY y: CGFloat, slot: CGFloat) -> String? {
        guard y.isFinite else { return nil }
        let slot = slot.isFinite ? min(max(slot, minSlot), maxSlot) : minSlot
        let index = (min(max(y, 0), barHeight(slot: slot)) - padding) / slot
        let i = Int(index.rounded(.down))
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

    /// Round 44 L1 (D696): a finger dragged through `ys` in the bar's frame, then lifted: each letter replaces the last.
    func drag(atBarYs ys: [CGFloat]) {
        for y in ys { touch?(y) }
        lift?()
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
    ///
    /// Round 44 L1 (owner, 2026-12-21; D696): with `filter`, a letter shows only that letter: `selected` marks it on the
    /// bar, the "Showing B · Show all" bar sits above the list, and tapping the chosen letter again, or Show all, clears.
    func letterIndex(available: Set<String>, hidden: Bool = false, selected: String? = nil,
                     filter: LetterFilterConfig? = nil,
                     onSelect: @escaping (String) -> Void) -> some View {
        modifier(LetterIndexOverlay(available: available, hidden: hidden, selected: selected, filter: filter,
                                    onSelect: onSelect))
    }
}

struct LetterIndexOverlay: ViewModifier {
    let available: Set<String>
    let hidden: Bool
    let selected: String?
    let filter: LetterFilterConfig?
    let onSelect: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.letterIndexCovered) private var covered
    /// Round 44 L1 fix round 1 (I1; D696): every tab's stack stays alive, so leaving for another tab ends the filter here.
    /// Optional: a screen hosted without the tabs (tests) has none.
    @Environment(TabNavigator.self) private var navigator: TabNavigator?
    @State private var size = CGSize(width: 0, height: CGFloat.infinity)
    @State private var bubble = LetterBubbleState()

    /// D427: the bar's width and its trailing padding, so the scroll indicator runs beside the bar.
    static let indicatorInset: CGFloat = 24 + 2

    /// The letter the finger settled on: said once, with the count when it is known (D696).
    private func settle(_ letter: String) {
        guard let filter else { return }
        AccessibilityNotification.Announcement(
            LetterFilterCopy.announcement(noun: filter.noun, letter: letter, count: filter.count())).post()
    }

    func body(content: Content) -> some View {
        // Hidden at accessibility sizes and when 27 letters don't fit (D15); then rows keep their full width too.
        // Round 32 I1 (D446): a tall regular-width list gives each letter a bigger slot; a phone keeps 13 pt.
        let slot = LetterIndexBar.slot(width: size.width, height: size.height)
        let shown = !hidden && !typeSize.isAccessibilitySize && size.height >= LetterIndexBar.barHeight(slot: slot)
        content
            .environment(\.letterIndexShown, shown)   // D225: the rows' letter headers follow the bar
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .contentMargins(.trailing, shown ? 14 : 0, for: .scrollContent)
            // Round 30 F (owner, 2026-11-30; D427): the list's own scroll indicator, which thickens under a finger and
            // drags the list fast, runs just left of the bar instead of under it, so both can be used.
            .contentMargins(.trailing, shown ? Self.indicatorInset : 0, for: .scrollIndicators)
            // Round 44 L1 (D696): over the list, never a row in it. A search covering the list ends the filter (D224). Set
            // before the bar's overlay, so the bar keeps its place when this appears (a finger dragging on it must not
            // find it moved).
            .safeAreaInset(edge: .top, spacing: 0) {
                if let filter, let selected, !covered { LetterFilterBar(letter: selected, config: filter) }
            }
            .overlay(alignment: .trailing) {
                if shown, !covered {
                    LetterIndexBar(available: available, onSelect: onSelect, bubble: bubble, slot: slot, selected: selected,
                                   onClear: filter?.clear, onSettle: settle).padding(.trailing, 2)
                }
            }
            .overlay { LetterBubble(state: bubble) }
            .onChange(of: navigator?.tab) { if selected != nil { filter?.clear() } }
            .onChange(of: covered) { _, nowCovered in if nowCovered, selected != nil { filter?.clear() } }
    }
}
