import Foundation

/// Where each letter starts in a server-paged list (round 44, D697; round 45, D709–D715), and the page a read gives.
/// Round 47 A1 (owner, 2026-12-29; D719, D721): moved out of `LetterFilter.swift`, since a letter jumps again
/// (`LetterWindow`) and the filter is retired; nothing in them changed but "~" (what sorts after Z) having its rank.
public enum LetterPositions {
    /// The seek rank of what sorts after Z ("~" on the bar: other alphabets, emoji). "A" is 1 … "Z" is 26; "#" is 0.
    public static let pastZ = 27

    /// The seek ranks whose starts bound `letter`'s run: the letter's and the next one's (past Z after "Z"); for "#" the
    /// first letter's and what sorts after Z (both "#" runs, D225, as the filter read them); for "~" its own (it runs to
    /// the end). Empty for anything else.
    public static func seekRanks(for letter: String) -> [Int] {
        if letter == LetterIndex.otherAlphabets { return [pastZ] }
        guard let rank = LetterIndex.letters.firstIndex(of: letter) else { return [] }
        return rank == 0 ? [1, pastZ] : [rank, rank + 1]
    }
}

/// One page of a paged list read for a letter: the items from an offset, where the next read starts, and whether that
/// was the end of the list. Round 47 A1 (D721): and how long the whole list is, when the read says (songs do), so a
/// jump past the end reads the last page at once.
public struct LetterPage<Item: Sendable>: Sendable {
    public var items: [Item]
    public var next: Int
    public var end: Bool
    public var total: Int?
    public init(items: [Item], next: Int, end: Bool, total: Int? = nil) {
        self.items = items; self.next = next; self.end = end; self.total = total
    }
}

/// Where each letter starts in a server-paged list's order (round 44, D697): found in the background after the first
/// page shows, at most `maxConcurrent` seeks at once, the pressed letter first. Kept for the session by `LetterPositionStore`.
/// A seek answers the first offset filed at or after a rank (`LetterPositions.seekRanks`); a failed one is simply not kept,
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
        for rank in 1...LetterPositions.pastZ where starts[rank] == nil && !inFlight.contains(rank) && !pending.contains(rank) {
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
        for rank in LetterPositions.seekRanks(for: letter) { starts[rank] = nil }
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
