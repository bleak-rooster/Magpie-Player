import Foundation
import Testing
@testable import Browse

/// Round 47 A1 (owner, 2026-12-29; D719, D721, D722): a letter jumps into the whole of a server-paged list. The window
/// opens at the letter's start (kept by `LetterPositionCache`, D697), so the letter's first row is the window's first
/// row; earlier pages are read as the listener scrolls up, later ones as they scroll down.
@MainActor @Suite struct LetterWindowTests {
    // MARK: - Jumping

    @Test func aKnownLetterIsOnePageReadAndLandsOnItsFirstRow() async {
        let names = Library.lettered(perLetter: 30)          // A 0..<30, B 30..<60, …
        let server = Server(names: names)
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        let before = await server.reads.count
        await window.jump(to: "M").value
        #expect(await server.reads.count - before == 1, "a known letter is one page read")
        #expect(await server.reads.last == 360)
        #expect(window.windowStart == 360 && window.windowEnd == 380)
        #expect(window.items.first == "M 0" && window.items.count == 20)
        #expect(window.landing?.id == "M 0")
        #expect(window.jumping == nil && window.jumpFailure == nil)
        #expect(!window.atStart && !window.atEnd)
    }

    @Test func aLetterInsideTheWindowLandsWithNoRead() async {
        let names = Library.lettered(perLetter: 5)
        let server = Server(names: names)
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()                                   // A..D
        let before = await server.reads.count
        let first = window.landing?.token ?? 0
        await window.jump(to: "C").value
        #expect(await server.reads.count == before)
        #expect(window.landing?.id == "C 0")
        #expect(window.windowStart == 0 && window.items.count == 20)
        await window.jump(to: "C").value                       // the same letter again lands again (a new token)
        #expect(window.landing?.id == "C 0" && (window.landing?.token ?? 0) > first + 1)
    }

