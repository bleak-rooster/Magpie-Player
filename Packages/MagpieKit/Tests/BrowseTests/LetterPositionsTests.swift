import Foundation
import Testing
@testable import Browse

/// Where each letter starts in a server-paged list's order (round 44, D697), kept per list, account, scope and length
/// (`LetterPositionStore`). Round 47 A1 (D719): moved out of the letter filter's file, since the jump now uses them
/// (`LetterWindow`); the tests moved with them, unchanged, and "~" (what sorts after Z) has its seek rank.
@Suite struct LetterPositionsTests {
    @MainActor @Test func positionCache_pressedLetterJumpsQueue_max4InFlight() async {
        let gate = Gate()
        let cache = LetterPositionCache(key: .init(kind: "songs", account: "a", scope: "", total: 100), maxConcurrent: 4) { rank in
            await gate.enter(rank)
            return rank * 10
        }
        cache.scanAll()
        #expect(await eventually { await gate.entered.count == 4 })
        #expect(await gate.entered == [1, 2, 3, 4])
        let pressed = Task { await cache.start(of: 20) }
        for _ in 0..<3 { await Task.yield() }
        await gate.release(1)                                   // a slot frees: the pressed letter goes next
        #expect(await eventually { await gate.entered.contains(20) })
        #expect(await gate.entered == [1, 2, 3, 4, 20])
        #expect(await gate.maxInFlight <= 4)
        await gate.releaseAll()
        #expect(await pressed.value == 200)
        #expect(await eventually { cache.starts.count == 27 })
        #expect(await gate.maxInFlight == 4)
    }

    @MainActor @Test func positionCache_keyedByAccountScopeAndTotal() {
        let a = LetterPositionCache.Key(kind: "songs", account: "jordan@nas.local", scope: "1", total: 500)
        #expect(a == .init(kind: "songs", account: "jordan@nas.local", scope: "1", total: 500))
        #expect(a != .init(kind: "albums", account: "jordan@nas.local", scope: "1", total: 500))
        #expect(a != .init(kind: "songs", account: "sam@nas.local", scope: "1", total: 500))
        #expect(a != .init(kind: "songs", account: "jordan@nas.local", scope: "2", total: 500))
        #expect(a != .init(kind: "songs", account: "jordan@nas.local", scope: "1", total: 501))
        let store = LetterPositionStore()
        var made = 0
        let seek: @Sendable (Int) async throws -> Int = { $0 }
        let one = store.cache(for: a) { made += 1; return LetterPositionCache(key: a, seek: seek) }
        let again = store.cache(for: a) { made += 1; return LetterPositionCache(key: a, seek: seek) }
        let other = store.cache(for: .init(kind: "songs", account: "jordan@nas.local", scope: "1", total: 501)) {
            made += 1; return LetterPositionCache(key: .init(kind: "songs", account: "jordan@nas.local", scope: "1", total: 501), seek: seek)
        }
        #expect(one === again)
        #expect(one !== other)
        #expect(made == 2)
    }

    @MainActor @Test func positionStore_dropsACacheOlderThanFiveMinutes() {
        let clock = Clock()
        let store = LetterPositionStore(lifetime: 300, now: { clock.now })
        let key = LetterPositionCache.Key(kind: "albums", account: "a", scope: "", total: nil)
        let seek: @Sendable (Int) async throws -> Int = { $0 }
        let first = store.cache(for: key) { LetterPositionCache(key: key, seek: seek) }
        clock.now += 299
        #expect(store.cache(for: key) { LetterPositionCache(key: key, seek: seek) } === first, "still fresh at 299 s")
        clock.now += 2
        let second = store.cache(for: key) { LetterPositionCache(key: key, seek: seek) }
        #expect(second !== first, "301 s old: found again")
        clock.now += 100
        #expect(store.cache(for: key) { LetterPositionCache(key: key, seek: seek) } === second, "age counts from when it was made")
    }

    // MARK: - Round 47

    @Test func seekRanksKnowOtherAlphabets() {
        #expect(LetterPositions.pastZ == 27)
        #expect(LetterPositions.seekRanks(for: "~") == [27])
        #expect(LetterPositions.seekRanks(for: "M") == [13, 14])
        #expect(LetterPositions.seekRanks(for: "Z") == [26, 27])
        #expect(LetterPositions.seekRanks(for: "#") == [1, 27])
        #expect(LetterPositions.seekRanks(for: "?") == [])
        // The filter's names (retired by A4) say the same.
        for letter in LetterIndex.letters { #expect(LetterFilter.seekRanks(for: letter) == LetterPositions.seekRanks(for: letter)) }
        #expect(LetterFilter.pastZ == LetterPositions.pastZ)
    }

    @Test func letterPageCarriesTheTotalWhenTheReadGivesIt() {
        let plain = LetterPage(items: ["A"], next: 1, end: false)
        #expect(plain.total == nil)
        let counted = LetterPage(items: ["A"], next: 1, end: false, total: 40)
        #expect(counted.total == 40 && counted.items == ["A"] && counted.next == 1 && !counted.end)
    }

    @MainActor @Test func forgettingOtherAlphabetsForgetsOnlyItsStart() async {
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: 100)) { $0 * 3 }
        cache.scanAll()
        #expect(await eventually { cache.starts.count == 27 })
        #expect(cache.forgetStarts(for: "~"))
        #expect(cache.starts[27] == nil && cache.starts.count == 26)
        #expect(!cache.forgetStarts(for: "~"), "once per cache")
    }
}

private actor Gate {
    var entered: [Int] = []
    private var inFlight = 0
    var maxInFlight = 0
    private var held: [Int: CheckedContinuation<Void, Never>] = [:]
    private var open = false
    func enter(_ rank: Int) async {
        entered.append(rank)
        inFlight += 1; maxInFlight = max(maxInFlight, inFlight)
        if !open { await withCheckedContinuation { held[rank] = $0 } }
        inFlight -= 1
    }
    func release(_ rank: Int) { held.removeValue(forKey: rank)?.resume() }
    func releaseAll() { open = true; for c in held.values { c.resume() }; held = [:] }
}

private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_000_000) }

private func eventually(_ seconds: Double = 5, _ check: @escaping @MainActor @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await check() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await check()
}
