import Foundation
import Testing
import Browse

/// Round 44 L1 (owner, 2026-12-21; D696–D705): a letter shows only that letter. The pure rules: the in-memory filter,
/// a paged order's ranges, the letter-start cache and the paged filter's latest-letter-wins.
@Suite struct LetterFilterTests {
    // MARK: - In memory

    @Test func letterFilter_inMemoryKeepsOnlyThatLetter() {
        let names = ["13 Ghosts", "¡Viva!", "Álbum", "Abba", "The Cat", "Cabaret", "Œuvre", "Orbit", "おやすみ", "Zed", "9 Lives"]
        let articles = LetterIndex.navidromeArticles
        func kept(_ letter: String) -> [String] {
            LetterFilter.items(names, letter: letter, ignoringArticles: articles) { $0 }
        }
        #expect(kept("A") == ["Álbum", "Abba"])
        #expect(kept("C") == ["The Cat", "Cabaret"])    // "The" is dropped as the server's sort does
        #expect(kept("O") == ["Œuvre", "Orbit"])
        #expect(kept("#") == ["13 Ghosts", "¡Viva!", "おやすみ", "9 Lives"])   // both "#" runs (D225)
        #expect(kept("Q").isEmpty)
        // Without articles (songs): "The Cat" is a T.
        #expect(LetterFilter.items(names, letter: "T", ignoringArticles: []) { $0 } == ["The Cat"])
    }

