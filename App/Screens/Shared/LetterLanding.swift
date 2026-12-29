import DesignSystem
import Search
import SwiftUI

/// Round 47 A2 (owner, 2026-12-29: "you move to the position that has that letter then you can scroll up or down in the
/// alphabet"; D722, D725): a letter jump that checks where it landed. A lazy list scrolls to rows it hasn't laid out by
/// its estimate of where they are (D700's cause: a long jump landed short, D425 repeated it once), so after each scroll
/// this reads where the letter's header and its first row now are (they report their frames here) and scrolls again
/// until a scroll no longer moves them and the row sits under its header, at most `maxRepeats` times.
///
/// One per letter bar (`LetterIndexOverlay`), handed to the rows through the environment. A newer jump replaces an older
/// one's checks (the latest letter wins). The jump never animates (Reduce Motion or not: it is a jump).
@MainActor @Observable final class LetterLanding {
    /// Where each header ("letter-header-…") and each run's first row (`firstRowKey`) is on screen, while laid out.
    @ObservationIgnored private var frames: [String: CGRect] = [:]
    @ObservationIgnored private var checking: Task<Void, Never>?
    /// Round 47 A2 (D728): counts the landings that have settled, so a paged list can look at its edges again then.
    private(set) var settled = 0

    /// D722: a jump is repeated at most this many times.
    static let maxRepeats = 3

    /// The key a run's first row reports under.
    static func firstRowKey(_ header: String) -> String { "letter-first-\(header)" }

    /// A header or first row moved (or, `.null`, left the screen).
    func report(_ id: String, _ frame: CGRect) {
        if frame.isNull { frames[id] = nil } else { frames[id] = frame }
    }

    /// A jump (or a put-back after rows arrived above, D728) is still settling.
    var isLanding: Bool { checking != nil }

    /// Scrolls `target` (a header's id, or a row's when the list has no headers) to the top, then checks. `header`: the
    /// header whose run it lands on (nil without headers: the jump is repeated once, as D425, there being nothing to
    /// read). `via`: a row of the target's run to scroll to first: a lazy stack knows where its rows are (by estimate)
    /// but not a header it hasn't laid out, so a far header is reached through its first row (Round 47 A2, D728).
    func land(on target: String, header: String?, via: String? = nil, proxy: ScrollViewProxy) {
        checking?.cancel()
        Self.scroll(via ?? target, proxy)
        checking = Task { [weak self] in
            await Self.settle(target, header: header, proxy: proxy, frames: { self?.place($0) })
            guard let self, !Task.isCancelled else { return }
            self.checking = nil
            self.settled &+= 1
        }
    }

    /// The checks: one frame (a timer lets the run loop sleep, so the scroll's layout has run and the frames are new),
    /// then again until a scroll no longer moves the header and its first row and the row sits under it.
    private static func settle(_ target: String, header: String?, proxy: ScrollViewProxy,
                               frames: @MainActor (String) -> [CGRect]?) async {
        var previous: [CGRect]?
        for _ in 0..<maxRepeats {
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            guard let header else { return scroll(target, proxy) }
            let now = frames(header)
            if let now, now == previous, now[1].minY >= now[0].maxY - 1 { return }   // landed and still
            previous = now
            scroll(target, proxy)
        }
        try? await Task.sleep(for: .milliseconds(16))   // the last scroll's layout
    }

    /// The header's frame and its first row's, when both are laid out.
    private func place(_ header: String) -> [CGRect]? {
        guard let h = frames[header], let r = frames[Self.firstRowKey(header)] else { return nil }
        return [h, r]
    }

    private static func scroll(_ target: String, _ proxy: ScrollViewProxy) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { proxy.scrollTo(target, anchor: .top) }
    }
}

extension EnvironmentValues {
    /// Round 47 A2 (D722): the bar's landing check over this list (set by `.letterIndex`).
    @Entry var letterLanding: LetterLanding?
}

