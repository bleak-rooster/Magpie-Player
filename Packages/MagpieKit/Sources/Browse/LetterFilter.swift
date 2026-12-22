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

    /// The seek rank of `letter` ("A" is 1 … "Z" is 26; "#" is 0) and the rank of what sorts after Z.
    public static let pastZ = 27

    /// The seek ranks whose first offsets `ranges(for:)` needs: the letter's and the next one's (past Z after "Z"); for
    /// "#" the first letter's and what sorts after Z.
    public static func seekRanks(for letter: String) -> [Int] {
        guard let rank = LetterIndex.letters.firstIndex(of: letter) else { return [] }
        return rank == 0 ? [1, pastZ] : [rank, rank + 1]
    }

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

/// One page of a paged list read for a letter: the items from an offset, where the next read starts, and whether that
/// was the end of the list.
public struct LetterPage<Item: Sendable>: Sendable {
    public var items: [Item]
    public var next: Int
    public var end: Bool
    public init(items: [Item], next: Int, end: Bool) { self.items = items; self.next = next; self.end = end }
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

/// Where each letter starts in a server-paged list's order (round 44, D697): found in the background after the first
/// page shows, at most `maxConcurrent` seeks at once, the pressed letter first. Kept for the session by `LetterPositionStore`.
/// A seek answers the first offset filed at or after a rank (`LetterFilter.seekRanks`); a failed one is simply not kept,
/// so the next press asks again.
@MainActor public final class LetterPositionCache {
    /// What the positions are valid for: the list, the account, the library scope and how long the list is.
    public struct Key: Hashable, Sendable {
        public var kind: String
        public var account: String
        public var scope: String
        public var total: Int?
        public init(kind: String, account: String, scope: String, total: Int?) {
            self.kind = kind; self.account = account; self.scope = scope; self.total = total
        }
    }

    public let key: Key
    public let maxConcurrent: Int
    /// Round 45 LF (D710): the names every seek of this list reads through, so they are kept (and cleared) with this cache.
    public let names: LetterNameBlocks?
    public private(set) var starts: [Int: Int] = [:]
    private let seek: @Sendable (Int) async throws -> Int
    private var pending: [Int] = []
    private var inFlight: Set<Int> = []
    private var tasks: [Int: Task<Void, Never>] = [:]
    private var waiters: [Int: [CheckedContinuation<Int?, Never>]] = [:]

    public init(key: Key, maxConcurrent: Int = 4, names: LetterNameBlocks? = nil,
                seek: @escaping @Sendable (Int) async throws -> Int) {
        self.key = key; self.maxConcurrent = max(1, maxConcurrent); self.names = names; self.seek = seek
    }

    /// Looks for every letter's start, A first, in the background.
    public func scanAll() {
        for rank in 1...LetterFilter.pastZ where starts[rank] == nil && !inFlight.contains(rank) && !pending.contains(rank) {
            pending.append(rank)
        }
        pump()
    }

    /// Puts `ranks` at the front of the queue (the pressed letter's), without waiting.
    public func prioritise(_ ranks: [Int]) {
        let wanted = ranks.filter { starts[$0] == nil && !inFlight.contains($0) }
        pending.removeAll { wanted.contains($0) }
        pending.insert(contentsOf: wanted, at: 0)
        pump()
    }

    /// The first offset of `rank`: at once when known, else when its seek ends (nil when it failed or was cancelled).
    public func start(of rank: Int) async -> Int? {
        if let known = starts[rank] { return known }
        prioritise([rank])
        if let known = starts[rank] { return known }
        return await withCheckedContinuation { continuation in
            waiters[rank, default: []].append(continuation)
            pump()
        }
    }

    /// Letters whose starts were already found again this cache's life (fix round 2, R1).
    private var refound: Set<String> = []

    /// Round 44 L1 fix round 2 (R1; D697): rows of another letter inside `letter`'s range may mean its positions are
    /// wrong (the server's order moved), so forget that letter's two starts and the next press finds them again: at most
    /// once per letter per cache, since an ordinary straggler ("¡Forward, Russia!" among the F's, D425) would otherwise
    /// cost a re-find on every view. Other letters' starts, the scan and the store's copy stay. A second real move of
    /// the same letter within one cache's life isn't found again until the store's five-minute expiry replaces it.
    @discardableResult
    func forgetStarts(for letter: String) -> Bool {
        guard refound.insert(letter).inserted else { return false }
        names?.forget()   // Round 45 LF (D710): the names were read from the order that moved
        for rank in LetterFilter.seekRanks(for: letter) { starts[rank] = nil }
        return true
    }