    @Test func letterFilter_sectionsAndFoldAgree() {
        let names = ["13", "Abba", "Aha", "Bee", "99", "Cat", "ねこ"]
        let sections = LetterIndex.sections(names) { $0 }
        for letter in LetterIndex.letters {
            #expect(LetterFilter.items(names, letter: letter, sections: sections)
                    == LetterFilter.items(names, letter: letter) { $0 }, "\(letter)")
        }
    }

    // MARK: - Ranges

    @Test func letterRange_isStartToNextLetterWithItems() {
        // Starts as seeks report them: B at 10, C at 10 (no B? no: C has none, so C == D), D at 25, ... Z at 90.
        var starts: [Int: Int] = [:]
        for rank in 1...27 { starts[rank] = 100 }           // everything defaults to the end...
        starts[1] = 5; starts[2] = 10; starts[3] = 25; starts[4] = 25; starts[26] = 90; starts[27] = 100
        for rank in 5...25 { starts[rank] = 90 }
        func range(_ letter: String) -> [LetterFilter.OffsetRange]? { LetterFilter.ranges(for: letter, starts: starts, total: 100) }
        #expect(range("A") == [.init(start: 5, end: 10)])
        #expect(range("B") == [.init(start: 10, end: 25)])
        #expect(range("C") == [])                                              // C has no items
        #expect(range("D") == [.init(start: 25, end: 90)])
        #expect(range("Z") == [.init(start: 90, end: 100)])                    // the last letter runs to the past-Z start
        #expect(range("#") == [.init(start: 0, end: 5)])                       // nothing past Z: no second run
    }

    @Test func letterRange_hashHasBothRunsAndTheLastLetterRunsToTheEnd() {
        let starts: [Int: Int] = Dictionary(uniqueKeysWithValues: (1...26).map { ($0, 10 * $0) }).merging([27: 300]) { $1 }
        #expect(LetterFilter.ranges(for: "#", starts: starts, total: nil) == [.init(start: 0, end: 10), .init(start: 300, end: nil)])
        #expect(LetterFilter.ranges(for: "Z", starts: starts, total: nil) == [.init(start: 260, end: 300)])
        #expect(LetterFilter.ranges(for: "M", starts: [13: 5], total: nil) == nil, "the next letter's start isn't known yet")
        #expect(LetterFilter.seekRanks(for: "M") == [13, 14])
        #expect(LetterFilter.seekRanks(for: "Z") == [26, 27])
        #expect(LetterFilter.seekRanks(for: "#") == [1, 27])
    }

    @Test func letterRange_serverSortTagsStayWithinTheRange() {
        // D425: "¡Forward, Russia!" (ours "#") sits among the F's; the range is the server's, the rows shown are the F's.
        let page = ["Fall", "¡Forward, Russia!", "Fox", "Gone"]
        #expect(LetterFilter.items(page, letter: "F", ignoringArticles: []) { $0 } == ["Fall", "Fox"])
    }

    // MARK: - Positions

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

    // MARK: - Paged filter

    @MainActor @Test func positionCache_latestLetterWins_lateAnswerDropped() async {
        let names = (0..<300).map { i -> String in
            let letter = String(UnicodeScalar(UInt8(ascii: "A") + UInt8(i / 12)))   // 12 of each letter A..Y
            return "\(letter)ane \(i % 12)"
        }
        let gate = PageGate()
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            // the first name filed at or after the rank's letter
            rank > 25 ? names.count : min(names.count, (rank - 1) * 12)
        }
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { offset in
            await gate.read(offset, names: names)
        }
        let b = filter.choose("B")
        #expect(await eventually { await gate.waiting == 1 })       // B's page is read, held
        let c = filter.choose("C")                                   // the finger moved on
        #expect(await eventually { await gate.waiting == 2 })
        await gate.releaseLast()                                     // C answers first
        await c.value
        #expect(filter.letter == "C")
        #expect(filter.items.allSatisfy { $0.hasPrefix("C") } && filter.items.count == 12)
        await gate.releaseAll()                                      // B's late answer
        await b.value
        #expect(filter.items.allSatisfy { $0.hasPrefix("C") }, "B never shows: \(filter.items)")
        #expect(filter.letter == "C")
    }

    @MainActor @Test func pagedFilter_knownStartIsOnePageRead_loadMoreStopsAtTheEnd() async {
        let names = (0..<300).map { i -> String in "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(i / 30)))) \(i % 30)" }
        let counter = Counter()
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: 300)) { rank in
            rank > 25 ? 300 : (rank - 1) * 30
        }
        cache.scanAll()
        #expect(await eventually { cache.starts.count == 27 })
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { offset in
            await counter.bump()
            let end = min(300, offset + 20)
            return LetterPage(items: Array(names[offset..<end]), next: end, end: end >= 300)
        }
        await filter.choose("C").value                                // C = 60..<90, pages of 20
        #expect(await counter.n == 1, "one page read for a known start")
        #expect(filter.items.count == 20 && filter.items.allSatisfy { $0.hasPrefix("C") })
        #expect(filter.canLoadMore)
        await filter.loadMore()
        await filter.loadMore()                                       // 80..<100 ends at 90
        #expect(filter.items.count == 30 && filter.items.allSatisfy { $0.hasPrefix("C") })
        #expect(!filter.canLoadMore)
        await filter.loadMore()
        #expect(await counter.n == 2, "no read past the letter's end")
        filter.clear()
        #expect(filter.letter == nil && filter.items.isEmpty)
    }

    @MainActor @Test func pagedFilter_emptyLetterSaysSo() async {
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: 10)) { _ in 10 }
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { _ in
            LetterPage(items: [], next: 10, end: true)
        }
        await filter.choose("Q").value
        #expect(filter.letter == "Q" && filter.items.isEmpty && filter.phase == .ready)
    }

    // MARK: - Fix round 1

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

    /// Round 44 L1 fix round 2 (R1): an ordinary D425 straggler ("¡Forward, Russia!", ours "#", among the F's) sits inside
    /// a correct range: viewing F again and again re-finds F's two starts at most once, and no other letter's start goes.
    @MainActor @Test func pagedFilter_aHashStragglerInTheFRangeIsAtMostOneRefind() async {
        let seeks = SeekLog()
        let names = (0..<260).map { i -> String in
            i == 3 ? "¡Forward, Russia!" : "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(i / 10)))) row \(i)"
        }
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: 260)) { rank in
            seeks.note(rank)
            return rank > 26 ? 260 : (rank - 1) * 10
        }
        cache.scanAll()
        #expect(await eventually { cache.starts.count == 27 })
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { offset in
            let end = min(260, offset + 20)
            return LetterPage(items: Array(names[offset..<end]), next: end, end: end >= 260)
        }
        await filter.choose("A").value                         // the straggler is in A's range (offsets 0..<10)
        let before = seeks.count
        for _ in 0..<4 {
            filter.clear()
            await filter.choose("A").value
        }
        #expect(filter.items.count == 9, "the straggler is left out: \(filter.items.count)")
        #expect(seeks.count - before <= 2, "at most one re-find of A's two starts, saw \(seeks.count - before)")
        #expect(cache.starts[10] != nil && cache.starts[20] != nil && cache.starts[26] != nil, "other letters' starts survive")
    }

    /// A row that truly moved (the positions are wrong) still makes the next pick find them again.
    @MainActor @Test func pagedFilter_droppedRowsForgetThatLettersPositions() async {
        let store = LetterPositionStore()
        let key = LetterPositionCache.Key(kind: "t", account: "a", scope: "", total: 40)
        let seeks = SeekLog()
        let seek: @Sendable (Int) async throws -> Int = { rank in seeks.note(rank); return rank == 2 ? 0 : (rank == 3 ? 20 : 40) }
        let cache = store.cache(for: key) { LetterPositionCache(key: key, seek: seek) }
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { _ in
            LetterPage(items: (0..<20).map { $0 == 5 ? "Cat" : "B \($0)" }, next: 20, end: false)
        }
        await filter.choose("B").value
        #expect(filter.items.count == 19)
        #expect(cache.starts[2] == nil && cache.starts[3] == nil, "B's two starts were forgotten")
        #expect(store.cache(for: key) { LetterPositionCache(key: key, seek: seek) } === cache, "the store keeps the cache")
        let before = seeks.count
        await filter.choose("B").value
        #expect(seeks.count - before == 2, "the next pick finds them again")
    }

    /// m1: after leaving and coming back, the background scan runs again.
    @MainActor @Test func pagedFilter_resumeRestartsTheScan() async {
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: 60)) { $0 * 2 }
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { _ in
            LetterPage(items: [], next: 0, end: true)
        }
        filter.startScanning()
        filter.suspend()                                         // before any letter: the scan stops
        filter.resume()
        #expect(await eventually { cache.starts.count == 27 }, "the scan finished after resume: \(cache.starts.count)")
    }

    @MainActor @Test func pagedFilter_unknownLetterFailsNeverLoadsForever() async {
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: 1)) { _ in 0 }
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { _ in
            LetterPage(items: [], next: 0, end: true)
        }
        await filter.choose("?").value
        #expect(filter.phase == .failed)
    }

    @MainActor @Test func pagedFilter_leavingCancelsAndComingBackResumes() async {
        let gate = PageGate()
        let names = (0..<60).map { "A \($0)" }
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: 60)) { $0 == 1 ? 0 : 60 }
        let filter = PagedLetterFilter<String>(cache: cache, articles: [], name: { $0 }, id: { $0 }) { offset in
            await gate.read(offset, names: names)
        }
        let work = filter.choose("A")
        #expect(await eventually { await gate.waiting == 1 })
        filter.suspend()
        await gate.releaseAll()   // the held read answers late; its page is dropped
        await work.value
        #expect(filter.letter == "A" && filter.phase != .ready && filter.items.isEmpty, "kept the letter, stopped the work")
        filter.resume()
        #expect(await eventually { await gate.waiting == 1 }, "reads again")
        await gate.releaseAll()
        #expect(await eventually { filter.phase == .ready && filter.items.count == 60 })
    }

    // MARK: - Copy

    @Test func letterFilterCopy_isPlain() {
        #expect(LetterFilterCopy.showing("B") == "Showing B")
        #expect(LetterFilterCopy.showing("#") == "Showing numbers and symbols")
        #expect(LetterFilterCopy.showAll == "Show all")
        #expect(LetterFilterCopy.empty(noun: "artists", letter: "Q") == "No artists starting with Q")
        #expect(LetterFilterCopy.empty(noun: "songs", letter: "#") == "No songs starting with a number or symbol")
        #expect(LetterFilterCopy.loading("B") == "Loading B…")
        #expect(LetterFilterCopy.announcement(noun: "artists", letter: "B", count: 42) == "Showing artists starting with B, 42")
        #expect(LetterFilterCopy.announcement(noun: "artists", letter: "B", count: nil) == "Showing artists starting with B")
        #expect(LetterFilterCopy.announcement(noun: "albums", letter: "#", count: 1) == "Showing albums starting with a number or symbol, 1")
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

private actor PageGate {
    private var held: [CheckedContinuation<Void, Never>] = []
    var waiting: Int { held.count }
    func read(_ offset: Int, names: [String]) async -> LetterPage<String> {
        await withCheckedContinuation { held.append($0) }
        let end = min(names.count, offset + 60)
        return LetterPage(items: Array(names[offset..<end]), next: end, end: end >= names.count)
    }
    func releaseLast() { held.popLast()?.resume() }
    func releaseAll() { let all = held; held = []; for c in all { c.resume() } }
}

private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_000_000) }

private final class SeekLog: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func note(_ rank: Int) { lock.withLock { n += 1 } }
    var count: Int { lock.withLock { n } }
}

private actor Counter { var n = 0; func bump() { n += 1 } }

private func eventually(_ seconds: Double = 5, _ check: @escaping @MainActor @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await check() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await check()
}
