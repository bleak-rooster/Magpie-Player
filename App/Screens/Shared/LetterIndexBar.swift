import DesignSystem
import Search
import SwiftUI

/// The right-edge A–Z + "#" index (P2) for lists the system index can't serve: scroll views, the album grid and the
/// server-paged lists (the system's `listSectionIndexVisibility` only indexes the sections a `List` holds).
///
/// Touch or drag picks the letter under the finger, with a selection tick on each change, and shows it large in the
/// middle of the screen until shortly after the finger lifts (round 11 R2, `LetterBubble`). VoiceOver reads it as one
/// adjustable "Letter index" (swipe up or down moves through the letters that have items). It steps aside at
/// accessibility text sizes, and when the screen is too short for its 28 marks (D15); the list stays usable.
///
/// Round 47 A2 (owner, 2026-12-29: "the albums and artists that are spelt with cyrillic or chinese characters appear
/// below Z but do not have an emblem to click"; D724): after Z a globe ("~", `LetterIndex.otherAlphabets`), read "Other
/// alphabets", goes to the names in other alphabets at the bottom of the list. A letter jumps again (D719): nothing is
/// selected, nothing to clear (D696's capsule, tap-again-to-clear and settle announcement are gone, D720).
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
    @State private var current: String?
    /// The last mark VoiceOver's adjusting moved to (its value), kept after the move so the next swipe goes on from it.
    @State private var adjusted: String?
    #if DEBUG
    @Environment(\.letterIndexDriver) private var driver
    #endif
    private let themed = Themed()

    /// Below this a letter's slot is too small to read or hit.
    nonisolated static let minSlot: CGFloat = 13
    /// The bar's padding above the first letter and below the last (part of its touch area).
    nonisolated static let padding: CGFloat = 8
    /// Round 47 A2 (D724): "#", A–Z and the globe ("~").
    nonisolated static let letters = LetterIndex.barLetters

    /// What VoiceOver says for a mark: "Numbers and symbols", "Other alphabets", or the letter itself.
    nonisolated static func spoken(_ mark: String) -> String {
        switch mark {
        case "#": "Numbers and symbols"
        case LetterIndex.otherAlphabets: "Other alphabets"
        default: mark
        }
    }

    /// The globe's SF Symbol (Round 47, per the owner's Q1).
    nonisolated static let otherAlphabetsSymbol = "globe"

    /// D424: the bar's height, 28 fixed slots (Round 47: 27 before the globe) and the padding: the frame its drag
    /// reports in.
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

    /// The bar's height at `slot`: 28 slots and the padding (D424's `barHeight` at 13 pt).
    nonisolated static func barHeight(slot: CGFloat) -> CGFloat { slot * CGFloat(letters.count) + 2 * padding }

    /// The height the 28 marks need, with the bar's padding.
    static let neededHeight = barHeight

    var body: some View {
        bar.frame(width: 24).frame(maxHeight: .infinity, alignment: .center)
    }

    private var bar: some View {
        let p = themed.palette
        return VStack(spacing: 0) {
            ForEach(Self.letters, id: \.self) { letter in
                Group {
                    if letter == LetterIndex.otherAlphabets {
                        Image(systemName: Self.otherAlphabetsSymbol)
                    } else {
                        Text(letter)
                    }
                }
                .font(.system(size: Self.fontSize(slot: slot), weight: .semibold))
                .foregroundStyle(available.contains(letter) ? p.accentInkColor : p.ink2Color.opacity(0.5))
                .frame(width: 24, height: slot)
            }
        }
        .padding(.vertical, Self.padding)
        .frame(width: 24, height: Self.barHeight(slot: slot))
        .contentShape(Rectangle())
        // D424: the location is in this frame (padding included), the one `letter(atBarY:)` maps.
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { touch(atBarY: $0.location.y) }
            .onEnded { touch(atBarY: $0.location.y); lift() })
        // A tick per letter, not when the finger lifts (`current` back to nil).
        .sensoryFeedback(.selection, trigger: current) { _, new in new != nil }
        .accessibilityElement()
        .accessibilityLabel("Letter index")
        .accessibilityValue((current ?? adjusted).map(Self.spoken) ?? "")
        .accessibilityAdjustableAction { direction in
            let letters = Self.letters.filter(available.contains)
            guard !letters.isEmpty else { return }
            let i = (current ?? adjusted).flatMap(letters.firstIndex(of:))
            let next: String
            switch direction {
            case .increment: next = letters[i.map { min($0 + 1, letters.count - 1) } ?? 0]
            case .decrement: next = letters[i.map { max($0 - 1, 0) } ?? 0]
            @unknown default: return
            }
            adjusted = next
            onSelect(next)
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
        pick(letter)
        bubble?.dragged(to: letter)
    }

    private func lift() {
        if let current { adjusted = current }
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

    /// A finger dragged through `ys` in the bar's frame, then lifted: each letter replaces the last (the latest wins).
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
    /// The letter index along the right edge, over this scroll view, which keeps its rows clear of it. `onSelect` takes
    /// each letter the finger reaches (a server-paged list jumps its window, `LetterWindow`).
    func letterIndex(available: Set<String>, hidden: Bool = false, onSelect: @escaping (String) -> Void) -> some View {
        modifier(LetterIndexOverlay(available: available, hidden: hidden, jump: nil, onSelect: onSelect))
    }

    /// Round 47 A2 (owner, 2026-12-29; D722, D725): the letter index over a list held whole in memory (`sections` of its
    /// rows in order, `id(i)` the scroll id of row `i`). A letter scrolls to `LetterIndex.target`'s header (or row, with
    /// no headers; `headed: false` for a list that never has them) and checks it landed (`LetterLanding`). Nothing is
    /// filtered.
    func letterIndex(sections: [LetterIndex.Section], hidden: Bool = false, headed: Bool = true,
                     id: @escaping (Int) -> String) -> some View {
        modifier(LetterIndexOverlay(available: Set(sections.map(\.key)), hidden: hidden || sections.isEmpty,
                                    jump: LetterMemoryJump(sections: sections, headed: headed, id: id), onSelect: { _ in }))
    }
}