extension View {
    /// Round 47 A2 (D722): this row is the first of the run under `header` (nil: not a run's first row): it reports where
    /// it is, so a jump can check it landed with the row under its header.
    func letterRunFirstRow(_ header: String?) -> some View {
        modifier(LetterRunFirstRow(header: header))
    }
}

private struct LetterRunFirstRow: ViewModifier {
    let header: String?
    @Environment(\.letterLanding) private var landing
    @Environment(\.letterLayoutProbe) private var probe

    func body(content: Content) -> some View {
        if let header {
            let key = LetterLanding.firstRowKey(header)
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    landing?.report(key, frame)
                    probe?(key, frame)
                }
                .onDisappear {
                    landing?.report(key, .null)
                    probe?(key, .null)
                }
        } else {
            content
        }
    }
}

extension View {
    /// Round 47 A2 (D721, D728): a paged window over this scroll view reads the page before when the list is scrolled to
    /// near the top of what it holds, and the page after near the bottom, by the scroll view's own geometry. Never while
    /// a jump or a put-back is settling (a restarted window is first drawn at the old offset, and rows read above push the
    /// list down for a moment: either would ask for a page nobody looked at, and again and again); once it has settled,
    /// the edges are looked at again.
    ///
    /// A2 fix round 1 (M3, I1): `scroll` hears whether the list is at its top and whether it is still (no finger on it,
    /// not gliding), and counts the times a finger moves it.
    func readsAtItsEdges(_ window: LetterWindow<some Sendable>?, scroll: LetterScrollState) -> some View {
        modifier(LetterWindowEdges(earlier: { await window?.loadEarlier() }, later: { await window?.loadMore() },
                                   atStart: window?.atStart ?? true, atEnd: window?.atEnd ?? true, scroll: scroll))
    }
}

/// Round 47 A2 fix round 1 (controller ruling I1, M3): what a paged list's rows need to know about its scroll view: at
/// (near) the top of what it holds, still (`ScrollPhase.idle`), and how many times a finger has moved it.
@MainActor @Observable final class LetterScrollState {
    var nearTop = false
    var still = true
    var handScrolls = 0
}

private struct LetterWindowEdges: ViewModifier {
    struct Edges: Equatable {
        var top = false
        var bottom = false
    }

    let earlier: @MainActor () async -> Void
    let later: @MainActor () async -> Void
    let atStart: Bool
    let atEnd: Bool
    let scroll: LetterScrollState
    @Environment(\.letterLanding) private var landing
    @State private var edges = Edges()

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Edges.self) { g in
                let reach = max(Tokens.minHitSize, g.containerSize.height / 4)
                let top = g.contentOffset.y + g.contentInsets.top
                let bottom = g.contentSize.height - (g.contentOffset.y + g.containerSize.height - g.contentInsets.bottom)
                return Edges(top: top <= reach, bottom: g.contentSize.height > 0 && bottom <= reach)
            } action: { _, now in
                edges = now
                scroll.nearTop = now.top
                read()
            }
            .onScrollPhaseChange { _, phase in
                scroll.still = phase == .idle
                if phase == .interacting { scroll.handScrolls &+= 1 }
                if phase == .idle { read() }   // fix round 1: a list come to rest at an edge reads on, never stuck there
            }
            .onChange(of: landing?.settled) { read() }
            .onChange(of: atStart) { read() }
            .onChange(of: atEnd) { read() }
    }

    /// On the next turn of the main actor: a window that started again is first drawn at the old offset (its top or its
    /// bottom) in the same update that starts its landing, and the geometry can be told first.
    private func read() {
        guard landing?.isLanding != true else { return }
        Task { @MainActor in
            guard landing?.isLanding != true, edges.top, !atStart else { return }
            await earlier()
        }
        Task { @MainActor in
            guard landing?.isLanding != true, edges.bottom, !atEnd else { return }
            await later()
        }
    }
}
