import DesignSystem
import Search
import SwiftUI

/// Round 24 (owner, 2026-11-08): a list with the A–Z bar and more than 25 items gets a header per letter ("A", "B", …,
/// "#"), sticky as a list's section headers are (owner item 7; D225). One source of truth: the headers are the runs
/// `LetterIndex.sections` already gives the bar, never a second fold. On the phone's lists only (Q9). A server-paged
/// list (`LetterWindow`) has runs only for what it holds, so only those runs get a header: a header for a letter not yet
/// read would claim rows that aren't there.
///
/// Round 47 A2 (owner, 2026-12-29; D723, D724): the bar's lists are sectioned with `splitPastZ`, so the bottom run of
/// names in other alphabets has its own header, the globe and "Other alphabets" (key "~"); "#" heads the numbers and
/// symbols at the top. A header is named by its key and the server offset where its run starts (`base` is the offset of
/// the list's first row: 0 for a list held whole), so a paged list's header keeps its name, and its place on screen, when
/// rows are read above it.
struct LetterSectionHeader: View {
    let run: LetterIndex.Section
    /// Over a scroll view's pinned header (Songs, Albums, Genres, Downloads), not a `List`'s: give it a bar so rows
    /// don't show through, on the page's margins.
    var pinned = false
    /// Round 47 A2: the server offset of the list's first row (a paged window's start; 0 for a list held whole).
    var base = 0
    @Environment(\.letterLayoutProbe) private var probe
    @Environment(\.letterLanding) private var landing
    private let themed = Themed()

    /// Headers only above this many items.
    static let minimumItems = 25

    /// The runs that get a header: all of them when more than `minimumItems` items are shown and the bar is on screen
    /// (not hidden by accessibility text sizes or a short screen, D15), else none.
    static func runs(_ sections: [LetterIndex.Section], itemCount: Int, barShown: Bool) -> [LetterIndex.Section] {
        guard barShown, itemCount > minimumItems,
              let last = sections.last, last.range.upperBound == itemCount else { return [] }   // runs of this list only
        return sections
    }

    /// What the header shows: the letter, "#", or (Round 47) "Other alphabets" beside the globe.
    static func label(_ key: String) -> String { key == LetterIndex.otherAlphabets ? "Other alphabets" : key }

    /// "#" read as words: VoiceOver would say "number". Round 47: the globe is "Other alphabets", as on the bar.
    static func accessibilityLabel(_ key: String) -> String { LetterIndexBar.spoken(key) }

    /// The header's scroll id and accessibility identifier: its key and its run's start, so two "#" runs differ.
    static func id(_ run: LetterIndex.Section, base: Int = 0) -> String {
        "letter-header-\(run.key)-\(base + run.range.lowerBound)"
    }

    /// Where a scroll goes to bring an item in view.
    enum ScrollTarget: Hashable {
        /// A run's header: the item starts the run, so it shows with its letter above it.
        case header(String)
        /// An item (its index), put at the top.
        case item(Int)
    }

    /// Where to scroll so the item at `index` lands below its sticky header, never under it (fix round 1, I2): the
    /// header of its run when the item is on the run's first row; further in, the item a row before it (the header
    /// pins over that row); with no headers, the item itself. `rowLength`: items per row (a grid's columns).
    static func scrollTarget(index: Int, runs: [LetterIndex.Section], rowLength: Int = 1, base: Int = 0) -> ScrollTarget {
        guard let run = runs.first(where: { $0.range.contains(index) }) else { return .item(index) }
        let step = max(1, rowLength)
        return index - run.range.lowerBound < step ? .header(id(run, base: base)) : .item(index - step)
    }

    /// Round 47 A2 (D722): the header over the run that starts at `index` (`runs` as `runs(_:itemCount:barShown:)`
    /// gives), for the run's first row to report under; nil for any other row.
    static func firstRowHeader(index: Int, runs: [LetterIndex.Section], base: Int = 0) -> String? {
        runs.first { $0.range.lowerBound == index }.map { id($0, base: base) }
    }

    var body: some View {
        let key = run.key
        let id = Self.id(run, base: base)
        Group {
            if key == LetterIndex.otherAlphabets {
                Label(Self.label(key), systemImage: LetterIndexBar.otherAlphabetsSymbol)
            } else {
                Text(Self.label(key))
            }
        }
        .font(.headline)
        .foregroundStyle(themed.palette.inkColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, pinned ? Tokens.Spacing.largeTitleMargin : 0)
        .padding(.vertical, pinned ? Tokens.Spacing.xs : 0)
        .background { if pinned { Rectangle().fill(.bar) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(key))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(id)
        // Round 30 F fix round 1: keyed by the header's id too, so a header that takes another's place exactly (a
        // window started again at a new letter) still reports. Round 47 A2 (D722): to the bar's landing check too, and
        // gone when it leaves the screen.
        .onGeometryChange(for: ProbeKey.self) { ProbeKey(id: id, frame: $0.frame(in: .global)) } action: {
            landing?.report($0.id, $0.frame)
            probe?($0.id, $0.frame)
        }
        .onDisappear {
            landing?.report(id, .null)
            probe?(id, .null)
        }
        .id(id)
    }
}

/// A header's id and where it is (the probe's value).
private struct ProbeKey: Equatable {
    var id: String
    var frame: CGRect
}

extension EnvironmentValues {
    /// Tests only: where each letter header (and, Round 47, each run's first row) is on screen (fix round 1, I1/I2);
    /// `.null` when it leaves the screen.
    @Entry var letterLayoutProbe: (@MainActor (String, CGRect) -> Void)?
}

/// A list's rows, one `Section` per letter run when `LetterSectionHeader.runs` says so (the bar's shown state comes
/// from `.letterIndex`, D225), else the rows as they were. In a `List` (sticky system headers) or, `pinned`, in a
/// `LazyVStack(pinnedViews: [.sectionHeaders])`. Round 47 A2 (D722): each run's first row reports where it is, so a
/// letter jump can check it landed.
struct LetterSectionedRows<Item, ID: Hashable, Row: View>: View {
    let items: [Item]
    let sections: [LetterIndex.Section]
    let id: KeyPath<Item, ID>
    var pinned = false
    @ViewBuilder let row: (Item) -> Row
    @Environment(\.letterIndexShown) private var barShown

    var body: some View {
        let runs = LetterSectionHeader.runs(sections, itemCount: items.count, barShown: barShown)
        if runs.isEmpty {
            ForEach(items, id: id) { row($0) }
        } else {
            ForEach(runs, id: \.range.lowerBound) { run in
                Section {
                    let first = items[run.range.lowerBound][keyPath: id]
                    ForEach(items[run.range], id: id) { item in
                        let header = item[keyPath: id] == first ? LetterSectionHeader.id(run) : nil
                        // In a stack a row may be two views (the row and its divider): one frame for the pair.
                        if pinned {
                            VStack(spacing: 0) { row(item) }.letterRunFirstRow(header)
                        } else {
                            row(item).letterRunFirstRow(header)
                        }
                    }
                } header: {
                    LetterSectionHeader(run: run, pinned: pinned)
                }
            }
        }
    }
}
