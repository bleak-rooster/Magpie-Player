import Foundation
import Observation

/// Round 44 L1 (owner, 2026-12-21; D696–D705): choosing a letter on the A–Z bar shows only the items filed under that
/// letter, with exactly the filing rule the letter headers and seek already use (`LetterIndex`); it is a filter, not a
/// scroll. The pure rules, shared by the phone and the TV (Browse is all the TV may link, D455):
/// - an in-memory list's items of a letter (`items`), both "#" runs included (D225);
/// - a server-paged list's offsets of a letter (`ranges`): from the letter's first offset to the next letter's, the last
///   letter's to the start of what sorts after Z, and "#" the run before A and the run after Z;
/// - where the letters start (`LetterPositionCache`, found in the background) and the paged read of one letter
///   (`PagedLetterFilter`, the latest letter wins).
///
/// Round 47: retired by A4. A letter jumps again (D719, `LetterWindow`); the positions, `LetterPage` and the seek ranks
/// moved to `LetterPositions.swift`. The filter types stay only until the phone and the TV stop using them.
public enum LetterFilter {
    /// The items filed under `letter` in `sections` (the list's own runs), in list order. Synchronous and linear.
    public static func items<Item>(_ items: [Item], letter: String, sections: [LetterIndex.Section]) -> [Item] {
        sections.filter { $0.key == letter }.flatMap { run in items[run.range.clamped(to: items.indices)] }
    }

    /// The same without runs: one fold per item.
    public static func items<Item>(_ items: [Item], letter: String, ignoringArticles articles: [String] = [],
                                   name: (Item) -> String) -> [Item] {
        items.filter { LetterIndex.key(name($0), ignoringArticles: articles) == letter }
    }

    /// The seek rank of what sorts after Z. Round 47 A1: kept here for the filter; the positions own it now.
    public static let pastZ = LetterPositions.pastZ

    /// The seek ranks whose first offsets `ranges(for:)` needs (`LetterPositions.seekRanks`, moved there in round 47).
    public static func seekRanks(for letter: String) -> [Int] { LetterPositions.seekRanks(for: letter) }

    /// A run of the server's offsets: `start` up to (not including) `end`; nil: to the end of the list.
    public struct OffsetRange: Sendable, Equatable {
        public var start: Int
        public var end: Int?
        public init(start: Int, end: Int?) { self.start = start; self.end = end }
        public var isEmpty: Bool { end.map { $0 <= start } ?? false }
    }

    /// The offsets of `letter` in a list the server sorts, given the first offsets (`starts`, by seek rank) that
    /// `seekRanks(for:)` names; nil while one of them isn't known. Empty ranges are dropped (a letter with nothing),
    /// and one at or past `total` too. "#" is two runs: digits and symbols before A, other scripts after Z (D225).
    public static func ranges(for letter: String, starts: [Int: Int], total: Int?) -> [OffsetRange]? {
        let ranks = seekRanks(for: letter)
        guard ranks.count == 2, let first = starts[ranks[0]], let next = starts[ranks[1]] else { return nil }
        let raw: [OffsetRange] = letter == "#"
            ? [OffsetRange(start: 0, end: first), OffsetRange(start: next, end: nil)]
            : [OffsetRange(start: first, end: next)]
        return raw.filter { range in !range.isEmpty && total.map { range.start < $0 } ?? true }
    }
}

/// The words around a letter filter (D696): "Showing B" and "Show all", the empty and loading lines, and what
/// VoiceOver says when a letter settles.
public enum LetterFilterCopy {
    public static let showAll = "Show all"

    private static func words(_ letter: String) -> String { letter == "#" ? "numbers and symbols" : letter }
    private static func startingWith(_ letter: String) -> String { letter == "#" ? "a number or symbol" : letter }

    public static func showing(_ letter: String) -> String { "Showing \(words(letter))" }
    public static func loading(_ letter: String) -> String { "Loading \(words(letter))…" }
    public static func empty(noun: String, letter: String) -> String { "No \(noun) starting with \(startingWith(letter))" }

    /// "Showing artists starting with B, 42" (the count when it is known).
    public static func announcement(noun: String, letter: String, count: Int?) -> String {
        let base = "Showing \(noun) starting with \(startingWith(letter))"
        return count.map { "\(base), \($0)" } ?? base
    }
}

/// One letter of a server-paged list, read within its offsets and nothing else (round 44, D698): the pressed letter's
/// start (and the next letter's) from the cache, then one page read from there, then more on demand, stopping at the
/// letter's end. Rows not filed under the letter (the server's own sort names put "¡Forward" among the F's, D425) are
/// left out. The latest letter wins: choosing another cancels the read and drops a late answer.
@MainActor @Observable public final class PagedLetterFilter<Item: Sendable> {
    public enum Phase: Equatable, Sendable { case idle, loading, ready, failed }

    public private(set) var letter: String?
    public private(set) var items: [Item] = []
    public private(set) var phase: Phase = .idle
    public private(set) var failure: (any Error)?
    public private(set) var loadingMore = false
    /// More of this letter can be read.
    public private(set) var canLoadMore = false

