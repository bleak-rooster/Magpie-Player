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

    /// A2 fix round 1 (plan §4, D721's fallback): the row at the top of a paged list while there is more above it.
    static func earlier(_ noun: String) -> String { "Loading earlier \(noun)…" }

    /// The symbol beside a failed read's words (text plus symbol, never colour alone).
    static let failureSymbol = "wifi.exclamationmark"
}

/// Round 47 A2 fix round 1 (M5): says a failed far letter to VoiceOver, politely, once. Tests replace it.
extension EnvironmentValues {
    @Entry var letterJumpAnnouncer: @MainActor (String) -> Void = { message in
        var announcement = AttributedString(message)
        announcement.accessibilitySpeechAnnouncementPriority = .default
        AccessibilityNotification.Announcement(announcement).post()
    }
}

/// Round 47 A2 fix round 1 (controller ruling I1; plan §4, D721's fallback): the top row of Songs or Albums while there
/// is more above the window: "Loading earlier songs…" with a progress mark, its height kept (at least 44 pt), so
/// reaching it is what reads the page before (`readsAtItsEdges`). Reports where it is to the tests' probe.
struct LetterEarlierRow: View {
    let noun: String
    let identifier: String
    @Environment(\.letterLayoutProbe) private var probe

    var body: some View {
        HStack(spacing: Tokens.Spacing.s) {
            ProgressView()
            Text(LetterJumpCopy.earlier(noun)).font(.subheadline)
        }
        .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { probe?("letter-earlier-row", $0) }
        .onDisappear { probe?("letter-earlier-row", .null) }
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
    @Environment(\.letterJumpAnnouncer) private var announce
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
                    Label(BrowseErrorCopy.message(for: failure), systemImage: LetterJumpCopy.failureSymbol)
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
        // A2 fix round 1 (M5): a far letter that couldn't be read is said once, politely.
        .onChange(of: failed) { _, nowFailed in
            if nowFailed, let failure { announce(BrowseErrorCopy.message(for: failure)) }
        }
    }

    private var failed: Bool { jumping == nil && failure != nil && failedLetter != nil }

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
            // A2 fix round 1 (M4): text plus symbol.
            Label(BrowseErrorCopy.message(for: failure), systemImage: LetterJumpCopy.failureSymbol)
                .font(.footnote).multilineTextAlignment(.center)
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