    /// Stops looking (the screen went away); answers anyone waiting with nil.
    public func cancel() {
        pending = []
        for task in tasks.values { task.cancel() }
        for (_, list) in waiters { for c in list { c.resume(returning: nil) } }
        waiters = [:]
    }

    private func pump() {
        while inFlight.count < maxConcurrent, !pending.isEmpty {
            let rank = pending.removeFirst()
            guard starts[rank] == nil, !inFlight.contains(rank) else { continue }
            inFlight.insert(rank)
            tasks[rank] = Task { [seek] in
                let found = try? await seek(rank)
                self.finish(rank, found)
            }
        }
    }

    private func finish(_ rank: Int, _ found: Int?) {
        inFlight.remove(rank)
        tasks[rank] = nil
        if let found { starts[rank] = found }
        for c in waiters.removeValue(forKey: rank) ?? [] { c.resume(returning: found) }
        pump()
    }
}

/// The session's position caches, one per `LetterPositionCache.Key` (round 44, D697): a list of another account, scope
/// or length never reads another's positions. Bounded, so a long session never grows it.
@MainActor public final class LetterPositionStore {
    private var caches: [LetterPositionCache.Key: (cache: LetterPositionCache, made: Date)] = [:]
    private var order: [LetterPositionCache.Key] = []
    /// Round 45 LF (D710): the names a list's seeks share, one per list, account and scope (not per length: a jump by
    /// letter and the scan read the same ones), kept as long as the positions are.
    private var nameSources: [LetterPositionCache.Key: (names: LetterNameBlocks, made: Date)] = [:]
    private var nameOrder: [LetterPositionCache.Key] = []
    private let limit: Int
    private let lifetime: TimeInterval
    private let now: () -> Date

    /// Round 44 L1 fix round 1 (I2; D697): a cache older than `lifetime` (5 minutes, as the web's W654) is found again,
    /// so a rescan on the server never leaves positions stale for a whole session. `now` is injectable for tests.
    public init(limit: Int = 8, lifetime: TimeInterval = 300, now: @escaping () -> Date = { Date() }) {
        self.limit = max(1, limit); self.lifetime = lifetime; self.now = now
    }

    public func cache(for key: LetterPositionCache.Key, make: () -> LetterPositionCache) -> LetterPositionCache {
        if let existing = caches[key] {
            if now().timeIntervalSince(existing.made) <= lifetime { return existing.cache }
            forget(key)
        }
        let made = make()
        caches[key] = (made, now())
        order.append(key)
        while order.count > limit { forget(order[0]) }
        return made
    }

    /// The names of one list (`kind`, account, scope), made by `make` when none is kept or it is older than the lifetime.
    public func names(for key: LetterPositionCache.Key, make: () -> LetterNameBlocks) -> LetterNameBlocks {
        let asked = key.total
        var key = key
        key.total = nil
        if let existing = nameSources[key] {
            if now().timeIntervalSince(existing.made) <= lifetime {
                // Round 45 LF fix round 1 (I1): the positions are keyed by the list's length; names read before a rescan
                // changed it are of another library, so a different length throws them away at once.
                if let asked, let seen = existing.names.knownTotal, seen != asked { existing.names.forget() }
                return existing.names
            }
            nameSources[key] = nil
            nameOrder.removeAll { $0 == key }
        }
        let made = make()
        nameSources[key] = (made, now())
        nameOrder.append(key)
        while nameOrder.count > limit { nameSources[nameOrder.removeFirst()] = nil }
        return made
    }

    private func forget(_ key: LetterPositionCache.Key) {
        caches.removeValue(forKey: key)?.cache.cancel()
        order.removeAll { $0 == key }
    }

    /// Sign-out or an account switch: nothing found is kept.
    public func removeAll() {
        for entry in caches.values { entry.cache.cancel() }
        caches = [:]; order = []
        nameSources = [:]; nameOrder = []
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