    @Test func otherAlphabetsOpensAtRank27() async {
        let names = Library.lettered(perLetter: 10) + ["Кино", "Кукушка", "周杰伦"]   // 260 letter rows, then 3
        let server = Server(names: names)
        let seeks = SeekLog()
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            seeks.note(rank)
            return Library.start(of: rank, in: names)
        }
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await window.jump(to: LetterIndex.otherAlphabets).value
        #expect(seeks.ranks.contains(27))
        #expect(window.windowStart == 260)
        #expect(window.items == ["Кино", "Кукушка", "周杰伦"])
        #expect(window.landing?.id == "Кино")
        #expect(window.atEnd)
    }

    @Test func hashOpensAtZero() async {
        let names = ["13 Ghosts", "9 Lives"] + Library.lettered(perLetter: 10)
        let server = Server(names: names)
        let seeks = SeekLog()
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            seeks.note(rank)
            return Library.start(of: rank, in: names)
        }
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await window.jump(to: "#").value                      // in the window already: no read, no seek
        #expect(window.landing?.id == "13 Ghosts")
        await window.jump(to: "P").value
        #expect(window.windowStart == 152)
        #expect(await eventually { cache.starts.count == 27 }, "the background scan has ended")
        let ranksBefore = seeks.ranks.count
        await window.jump(to: "#").value
        #expect(seeks.ranks.count == ranksBefore, "\"#\" needs no seek")
        #expect(window.windowStart == 0 && window.items.first == "13 Ghosts" && window.atStart)
        #expect(window.landing?.id == "13 Ghosts")
    }

    @Test func aLetterPastTheEndLandsOnTheLastRow() async {
        let names = Library.lettered(perLetter: 10, letters: 13)   // A…M, 130 rows
        let server = Server(names: names)
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await window.jump(to: "Z").value                      // Z's start is the end of the list
        #expect(window.items.last == "M 9")
        #expect(window.landing?.id == "M 9")
        #expect(window.atEnd && window.windowEnd == 130)
        #expect(!window.items.isEmpty)
        // Without a known total: the read at the end comes back empty, so the page before it is read.
        let blind = Library.window(Server(names: names, sendsTotal: false),
                                   cache: LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: nil)) { _ in 130 },
                                   pageSize: 20)
        await blind.load()
        await blind.jump(to: "Y").value
        #expect(blind.landing?.id == "M 9" && blind.items.last == "M 9")
    }

    @Test func aLetterWithNothingLandsOnTheNextLettersFirstRow() async {
        let names = Library.lettered(perLetter: 10).filter { !$0.hasPrefix("Q") }   // no Q
        let server = Server(names: names)
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await window.jump(to: "Q").value
        #expect(window.landing?.id == "R 0")
    }

    @Test func theLatestLetterWins_lateAnswerDropped() async {
        let names = Library.lettered(perLetter: 30)
        let server = Server(names: names)
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await server.hold()
        let b = window.jump(to: "M")
        #expect(await eventually { await server.waiting == 1 })
        #expect(window.jumping == "M")
        let c = window.jump(to: "T")
        #expect(await eventually { await server.waiting == 2 })
        #expect(window.jumping == "T")
        await server.releaseLast()                            // T answers first
        await c.value
        #expect(window.landing?.id == "T 0" && window.windowStart == 570)
        #expect(window.jumping == nil)
        let token = window.landing?.token
        await server.releaseAll()                             // M's late answer
        await b.value
        #expect(window.landing?.id == "T 0" && window.landing?.token == token, "M never lands")
        #expect(window.items.first == "T 0" && window.windowStart == 570)
    }

    @Test func aFailedJumpLeavesTheListWhereItWas() async {
        let names = Library.lettered(perLetter: 30)
        let server = Server(names: names, failing: [360])
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await window.jump(to: "C").value
        let landed = window.landing
        let items = window.items
        await window.jump(to: "M").value
        #expect(window.jumpFailure != nil)
        #expect(window.jumping == nil)
        #expect(window.items == items && window.windowStart == 60 && window.landing == landed)
        await window.jump(to: "N").value                      // the next jump clears the failure
        #expect(window.jumpFailure == nil && window.landing?.id == "N 0")
        // A seek that fails is a failed jump too.
        let blind = Library.window(server, cache: LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: nil)) { _ in
            throw URLError(.timedOut)
        }, pageSize: 20)
        await blind.load()
        await blind.jump(to: "K").value
        #expect(blind.jumpFailure != nil && blind.windowStart == 0 && blind.items.first == "A 0")
    }

    /// A letter pressed while the first page is still read, whose own read fails: the first page still shows.
    @Test func aJumpWhileTheFirstPageIsReadNeverLeavesItLoading() async {
        let names = Library.lettered(perLetter: 30)
        let server = Server(names: names, failing: [360])
        let window = Library.window(server, cache: await Library.scannedCache(names), pageSize: 20)
        await server.hold()
        let load = Task { await window.load() }
        #expect(await eventually { await server.waiting == 1 })
        let jump = window.jump(to: "M")
        #expect(await eventually { await server.waiting == 2 })
        await server.releaseAll()
        await jump.value
        await load.value
        #expect(window.jumpFailure != nil)
        #expect(window.phase == .loaded && window.items.first == "A 0", "phase \(window.phase)")
    }

    /// D722: positions kept from before a rescan point at an earlier letter's row. The letter's starts are found again
    /// once; when even that lands before the letter, the jump moves on to the letter's first row in what it read.
    @Test func staleStartIsFoundAgainOnce_neverLandsBeforeTheLetter() async {
        let names = Library.lettered(perLetter: 10)
        let server = Server(names: names)
        let seeks = SeekLog()
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            seeks.note(rank)
            // The first seek of C (rank 3) answers B's start (the list moved since); later ones are right.
            if rank == 3, seeks.ranks.filter({ $0 == 3 }).count == 1 { return 10 }
            return Library.start(of: rank, in: names)
        }
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await window.jump(to: "C").value
        #expect(window.landing?.id == "C 0")
        #expect(seeks.ranks.filter { $0 == 3 }.count == 2, "found again once")

        // Always stale: found again once, then it lands on the letter's first row it read (never on a B).
        let stubborn = SeekLog()
        let wrong = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            stubborn.note(rank)
            return rank == 7 ? 52 : Library.start(of: rank, in: names)     // G: always F's third row
        }
        let other = Library.window(Server(names: names), cache: wrong, pageSize: 20)
        await other.load()
        await other.jump(to: "G").value
        #expect(other.landing?.id == "G 0")
        #expect(stubborn.ranks.filter { $0 == 7 }.count == 2, "found again only once")
        await other.jump(to: "A").value
        await other.jump(to: "G").value                        // the letter isn't found again a second time
        #expect(stubborn.ranks.filter { $0 == 7 }.count == 2)
        #expect(other.landing?.id == "G 0")
        // A later letter's row at the start is fine (the server's sort-tag stragglers, D425): no re-find.
        let late = SeekLog()
        let ahead = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            late.note(rank)
            return rank == 4 ? 40 : Library.start(of: rank, in: names)     // D's start lands on E's first row
        }
        let third = Library.window(Server(names: names), cache: ahead, pageSize: 20)
        await third.load()
        await third.jump(to: "D").value
        #expect(third.landing?.id == "E 0")
        #expect(late.ranks.filter { $0 == 4 }.count == 1)
    }

    // MARK: - Scrolling up and down

    @Test func earlierPagePrependsOnlyRowsBeforeTheWindow() async {
        let names = Library.lettered(perLetter: 10)
        // The server answers more than a page (35 rows) and repeats a row the window already has.
        let server = Server(names: names, pageOverride: 35)
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        await window.jump(to: "E").value                       // 40..<75
        #expect(window.windowStart == 40)
        let token = window.prepended?.token ?? 0
        await window.loadEarlier()
        #expect(await server.reads.last == 20)
        #expect(window.windowStart == 20)
        #expect(Array(window.items.prefix(21)) == Array(names[20...40]))
        #expect(Set(window.items).count == window.items.count, "no row twice")
        #expect(window.prepended?.count == 20 && window.prepended?.anchorId == "E 0")
        #expect((window.prepended?.token ?? 0) > token)
        #expect(window.landing?.id == "E 0", "landing isn't moved by a prepend")
        await window.loadEarlier()                             // 0..<20, then the top
        #expect(window.windowStart == 0 && window.atStart)
        #expect(Array(window.items.prefix(41)) == Array(names[0...40]))
        #expect(window.prepended?.anchorId == "C 0")
    }

    @Test func earlierAndMoreStopAtTheEnds() async {
        let names = Library.lettered(perLetter: 2, letters: 5)    // 10 rows
        let server = Server(names: names)
        let cache = await Library.scannedCache(names)
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        #expect(window.atStart && window.atEnd)
        let before = await server.reads.count
        await window.loadEarlier()
        await window.loadMore()
        #expect(await server.reads.count == before, "nothing to read at either end")
        // While a jump reads, neither direction reads.
        let long = Library.lettered(perLetter: 30)
        let slow = Server(names: long)
        let window2 = Library.window(slow, cache: await Library.scannedCache(long), pageSize: 20)
        await window2.load()
        await window2.jump(to: "M").value
        await slow.hold()
        let jump = window2.jump(to: "T")
        #expect(await eventually { await slow.waiting == 1 })
        let count = await slow.reads.count
        await window2.loadMore()
        await window2.loadEarlier()
        #expect(await slow.reads.count == count)
        await slow.releaseAll()
        await jump.value
        // One read at a time each way.
        await slow.hold()
        let more1 = Task { await window2.loadMore() }
        #expect(await eventually { await slow.waiting == 1 })
        await window2.loadMore()
        #expect(await slow.waiting == 1, "a second loadMore while one reads is a no-op")
        await slow.releaseAll()
        await more1.value
        #expect(window2.windowEnd == 610 && window2.items.count == 40)
        // Down to the end.
        while !window2.atEnd { await window2.loadMore() }
        #expect(window2.items.last == "Z 29" && window2.windowEnd == 780)
        let atEnd = await slow.reads.count
        await window2.loadMore()
        #expect(await slow.reads.count == atEnd)
    }

    @Test func aMoreReadStartedBeforeAJumpIsDropped() async {
        let names = Library.lettered(perLetter: 30)
        let server = Server(names: names)
        let window = Library.window(server, cache: await Library.scannedCache(names), pageSize: 20)
        await window.load()
        await server.hold()
        let more = Task { await window.loadMore() }
        #expect(await eventually { await server.waiting == 1 })
        let jump = window.jump(to: "M")
        #expect(await eventually { await server.waiting == 2 })
        await server.releaseLast()                              // the jump answers first: the window restarts at M
        await jump.value
        await server.releaseAll()                               // the more read (from 20) answers late
        await more.value
        #expect(window.items.first == "M 0" && window.windowStart == 360 && window.windowEnd == 380)
        #expect(window.items.count == 20)
        #expect(window.items.allSatisfy { $0 >= "M" })
    }

    /// 200 seeded lists: a jump to any bar letter, then `loadEarlier` until the top, holds every row once and in order.
    @Test func scrollingUpFromALetterReachesTheTop() async {
        var rng = SeededRandom(state: 47)
        for round in 0..<200 {
            let names = Library.random(count: Int.random(in: 0...240, using: &rng), using: &rng)
            let pageSize = Int.random(in: 1...40, using: &rng)
            let server = Server(names: names)
            let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
                Library.start(of: rank, in: names)
            }
            let window = Library.window(server, cache: cache, pageSize: pageSize)
            await window.load()
            let letter = LetterIndex.barLetters.randomElement(using: &rng)!
            await window.jump(to: letter).value
            #expect(window.jumpFailure == nil, "round \(round)")
            if let landed = window.landing?.id, let rank = Library.barRank(letter) {
                // It never lands before its letter, unless the letter has nothing at or after it (the last row).
                #expect(LetterIndex.rank(landed) >= rank || landed == names.last, "round \(round) \(letter) \(landed)")
            }
            var guardCount = 0
            while !window.atStart, guardCount < 500 { await window.loadEarlier(); guardCount += 1 }
            #expect(window.atStart, "round \(round)")
            #expect(window.items == Array(names.prefix(window.items.count)), "round \(round) \(letter) page \(pageSize)")
            #expect(window.windowEnd == window.items.count || names.isEmpty, "round \(round)")
        }
    }

    // MARK: - Fix round 1

    /// M1: a read before the window that comes back short (the list shrank) can't leave a hole: the window stays one
    /// contiguous run of offsets, and reaches the top only when the rows really reach offset 0.
    @Test func aShortEarlierReadLeavesNoHole() async {
        let names = Library.lettered(perLetter: 10)
        let server = Server(names: names, shortOnce: [20: 5])
        let window = Library.window(server, cache: await Library.scannedCache(names), pageSize: 20)
        await window.load()
        await window.jump(to: "E").value                       // 40..<60
        await window.loadEarlier()                             // read 20 gives 5 rows: 20..<25, not next to 40
        #expect(window.windowStart + window.items.count == window.windowEnd, "contiguous")
        #expect(window.windowStart == 40 && window.items.first == "E 0" && !window.atStart)
        #expect(window.earlierFailure != nil, "the short read is said, not glued on")
        await window.loadEarlier()                             // a whole read now
        #expect(window.windowStart == 20 && window.windowStart + window.items.count == window.windowEnd)
        #expect(Array(window.items.prefix(21)) == Array(names[20...40]) && window.earlierFailure == nil)
        await window.loadEarlier()
        #expect(window.atStart && window.windowStart == 0 && window.items == Array(names[0..<60]))
    }

    /// A3 fix round 1 (I1): loading the list again clears an earlier or later page's failure, so a Try again that starts
    /// over from the top never leaves a failure standing that nothing can clear.
    @Test func loadingAgainClearsEarlierAndMoreFailures() async {
        let names = Library.lettered(perLetter: 10)
        let server = Server(names: names, shortOnce: [20: 5])
        let window = Library.window(server, cache: await Library.scannedCache(names), pageSize: 20)
        await window.load()
        await window.jump(to: "E").value
        await window.loadEarlier()
        #expect(window.earlierFailure != nil)
        await window.load()
        #expect(window.earlierFailure == nil && window.moreFailure == nil)
        #expect(window.windowStart == 0 && window.atStart)
    }

    /// M2: loading the list again drops a page read still in flight, and the next page can then be read.
    @Test func loadingAgainFreesTheNextRead() async {
        let names = Library.lettered(perLetter: 30)
        let server = Server(names: names)
        let window = Library.window(server, cache: await Library.scannedCache(names), pageSize: 20)
        await window.load()
        await server.hold()
        let more = Task { await window.loadMore() }
        #expect(await eventually { await server.waiting == 1 })
        let again = Task { await window.load() }
        #expect(await eventually { await server.waiting == 2 })
        await server.releaseLast()                             // the new first page answers
        await again.value
        #expect(!window.loadingMore && !window.loadingEarlier, "a stale read can't block the next")
        await server.releaseAll()                              // the old loadMore's late answer
        await more.value
        #expect(window.items.count == 20 && window.windowEnd == 20)
        await window.loadMore()
        #expect(window.items.count == 40 && window.items.last == "B 9")
    }

    /// I1: coming back while the first page was cut off reads it again, and that read is never cancelled by itself.
    @Test func resumeAfterACutOffFirstPageShowsIt() async {
        let names = Library.lettered(perLetter: 30)
        let server = Server(names: names, throwsWhenCancelled: true)
        let window = Library.window(server, cache: await Library.scannedCache(names), pageSize: 20)
        await server.hold()
        let first = Task { await window.load() }
        #expect(await eventually { await server.waiting == 1 })
        window.suspend()
        #expect(window.phase == .idle)
        await server.releaseAll()
        await first.value
        window.resume()
        #expect(await eventually { window.phase != .loading && window.phase != .idle }, "phase \(window.phase)")
        #expect(window.phase == .loaded && window.items.first == "A 0", "phase \(window.phase)")
    }

    // MARK: - Leaving

    @Test func suspendStopsAJumpAndResumeScansAgain() async {
        let names = Library.lettered(perLetter: 30)
        let server = Server(names: names)
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            Library.start(of: rank, in: names)
        }
        let window = Library.window(server, cache: cache, pageSize: 20)
        await window.load()
        #expect(await eventually { cache.starts.count == 27 }, "the first page starts the scan")
        await server.hold()
        let jump = window.jump(to: "M")
        #expect(await eventually { await server.waiting == 1 })
        window.suspend()
        #expect(window.jumping == nil)
        await server.releaseAll()
        await jump.value
        #expect(window.windowStart == 0 && window.items.first == "A 0", "the cut-off jump never lands")
        window.resume()
        await window.jump(to: "M").value
        #expect(window.landing?.id == "M 0")
    }
}

