import Foundation
import MagpieCore
import Search
import Testing
@testable import Magpie

/// P2: the index bar's touch mapping and the artists' order. Round 47 A2 (D725): the paged list these tests drove
/// (`PagedLetterList`) is gone; the window a letter jumps into (`LetterWindow`) is tested in the package
/// (`LetterWindowTests`, `LetterWindowRecoverTests`) and on the real screens (`LetterJumpRound47AppTests`).
@MainActor @Suite struct LetterIndexAppTests {
    /// 100 titles per letter a…j, in the server's order.
    static let titles = (0..<1_000).map { i in "\(Character(UnicodeScalar(UInt8(ascii: "a") + UInt8(i / 100)))) \(i)" }

    /// Round 30 F (D424): in the bar's own frame, 8 pt of padding then 13 pt a mark; no measured height. Round 47 A2
    /// (D724): the globe after Z is the last slot.
    @Test func barMapsTouchToLetters() {
        #expect(LetterIndexBar.letter(atBarY: 0) == "#")
        #expect(LetterIndexBar.letter(atBarY: 8 + 1.5 * 13) == "A")
        #expect(LetterIndexBar.letter(atBarY: 8 + 26.5 * 13) == "Z")
        #expect(LetterIndexBar.letter(atBarY: 8 + 27.5 * 13) == "~")
        #expect(LetterIndexBar.letter(atBarY: -40) == "#")
        #expect(LetterIndexBar.letter(atBarY: 900) == "~")
        #expect(LetterIndexBar.letter(atBarY: .nan) == nil)
        #expect(LetterIndexBar.letter(atBarY: .greatestFiniteMagnitude) == "~")
    }

    @Test func artistsSortAsNavidromeDoes() {
        let artists = ["The Midnight Cartographers", "Static Choir", "Aurora Field", "Éléonore Brûlé", "坂本光"]
            .enumerated().map { Artist(id: "\($0.offset)", name: $0.element, albumCount: 1) }
        #expect(ArtistsListView.sorted(artists).map(\.name)
                == ["Aurora Field", "Éléonore Brûlé", "The Midnight Cartographers", "Static Choir", "坂本光"])
    }

    /// Round 47 A2 (D724, D726): the jump's words, verbatim from the plan.
    @Test func jumpCopy() {
        #expect(LetterJumpCopy.loading("B") == "Loading B…")
        #expect(LetterJumpCopy.loading("#") == "Loading numbers and symbols…")
        #expect(LetterJumpCopy.loading("~") == "Loading other alphabets…")
        #expect(LetterIndexBar.spoken("~") == "Other alphabets")
        #expect(LetterIndexBar.spoken("#") == "Numbers and symbols")
        #expect(LetterIndexBar.spoken("K") == "K")
        #expect(LetterIndexBar.otherAlphabetsSymbol == "globe")
    }

    // MARK: - Try again at the window's top (controller ruling, round 47)

    /// A paged list whose names can change between reads, and whose reads at chosen offsets can fail.
    final class ShrinkingList: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String]
        private var failing: Set<Int> = []
        private(set) var reads: [Int] = []
        init(_ names: [String]) { self.names = names }
        func shrink(to list: [String]) { lock.withLock { names = list } }
        func fail(_ offsets: Set<Int>) { lock.withLock { failing = offsets } }
        func start(of rank: Int) -> Int {
            lock.withLock { names.firstIndex { LetterIndex.rank($0) >= rank } ?? names.count }
        }
        func read(_ offset: Int, _ size: Int) throws -> LetterPage<String> {
            try lock.withLock {
                reads.append(offset)
                if failing.contains(offset) { throw URLError(.notConnectedToInternet) }
                let end = min(names.count, max(offset, 0) + size)
                return LetterPage(items: Array(names[min(max(offset, 0), names.count)..<end]), next: end,
                                  end: end >= names.count, total: names.count)
            }
        }
    }

    private func window(_ list: ShrinkingList) -> LetterWindow<String> {
        let cache = LetterPositionCache(key: .init(kind: "t-\(UUID().uuidString)", account: "a", scope: "", total: nil)) { rank in
            list.start(of: rank)
        }
        return LetterWindow(pageSize: 20, articles: [], cache: cache, name: { $0 }, id: { $0 }) { try list.read($0, 20) }
    }

    /// The window's top read came back short (the list shrank under it): Try again finds the first row's letter afresh and
    /// opens the window there, so the error goes and the listener can scroll up again, never stuck on a Try again that
    /// reads the same short range.
    @Test func earlierTryAgainAfterAShortReadStartsTheWindowAgain() async {
        let names = (0..<26).flatMap { l in (0..<10).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(l)))) \($0)" } }
        let list = ShrinkingList(names)
        let window = window(list)
        await window.load()
        await window.jump(to: "E").value
        #expect(window.windowStart == 40)
        list.shrink(to: ["A 0"] + (0..<10).map { "E \($0)" })
        await window.loadEarlier()
        #expect(window.earlierFailure is LetterWindow<String>.ShortRead)
        window.retryEarlier(letterOf: { $0 })
        #expect(await eventually(5) { window.earlierFailure == nil && window.jumping == nil && window.windowStart == 1 })
        #expect(window.items.first == "E 0" && window.landing?.id == "E 0")
    }

    /// Any other failure at the top: Try again reads the same page again (it can work now).
    @Test func earlierTryAgainAfterAFailedReadReadsAgain() async {
        let names = (0..<26).flatMap { l in (0..<10).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(l)))) \($0)" } }
        let list = ShrinkingList(names)
        let window = window(list)
        await window.load()
        await window.jump(to: "E").value
        list.fail([20])
        await window.loadEarlier()
        #expect(window.earlierFailure is URLError)
        #expect(BrowseErrorCopy.message(for: window.earlierFailure ?? URLError(.unknown)) == "Your music server isn't answering right now.")
        list.fail([])
        window.retryEarlier(letterOf: { $0 })
        #expect(await eventually(5) { window.earlierFailure == nil && window.windowStart == 20 })
        #expect(window.items.first == "C 0" && !window.atStart)
    }
}
