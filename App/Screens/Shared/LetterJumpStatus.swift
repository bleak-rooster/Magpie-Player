import DesignSystem
import Search
import SwiftUI

/// Round 47 A2 (owner, 2026-12-29; D720, D726): the words around a letter jump in a server-paged list. Plan §4's copy,
/// verbatim: "Loading B…", "Loading numbers and symbols…", "Loading other alphabets…".
enum LetterJumpCopy {
    static func loading(_ mark: String) -> String {
        switch mark {
        case "#": "Loading numbers and symbols…"
        case LetterIndex.otherAlphabets: "Loading other alphabets…"
        default: "Loading \(mark)…"
        }
    }
}

/// Round 47 A2 (D726): a small line over the top of a paged list while a far letter's page is read ("Loading B…" with a
/// progress mark), and, if it can't be read, the usual error line with Try again (which runs the jump again). The rows
/// stay where they were underneath: nothing is replaced by a loading state (D720). Text and a symbol, never colour alone;
/// Try again is 44 pt.
struct LetterJumpStatus: View {
    /// The letter being read (the window's `jumping`).
    let jumping: String?
    /// Why the last jump failed, and the letter it was for.
    let failure: (any Error)?
    let failedLetter: String?
    let retry: (String) -> Void
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        Group {
            if let jumping {
                HStack(spacing: Tokens.Spacing.s) {
                    ProgressView()
                    Text(LetterJumpCopy.loading(jumping)).font(.subheadline.weight(.semibold))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("letter-jump-loading")
            } else if let failure, let failedLetter {
                HStack(spacing: Tokens.Spacing.m) {
                    Label(BrowseErrorCopy.message(for: failure), systemImage: "wifi.exclamationmark")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { retry(failedLetter) }
                        .font(.subheadline.weight(.semibold))
                        .tint(p.accentInkColor)
                        .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                        .accessibilityIdentifier("letter-jump-retry")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("letter-jump-failed")
            }
        }
        .foregroundStyle(p.inkColor)
        .padding(.horizontal, Tokens.Spacing.l)
        .padding(.vertical, Tokens.Spacing.xs)
        .frame(minHeight: Tokens.minHitSize)
        .background(.bar, in: Capsule())
        .padding(.top, Tokens.Spacing.s)
        .padding(.horizontal, Tokens.Spacing.largeTitleMargin)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
    }

    private var shown: Bool { jumping != nil || (failure != nil && failedLetter != nil) }
}

/// Round 47 A2 (D721, controller ruling): a read above or below a paged window that failed: the usual error line with
/// Try again, in the list at the edge it failed at, never a silent stop.
struct LetterEdgeFailure: View {
    let failure: any Error
    let identifier: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: Tokens.Spacing.s) {
            Text(BrowseErrorCopy.message(for: failure)).font(.footnote).multilineTextAlignment(.center)
            Button("Try again", action: retry)
                .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Tokens.Spacing.l)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

extension LetterWindow {
    /// Round 47 A2 (D724): every mark in full until the whole list is known (any letter may be there), then the ones it
    /// has (the rest dimmed; they still go to the nearest letter).
    var availableLetters: Set<String> {
        atStart && atEnd ? Set(sections.map(\.key)) : Set(LetterIndex.barLetters)
    }

    /// Round 47 A2 (controller ruling): Try again on a failed read above the window. A short read (the list shrank under
    /// the window) would only come back short again, so the window starts again at the letter of its first row, found
    /// afresh (`recover`); any other failure reads the same page again.
    func retryEarlier(letterOf name: (Item) -> String) {
        if earlierFailure is ShortRead, let first = items.first {
            recover(at: LetterIndex.barKey(name(first), ignoringArticles: articles))
        } else {
            Task { await loadEarlier() }
        }
    }
}
