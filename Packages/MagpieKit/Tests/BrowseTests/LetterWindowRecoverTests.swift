import Foundation
import Testing
@testable import Browse

/// Round 47 A2 (controller ruling, 2026-12-29): a read before the window that comes back short (`LetterWindow.ShortRead`:
/// the list shrank under the window) can't be fixed by reading the same range again, and jumping to the top row's letter
/// lands on the old window's own row with no read (its kept start is the window's start). `recover(at:)` finds the
/// letter's start again and restarts the window there with a read, so the listener is never left stuck above the first
/// row with a Try again that does nothing.
@MainActor @Suite struct LetterWindowRecoverTests {
    /// A to Z, ten rows each ("A 0" … "Z 9"), then the list shrinks to "A 0" and E's ten rows.
    @Test func aShortEarlierReadRecoversByFindingTheLetterAgain() async {
        let names = (0..<26).flatMap { l in (0..<10).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(l)))) \($0)" } }
        let server = ShrinkingServer(names: names)
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            await server.start(of: rank)
        }
        cache.scanAll()
        #expect(await poll { cache.starts.count == 27 })
        let window = LetterWindow<String>(pageSize: 20, articles: [], cache: cache, name: { $0 }, id: { $0 }) { offset in
            try await server.read(offset, pageSize: 20)
        }
        await window.load()
        await window.jump(to: "E").value
        #expect(window.windowStart == 40 && window.items.first == "E 0")

        await server.shrink(to: ["A 0"] + (0..<10).map { "E \($0)" })
        await window.loadEarlier()
        #expect(window.earlierFailure is LetterWindow<String>.ShortRead)
        await window.loadEarlier()                              // Try again as a plain read: no progress
        #expect(window.earlierFailure is LetterWindow<String>.ShortRead && window.windowStart == 40)
        await window.jump(to: "E").value                        // the kept start is the window's own first row
        #expect(window.earlierFailure != nil && window.windowStart == 40, "a plain jump stays stuck")

        let reads = await server.reads.count
        await window.recover(at: "E").value
        #expect(await server.reads.count > reads, "recovering reads the list again")
        #expect(window.earlierFailure == nil && window.jumpFailure == nil)
        #expect(window.windowStart == 1 && window.items.first == "E 0" && window.landing?.id == "E 0")
        #expect(window.windowStart + window.items.count == window.windowEnd, "contiguous")
        await window.loadEarlier()
        #expect(window.atStart && window.items == ["A 0"] + (0..<10).map { "E \($0)" })
    }

    /// Recovering when the letter is gone from the shrunk list still restarts the window (at the end, on its last row).
    @Test func recoveringALetterThatWentLandsOnTheEnd() async {
        let names = (0..<26).flatMap { l in (0..<10).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(l)))) \($0)" } }
        let server = ShrinkingServer(names: names)
        let cache = LetterPositionCache(key: .init(kind: "t", account: "a", scope: "", total: names.count)) { rank in
            await server.start(of: rank)
        }
        let window = LetterWindow<String>(pageSize: 20, articles: [], cache: cache, name: { $0 }, id: { $0 }) { offset in
            try await server.read(offset, pageSize: 20)
        }
        await window.load()
        await window.jump(to: "M").value
        await server.shrink(to: Array(names.prefix(30)))      // A, B, C only
        await window.loadEarlier()
        #expect(window.earlierFailure is LetterWindow<String>.ShortRead)
        await window.recover(at: "M").value
        #expect(window.earlierFailure == nil && window.jumpFailure == nil)
        #expect(window.items.last == "C 9" && window.landing?.id == "C 9" && window.atEnd)
        #expect(window.windowStart + window.items.count == window.windowEnd)
    }
}

/// A paged server whose list can shrink between reads.
private actor ShrinkingServer {
    private var names: [String]
    private(set) var reads: [Int] = []

    init(names: [String]) { self.names = names }

    func shrink(to list: [String]) { names = list }

    func start(of rank: Int) -> Int { names.firstIndex { LetterIndex.rank($0) >= rank } ?? names.count }

    func read(_ offset: Int, pageSize: Int) -> LetterPage<String> {
        reads.append(offset)
        let start = min(max(offset, 0), names.count)
        let end = min(names.count, start + pageSize)
        return LetterPage(items: Array(names[start..<end]), next: end, end: end >= names.count, total: names.count)
    }
}

private func poll(_ seconds: Double = 5, _ check: @escaping @MainActor @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await check() { return true }
        await Task.yield()
    }
    return await check()
}
