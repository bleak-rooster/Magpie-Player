import Search
import DesignSystem
import SwiftUI

/// Round 44 L1 (owner, 2026-12-21; D696): what a list needs to filter by a letter. `noun` is the list's plural
/// ("artists"); `count` the items shown, when known; `clear` brings the whole list back.
struct LetterFilterConfig {
    let noun: String
    var count: () -> Int? = { nil }
    let clear: () -> Void
}

/// "Showing B" and a Show all button above a filtered list (D696). One element for VoiceOver ("Showing artists
/// starting with B, 42"), with Show all as its own button (44 pt). Text and a symbol, never colour alone.
struct LetterFilterBar: View {
    let letter: String
    let config: LetterFilterConfig
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        HStack(spacing: Tokens.Spacing.m) {
            Label(LetterFilterCopy.showing(letter), systemImage: "line.3.horizontal.decrease")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(p.inkColor)
                .accessibilityLabel(LetterFilterCopy.announcement(noun: config.noun, letter: letter, count: config.count()))
                .accessibilityIdentifier("letter-filter-showing")
            Spacer(minLength: 0)
            Button(LetterFilterCopy.showAll) { config.clear() }
                .font(.subheadline.weight(.semibold))
                .tint(p.accentInkColor)
                .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                .accessibilityIdentifier("letter-filter-show-all")
        }
        .padding(.leading, Tokens.Spacing.largeTitleMargin)
        .padding(.trailing, Tokens.Spacing.largeTitleMargin)
        .frame(minHeight: Tokens.minHitSize)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("letter-filter-bar")
    }
}

/// A letter with nothing under it, or still being read (D696, D698): the list's body in place of rows. Never the
/// previous letter's rows under the new label.
struct LetterFilterPlaceholder: View {
    enum Kind { case loading, empty }
    let kind: Kind
    let letter: String
    let noun: String
    let clear: () -> Void

    var body: some View {
        switch kind {
        case .loading:
            HStack(spacing: Tokens.Spacing.s) {
                ProgressView()
                Text(LetterFilterCopy.loading(letter)).font(.subheadline)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("letter-filter-loading")
        case .empty:
            VStack(spacing: Tokens.Spacing.m) {
                Text(LetterFilterCopy.empty(noun: noun, letter: letter)).font(.body.weight(.semibold))
                Button(LetterFilterCopy.showAll) { clear() }
                    .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
            }
            .frame(maxWidth: .infinity, minHeight: 160)
            .padding(.horizontal, Tokens.Spacing.l)
            .accessibilityIdentifier("letter-filter-empty")
        }
    }
}

/// The items a list shows for its chosen letter (D696): all of them with none, else the letter's alone, taken from the
/// list's own runs (`LetterIndex.sections`), so the filter and the letter headers never disagree. Synchronous.
enum LetterFilteredList {
    static func shown<Item>(_ items: [Item], letter: String?, sections: [LetterIndex.Section]) -> [Item] {
        guard let letter else { return items }
        return LetterFilter.items(items, letter: letter, sections: sections)
    }
}