// MARK: - Fakes

private enum Library {
    /// `letters` letters from A, `perLetter` rows each: "A 0", "A 1", …
    static func lettered(perLetter: Int, letters: Int = 26) -> [String] {
        (0..<letters).flatMap { l in
            (0..<perLetter).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(l)))) \($0)" }
        }
    }

    /// A list in the server's order: digits first, then A–Z, then other alphabets, every name unique.
    static func random(count: Int, using rng: inout SeededRandom) -> [String] {
        let starts = ["1", "9", "(", "A", "B", "C", "F", "M", "Q", "T", "Z", "Œ", "Кин", "周", "お"]
        let rows = (0..<count).map { i in "\(starts.randomElement(using: &rng)!)\(i)" }
        return rows.sorted { (LetterIndex.rank($0), $0) < (LetterIndex.rank($1), $1) }
    }

    static func barRank(_ letter: String) -> Int? { LetterIndex.barLetters.firstIndex(of: letter) }

    /// The first offset whose name ranks at or after `rank` (the list's end when none does).
    static func start(of rank: Int, in names: [String]) -> Int {
        names.firstIndex { LetterIndex.rank($0) >= rank } ?? names.count
    }

    @MainActor static func scannedCache(_ names: [String]) async -> LetterPositionCache {
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            start(of: rank, in: names)
        }
        cache.scanAll()
        _ = await eventually { cache.starts.count == 27 }
        return cache
    }

    @MainActor static func window(_ server: Server, cache: LetterPositionCache, pageSize: Int) -> LetterWindow<String> {
        LetterWindow(pageSize: pageSize, articles: [], cache: cache, name: { $0 }, id: { $0 }) { offset in
            try await server.read(offset, pageSize: pageSize)
        }
    }
}