/// Round 47 A2 (D722): what an in-memory list's letter jump needs.
struct LetterMemoryJump {
    let sections: [LetterIndex.Section]
    let headed: Bool
    let id: (Int) -> String

    /// Where `letter` goes: its target run's header (when headers show), else the run's first row; nil when the list has
    /// nothing to go to.
    func destination(_ letter: String, barShown: Bool) -> (target: String, header: String?)? {
        guard let target = LetterIndex.target(letter, in: sections), let count = sections.last?.range.upperBound,
              (0..<count).contains(target.range.lowerBound) else { return nil }
        let runs = headed ? LetterSectionHeader.runs(sections, itemCount: count, barShown: barShown) : []
        switch LetterSectionHeader.scrollTarget(index: target.range.lowerBound, runs: runs) {
        case .header(let header): return (header, header)
        case .item(let i): return (id(i), nil)
        }
    }
}

struct LetterIndexOverlay: ViewModifier {
    let available: Set<String>
    let hidden: Bool
    let jump: LetterMemoryJump?
    let onSelect: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.letterIndexCovered) private var covered
    @State private var size = CGSize(width: 0, height: CGFloat.infinity)
    @State private var bubble = LetterBubbleState()
    /// Round 47 A2 (D722): where the headers and their first rows are, so a jump can check it landed.
    @State private var landing = LetterLanding()

    /// D427: the bar's width and its trailing padding, so the scroll indicator runs beside the bar.
    static let indicatorInset: CGFloat = 24 + 2

    func body(content: Content) -> some View {
        // Hidden at accessibility sizes and when the 28 marks don't fit (D15); then rows keep their full width too.
        // Round 32 I1 (D446): a tall regular-width list gives each letter a bigger slot; a phone keeps 13 pt.
        let slot = LetterIndexBar.slot(width: size.width, height: size.height)
        let shown = !hidden && !typeSize.isAccessibilitySize && size.height >= LetterIndexBar.barHeight(slot: slot)
        ScrollViewReader { proxy in
            content
                .environment(\.letterIndexShown, shown)   // D225: the rows' letter headers follow the bar
                .environment(\.letterLanding, landing)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .contentMargins(.trailing, shown ? 14 : 0, for: .scrollContent)
                // Round 30 F (owner, 2026-11-30; D427): the list's own scroll indicator, which thickens under a finger
                // and drags the list fast, runs just left of the bar instead of under it, so both can be used.
                .contentMargins(.trailing, shown ? Self.indicatorInset : 0, for: .scrollIndicators)
                .overlay(alignment: .trailing) {
                    if shown, !covered {
                        LetterIndexBar(available: available, onSelect: { letter in
                            if let jump {
                                guard let place = jump.destination(letter, barShown: shown) else { return }
                                landing.land(on: place.target, header: place.header, proxy: proxy)
                            } else {
                                onSelect(letter)
                            }
                        }, bubble: bubble, slot: slot).padding(.trailing, 2)
                    }
                }
                .overlay { LetterBubble(state: bubble) }
        }
    }
}