    @ObservationIgnored private let cache: LetterPositionCache
    @ObservationIgnored private let articles: [String]
    @ObservationIgnored private let name: (Item) -> String
    @ObservationIgnored private let id: (Item) -> String
    @ObservationIgnored private let read: @Sendable (Int) async throws -> LetterPage<Item>
    @ObservationIgnored private var token = 0
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var ranges: [LetterFilter.OffsetRange] = []
    @ObservationIgnored private var rangeIndex = 0
    @ObservationIgnored private var cursor = 0

    public init(cache: LetterPositionCache, articles: [String], name: @escaping (Item) -> String,
                id: @escaping (Item) -> String, read: @escaping @Sendable (Int) async throws -> LetterPage<Item>) {
        self.cache = cache; self.articles = articles; self.name = name; self.id = id; self.read = read
    }

    /// Shows only `letter`: at once empty and loading, then its first page. The latest choice wins.
    @discardableResult
    public func choose(_ letter: String) -> Task<Void, Never> {
        token += 1
        let mine = token
        task?.cancel()
        self.letter = letter
        items = []; phase = .loading; failure = nil; canLoadMore = false; loadingMore = false
        ranges = []; rangeIndex = 0
        let work = Task { await self.run(letter, mine) }
        task = work
        return work
    }

    /// Looks for every letter's start in the background (the first page is showing).
    public func startScanning() { cache.scanAll() }

    /// The screen went away (an item opened, another tab): stop reading and seeking, keep the letter.
    public func suspend() {
        suspended = true
        cache.cancel()
        guard letter != nil else { return }
        token += 1
        task?.cancel(); task = nil
        loadingMore = false
        if phase != .ready { phase = .idle }
    }

    /// The screen is back: the scan for letters' starts runs again (it was cut off), and a letter still waiting for its
    /// first page reads it again.
    public func resume() {
        if suspended { suspended = false; cache.scanAll() }
        guard let letter, phase != .ready else { return }
        choose(letter)
    }

    /// Back to everything.
    public func clear() {
        token += 1
        task?.cancel(); task = nil
        letter = nil; items = []; phase = .idle; failure = nil; canLoadMore = false; loadingMore = false
        ranges = []
    }

    /// The next page of the letter, when the last row appears. Stops at the letter's end.
    public func loadMore() async {
        guard canLoadMore, !loadingMore, phase == .ready else { return }
        let mine = token
        loadingMore = true
        defer { if mine == token { loadingMore = false } }
        await fill(mine, minimum: 1)
    }

    private func run(_ letter: String, _ mine: Int) async {
        let wanted = LetterFilter.seekRanks(for: letter)
        cache.prioritise(wanted)
        var starts: [Int: Int] = [:]
        for rank in wanted {
            guard let value = await cache.start(of: rank) else {
                guard mine == token else { return }
                failure = URLError(.cannotFindHost); phase = .failed
                return
            }
            starts[rank] = value
        }
        guard mine == token else { return }
        guard let found = LetterFilter.ranges(for: letter, starts: starts, total: cache.key.total) else {
            phase = .failed   // never loading for ever (a letter with no seek ranks)
            failure = URLError(.badURL)
            return
        }
        ranges = found; rangeIndex = 0; cursor = found.first?.start ?? 0
        guard !found.isEmpty else { phase = .ready; return }
        canLoadMore = true
        await fill(mine, minimum: 1)
        if mine == token, phase == .loading { phase = .ready }
    }

    /// Reads pages until `minimum` rows of the letter have been added or its offsets are used up.
    private func fill(_ mine: Int, minimum: Int) async {
        var added = 0
        while added < minimum, rangeIndex < ranges.count {
            let range = ranges[rangeIndex]
            do {
                let page = try await read(cursor)
                guard mine == token, !Task.isCancelled else { return }
                let room = range.end.map { max(0, $0 - cursor) } ?? page.items.count
                let inRange = page.items.prefix(room)
                let kept = inRange.filter { LetterIndex.key(name($0), ignoringArticles: articles) == letter }
                // Round 44 L1 fix round 1 (I2): rows of another letter inside the range: the positions are stale.
                let stale = kept.count < inRange.count
                let known = Set(items.map(id))
                let fresh = kept.filter { !known.contains(id($0)) }
                items += fresh
                added += fresh.count
                cursor = page.next
                let ended = page.end || (range.end.map { cursor >= $0 } ?? false) || page.items.isEmpty
                if ended {
                    rangeIndex += 1
                    if rangeIndex < ranges.count { cursor = ranges[rangeIndex].start }
                }
                phase = .ready
                if stale, let letter { cache.forgetStarts(for: letter) }
            } catch {
                guard mine == token, !Task.isCancelled else { return }
                if items.isEmpty { failure = error; phase = .failed } else { failure = error }
                canLoadMore = true
                return
            }
        }
        if mine == token { canLoadMore = rangeIndex < ranges.count }
    }
}
