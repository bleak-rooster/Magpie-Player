import Foundation
import Observation
import Browse

/// Round 47 A3 (owner, 2026-12-29: "you move to the position that has that letter then you can scroll up or down in the
/// alphabet"; D729–D731, supersedes D699): the Apple TV's rail jumps into the whole list; nothing is filtered, so there is
/// no clear button, no selected letter and no filter line. The shared rules live in Browse (`LetterIndex`, `LetterWindow`).
public enum TVLetterRule {
    /// The rail's marks: "#", A–Z, and "~" (other alphabets, after Z; D718).
    public static let marks = LetterIndex.barLetters

    /// What VoiceOver reads and the screen says for a mark.
    public static func label(_ letter: String) -> String {
        switch letter {
        case "#": return "Numbers and symbols"
        case LetterIndex.otherAlphabets: return "Other alphabets"
        default: return letter
        }
    }

    /// The line over the list while a far letter is read ("Loading B…", "Loading other alphabets…").
    public static func loading(_ letter: String) -> String {
        let words = letter == "#" ? "numbers and symbols" : letter == LetterIndex.otherAlphabets ? "other alphabets" : letter
        return "Loading \(words)\u{2026}"
    }

    /// Artists come whole: the item that takes focus when `letter` is chosen, its first artist, else the nearest letter
    /// after it with artists, else before (`LetterIndex.target`), Navidrome's articles ignored as it files them.
    public static func artistFocus<Item>(_ letter: String, in items: [Item], name: (Item) -> String) -> Item? {
        let sections = LetterIndex.sections(items, ignoringArticles: LetterIndex.navidromeArticles, splitPastZ: true, name: name)
        return LetterIndex.target(letter, in: sections).map { items[$0.range.lowerBound] }
    }
}

/// Songs or Albums on the TV (D721, D731): a `LetterWindow` over the server's order, a letter opening it at that letter's
/// first row, focus following, and earlier pages read as focus moves up off the window's first row.
@MainActor @Observable
public final class TVLetterJump<Item: Sendable> {
    /// The row that should take focus; the token changes every time, so the same row can be asked for twice.
    public struct Focus: Equatable, Sendable {
        public var id: String
        public var token: Int
    }

    /// What the screen shows a Try again for: never a silent stop.
    public enum Problem: Equatable, Sendable {
        case first, jump(String), earlier, more
    }

    public let window: LetterWindow<Item>
    public private(set) var focus: Focus?
    @ObservationIgnored private let articles: [String]
    @ObservationIgnored private let name: (Item) -> String
    @ObservationIgnored private let id: (Item) -> String
    @ObservationIgnored private var lastLetter: String?
    @ObservationIgnored private var picks = 0
    @ObservationIgnored private var focusTokens = 0

    public init(list: TVLetterList<Item>, kind: String, articles: [String], name: @escaping (Item) -> String,
                id: @escaping (Item) -> String) {
        let cache = LetterPositionCache(key: .init(kind: kind, account: "", scope: "", total: nil), names: list.names) { rank in
            try await list.offset(forRank: rank)
        }
        self.articles = articles; self.name = name; self.id = id
        window = LetterWindow(pageSize: list.pageSize, articles: articles, cache: cache, name: name, id: id) { offset in
            let page = try await list.page(offset)
            return LetterPage(items: page.items, next: page.next, end: page.end, total: page.total)
        }
    }

    /// What needs a Try again, most basic first.
    public var problem: Problem? {
        if window.phase == .failed { return .first }
        if window.jumpFailure != nil, let lastLetter { return .jump(lastLetter) }
        if window.earlierFailure != nil { return .earlier }
        if window.moreFailure != nil { return .more }
        return nil
    }

    /// A letter chosen on the rail: the window opens at its first row and that row takes focus. The latest letter wins.
    public func pick(_ letter: String) async {
        picks += 1
        let mine = picks
        lastLetter = letter
        let before = window.landing?.token
        await window.jump(to: letter).value
        guard mine == picks, window.jumpFailure == nil, let landing = window.landing, landing.token != before else { return }
        focusTokens += 1
        focus = Focus(id: landing.id, token: focusTokens)
    }

    /// Round 47 A4 (A3 re-review m1, D731): focus landed on a row of the list (`id`), the asked-for one or another the
    /// listener chose first: the request is used up, so a row laid out again later never pulls focus back (from the rail,
    /// say). nil (focus outside the list) leaves a request still waiting for its row to be laid out.
    public func focusSettled(on id: String?) {
        guard id != nil, focus != nil else { return }
        focus = nil
    }

    /// Round 47 A4 (A3 re-review m2, D731): after rows are read above, the list scrolls back to the row that was first
    /// only while focus is on that row or nowhere in the list; focus that has moved on stays where it is.
    public static func keepsInView(anchorId: String, focusedId: String?) -> Bool {
        focusedId == nil || focusedId == anchorId
    }

    /// Focus moved to `id`: on the window's first row (with rows above still unread) the page above is read, and focus
    /// stays on that row. Answers the read, or nil when nothing is to be read (or a failed read waits for Try again).
    @discardableResult
    public func focusMoved(to id: String?) -> Task<Void, Never>? {
        guard let id, let first = window.items.first, self.id(first) == id,
              !window.atStart, !window.loadingEarlier, window.jumping == nil, window.earlierFailure == nil else { return nil }
        return Task { await self.window.loadEarlier() }
    }

    /// The bar letter of the focused row, for re-running its jump.
    public func letter(ofFocused focusedId: String?) -> String? {
        guard let focusedId, let item = window.items.first(where: { id($0) == focusedId }) else { return nil }
        return LetterIndex.barKey(name(item), ignoringArticles: articles)
    }

    /// An earlier read that came back short would only read the same range again: the focused row's letter jumps again.
    public static func rerunsJump(for error: any Error) -> Bool { error is LetterWindow<Item>.ShortRead }

    /// Try again for whatever failed.
    public func tryAgain(focusedId: String?) async {
        switch problem {
        case nil: return
        case .first: await window.load()
        case .jump(let letter): await pick(letter)
        case .more: await window.loadMore()
        case .earlier:
            guard let error = window.earlierFailure, Self.rerunsJump(for: error),
                  let letter = letter(ofFocused: focusedId) ?? letter(ofFocused: window.items.first.map(id)) else {
                await window.loadEarlier()
                return
            }
            await pick(letter)
            if window.earlierFailure != nil {
                // The letter was inside the window, so nothing was read again: start over from the top and jump once more.
                await window.load()
                await pick(letter)
            }
        }
    }
}