/// A fake paged server: counts reads, can hold them (to answer out of order) and fail chosen offsets.
private actor Server {
    let names: [String]
    let sendsTotal: Bool
    let failing: Set<Int>
    let pageOverride: Int?
    let throwsWhenCancelled: Bool
    private var shortOnce: [Int: Int]
    private(set) var reads: [Int] = []
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    var waiting: Int { held.count }

    init(names: [String], sendsTotal: Bool = true, failing: Set<Int> = [], pageOverride: Int? = nil,
         shortOnce: [Int: Int] = [:], throwsWhenCancelled: Bool = false) {
        self.names = names; self.sendsTotal = sendsTotal; self.failing = failing; self.pageOverride = pageOverride
        self.shortOnce = shortOnce; self.throwsWhenCancelled = throwsWhenCancelled
    }

    func hold() { holding = true }
    func releaseLast() { held.popLast()?.resume() }
    func releaseAll() { holding = false; let all = held; held = []; for c in all { c.resume() } }

    func read(_ offset: Int, pageSize: Int) async throws -> LetterPage<String> {
        reads.append(offset)
        if holding { await withCheckedContinuation { held.append($0) } }
        if throwsWhenCancelled { try Task.checkCancellation() }   // as URLSession does
        if failing.contains(offset) { throw URLError(.notConnectedToInternet) }
        let size = shortOnce.removeValue(forKey: offset) ?? pageOverride ?? pageSize
        let start = min(max(offset, 0), names.count)
        let end = min(names.count, start + size)
        return LetterPage(items: Array(names[start..<end]), next: end, end: end >= names.count,
                          total: sendsTotal ? names.count : nil)
    }
}

private final class SeekLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [Int] = []
    func note(_ rank: Int) { lock.withLock { log.append(rank) } }
    var ranks: [Int] { lock.withLock { log } }
}

private func eventually(_ seconds: Double = 5, _ check: @escaping @MainActor @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await check() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await check()
}
