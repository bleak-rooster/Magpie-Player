import Foundation
import Observation
import Browse

/// Round 44 L1 (owner, 2026-12-21; D699): on the Apple TV, choosing a letter on the rail shows only that letter's items in
/// the list; the rail's "Show all" (and choosing the same letter again) brings the whole list back. The shared rules live
/// in Browse (`LetterFilter`, `PagedLetterFilter`; D455): the in-memory one for Artists, the paged one for Songs and Albums.
public enum TVLetterRule {
    /// What choosing `picked` on the rail does when `current` is shown: the same letter again is Show all (nil).
    public static func choice(current: String?, picked: String) -> String? { current == picked ? nil : picked }

    /// The rail's words for a letter, and for the item that clears (VoiceOver and the screen).
    public static let showAll = LetterFilterCopy.showAll
    public static func label(_ letter: String) -> String { letter == "#" ? "Numbers and symbols" : letter }
    public static func showing(_ letter: String) -> String { LetterFilterCopy.showing(letter) }

    /// Artists, which come whole: the artists of the chosen letter alone (`LetterFilter.items`), Navidrome's articles ignored.
    public static func artists<Item>(_ items: [Item], letter: String?, name: (Item) -> String) -> [Item] {
        guard let letter else { return items }
        return LetterFilter.items(items, letter: letter, ignoringArticles: LetterIndex.navidromeArticles, name: name)
    }
}

/// The TV's Songs or Albums, one letter at a time (D699): the letter's offsets found by the same seeks, one page read from
/// the letter's start, more on demand, and the latest letter wins. Focus goes to the first item when it arrives.
@MainActor @Observable
public final class TVLetterFilter<Item: Sendable> {
    public let filter: PagedLetterFilter<Item>
    @ObservationIgnored private let cache: LetterPositionCache

    public init(list: TVLetterList<Item>, kind: String, articles: [String], name: @escaping (Item) -> String,
                id: @escaping (Item) -> String) {
        let cache = LetterPositionCache(key: .init(kind: kind, account: "", scope: "", total: nil), names: list.names) { rank in
            try await list.offset(forRank: rank)
        }
        self.cache = cache
        filter = PagedLetterFilter(cache: cache, articles: articles, name: name, id: id) { offset in
            let page = try await list.page(offset)
            return LetterPage(items: page.items, next: page.next, end: page.end)
        }
    }

    public var letter: String? { filter.letter }
    public var items: [Item] { filter.items }
    public var isLoading: Bool { filter.phase == .loading }
    public var failed: Bool { filter.phase == .failed }

    /// Looks for every letter's start in the background once the first page shows.
    public func startScanning() { cache.scanAll() }

    /// A letter chosen on the rail: it replaces the one shown; the same letter again is Show all.
    @discardableResult
    public func pick(_ picked: String) -> Task<Void, Never>? {
        guard let next = TVLetterRule.choice(current: filter.letter, picked: picked) else { showAll(); return nil }
        return filter.choose(next)
    }

    public func showAll() { filter.clear() }
    public func loadMore() async { await filter.loadMore() }
}
