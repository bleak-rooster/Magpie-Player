import Foundation
import MagpieCore
import Browse
import Testing
@testable import TVCore

/// 300 rows, 30 a letter A to J, in the server's order.
private let tvRows: [String] = (0..<300).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8($0 / 30)))) row \($0 % 30)" }

/// Round 47 A3 (owner, 2026-12-29; D729–D731, supersedes D699): the Apple TV's rail jumps into the whole list, and focus
/// follows; nothing is filtered, no Show all.
private final class Flag: @unchecked Sendable { nonisolated(unsafe) var on = false }

@MainActor
@Suite struct TVLetterJumpTests {
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var starts: [Int] = []
        var all: [Int] { lock.withLock { starts } }
        func note(_ start: Int) { lock.withLock { starts.append(start) } }
        func failFrom(_ start: Int?) { lock.withLock { failing = start } }
        private var failing: Int?
        var failsAt: Int? { lock.withLock { failing } }
    }

    private static func list(_ reads: Reads = Reads(), rows: [String] = tvRows) -> TVLetterList<String> {
        TVLetterList(pageSize: 20, read: { start, size in
            reads.note(start)
            if let f = reads.failsAt, start < f { throw URLError(.timedOut) }
            let end = min(rows.count, start + size)
            return .init(items: Array(rows[min(start, rows.count)..<end]), next: end, end: end >= rows.count, total: rows.count)
        }, seek: { letter in
            let i = (LetterIndex.letters.firstIndex(of: letter) ?? 0) - 1
            return i < 0 ? 0 : min(rows.count, i * 30)
        }, seekPastZ: { rows.count })
    }

    private static func make(_ list: TVLetterList<String>) -> TVLetterJump<String> {
        TVLetterJump(list: list, kind: "songs", articles: [], name: { $0 }, id: { $0 })
    }

    @Test func railHasTwentyEightMarks() {
        #expect(TVLetterRule.marks.count == 28)
        #expect(TVLetterRule.marks.first == "#" && TVLetterRule.marks.last == "~")
        #expect(TVLetterRule.label("~") == "Other alphabets")
        #expect(TVLetterRule.label("#") == "Numbers and symbols")
        #expect(TVLetterRule.label("Q") == "Q")
        #expect(TVLetterRule.loading("~") == "Loading other alphabets…")
        #expect(TVLetterRule.loading("B") == "Loading B…")
    }

    @Test func artistsJumpKeepsTheWholeGrid() {
        let artists = ["13 Ghosts", "Abba", "The Cat", "Cabaret", "Zed", "Иван", "中文"]
        // The whole list stays; the jump answers which artist takes focus (the first of the letter).
        #expect(TVLetterRule.artistFocus("C", in: artists) { $0 } == "The Cat")
        #expect(TVLetterRule.artistFocus("#", in: artists) { $0 } == "13 Ghosts")
        #expect(TVLetterRule.artistFocus("~", in: artists) { $0 } == "Иван")
        #expect(TVLetterRule.artistFocus("Q", in: artists) { $0 } == "Zed", "a letter with nothing goes to the next with items")
        #expect(TVLetterRule.artistFocus("C", in: []) { $0 } == nil)
    }

    @Test func songsJumpOpensAtTheLetter_focusOnFirst() async {
        let reads = Reads()
        let jump = Self.make(Self.list(reads))
        await jump.window.load()
        #expect(jump.window.items.first == "A row 0")
        await jump.pick("E")
        #expect(jump.window.items.first == "E row 0", "the window opens at the letter")
        #expect(jump.focus?.id == "E row 0")
        #expect(jump.window.jumpFailure == nil)
        // The whole list is still the list: later rows read on, earlier ones above.
        #expect(!jump.window.atStart)
    }

    @Test func choosingTheSameLetterTwiceJumpsTwice() async {
        let jump = Self.make(Self.list())
        await jump.window.load()
        await jump.pick("C")
        let first = jump.focus
        await jump.pick("C")
        #expect(jump.focus?.id == "C row 0")
        #expect(jump.focus != first, "a new focus request each time")
    }

    @Test func focusUpReadsTheEarlierPage() async {
        let jump = Self.make(Self.list())
        await jump.window.load()
        await jump.pick("E")
        let before = jump.window.items.count
        #expect(jump.focusMoved(to: "E row 1") == nil, "not on the first row: nothing to read")
        await jump.focusMoved(to: "E row 0")?.value
        #expect(jump.window.items.count == before + 20)
        #expect(jump.window.items.first == "D row 10")
        #expect(jump.focus?.id == "E row 0", "focus stays on the row it was on")
        // Up to the top: every row once, in order.
        while !jump.window.atStart {
            await jump.focusMoved(to: jump.window.items.first)?.value
        }
        #expect(Array(jump.window.items.prefix(300)) == tvRows.prefix(jump.window.items.count).map { $0 })
        #expect(jump.focusMoved(to: jump.window.items.first) == nil, "the top: nothing more to read")
    }

    @Test func aFailedEarlierReadOffersTryAgain_neverASilentStop() async {
        let reads = Reads()
        let jump = Self.make(Self.list(reads))
        await jump.window.load()
        await jump.pick("E")
        reads.failFrom(1000)
        await jump.focusMoved(to: "E row 0")?.value
        #expect(jump.window.earlierFailure != nil)
        #expect(jump.problem == .earlier)
        reads.failFrom(nil)
        await jump.tryAgain(focusedId: "E row 0")
        #expect(jump.window.earlierFailure == nil && jump.problem == nil)
        #expect(jump.window.items.first == "D row 10")
    }

    @Test func aShortEarlierReadReRunsTheFocusedRowsLetter() async {
        // The list shrank under the window: the page above comes back short, and reading it again would too.
        let short = Flag()
        let base = Self.list()
        let list = TVLetterList<String>(pageSize: 20, read: { start, size in
            let page = try await base.page(start)
            if short.on, start < 120 { return .init(items: Array(page.items.prefix(5)), next: start + 5, end: false, total: 300) }
            return page
        }, seek: { try await base.offset(for: $0) }, seekPastZ: { 300 })
        let jump = Self.make(list)
        await jump.window.load()
        await jump.pick("E")
        short.on = true
        await jump.focusMoved(to: "E row 0")?.value
        #expect(jump.problem == .earlier)
        #expect(TVLetterJump<String>.rerunsJump(for: jump.window.earlierFailure!))
        #expect(!TVLetterJump<String>.rerunsJump(for: URLError(.timedOut)))
        #expect(jump.letter(ofFocused: "E row 3") == "E")
        short.on = false
        await jump.tryAgain(focusedId: "E row 3")
        #expect(jump.problem == nil, "the jump ran again and the window started over")
        #expect(jump.focus?.id == "E row 0")
    }

    /// A3 fix round 1 (I1): focus on a row of an early letter (its start inside page 0), the page above comes back short:
    /// Try again ends with no problem, and nothing is left for a dead button.
    @Test func aShortEarlierReadOnAnEarlyLetterEndsWithNoProblem() async {
        // 10 rows a letter, pages of 20: B starts at 10, so after starting over from the top B is inside page 0.
        let rows = (0..<100).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8($0 / 10)))) row \($0 % 10)" }
        let short = Flag()
        let list = TVLetterList<String>(pageSize: 20, read: { start, size in
            let end = min(rows.count, start + size)
            let items = Array(rows[start..<end])
            if short.on, start == 0 { return .init(items: Array(items.prefix(5)), next: 5, end: false, total: rows.count) }
            return .init(items: items, next: end, end: end >= rows.count, total: rows.count)
        }, seek: { letter in min(rows.count, max(0, ((LetterIndex.letters.firstIndex(of: letter) ?? 1) - 1) * 10)) },
        seekPastZ: { rows.count })
        let jump = Self.make(list)
        await jump.window.load()
        await jump.pick("E")
        await jump.pick("B")                     // the window restarts at 10
        short.on = true
        await jump.focusMoved(to: "B row 0")?.value
        #expect(jump.problem == .earlier)
        short.on = false
        await jump.tryAgain(focusedId: "B row 0")
        #expect(jump.problem == nil, "no failure left standing, no dead button")
        #expect(jump.window.earlierFailure == nil)
    }

    @Test func aFailedJumpShowsTryAgainAndRunsItAgain() async {
        let reads = Reads()
        let jump = Self.make(Self.list(reads))
        await jump.window.load()
        reads.failFrom(1000)
        await jump.pick("G")
        #expect(jump.problem == .jump("G"))
        #expect(jump.window.items.first == "A row 0", "the list stays where it was")
        reads.failFrom(nil)
        await jump.tryAgain(focusedId: nil)
        #expect(jump.problem == nil)
        #expect(jump.focus?.id == "G row 0")
    }

    /// Round 47 A4 (A3 re-review m1, D731): the focus request is used up once focus lands in the list, on its row or on
    /// another the listener chose, so a row laid out again later never pulls focus back from the rail. Focus leaving the
    /// list (nil) leaves a request still waiting; a new pick asks again.
    @Test func theFocusRequestIsUsedUpWhenFocusLands() async {
        let jump = Self.make(Self.list())
        await jump.window.load()
        await jump.pick("E")
        #expect(jump.focus?.id == "E row 0")
        jump.focusSettled(on: nil)                   // still on the rail: the row isn't laid out yet
        #expect(jump.focus?.id == "E row 0", "a request not yet met still waits")
        jump.focusSettled(on: "E row 0")             // focus landed on it
        #expect(jump.focus == nil, "used up")
        await jump.pick("E")
        #expect(jump.focus?.id == "E row 0", "the same letter again asks again")
        jump.focusSettled(on: "E row 4")             // the listener moved into the list elsewhere first
        #expect(jump.focus == nil, "never pulled back to the letter's row")
    }

    /// Round 47 A4 (A3 re-review m2, D731): rows read above scroll back to the row that was first only while focus is on
    /// it or nowhere in the list; focus moved on is never yanked away.
    @Test func theScrollBackAfterAnEarlierPageFollowsFocus() {
        #expect(TVLetterJump<String>.keepsInView(anchorId: "E row 0", focusedId: "E row 0"))
        #expect(TVLetterJump<String>.keepsInView(anchorId: "E row 0", focusedId: nil))
        #expect(!TVLetterJump<String>.keepsInView(anchorId: "E row 0", focusedId: "E row 7"))
    }

    @Test func noShowAllAnywhere() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        let files = ["TV/Screens/Library/TVLetterScreens.swift",
                     "Packages/MagpieKit/Sources/TVCore/Browse/TVLetterList.swift",
                     "Packages/MagpieKit/Sources/TVCore/Browse/TVLetterJump.swift"]
        for file in files {
            let text = try String(contentsOf: url.appendingPathComponent(file), encoding: .utf8)
            for banned in ["Show all", "showAll", "Showing", "tv-rail-all", "TVLetterFilter", "LetterFilterCopy"] {
                #expect(!text.contains(banned), "\(file) still has \(banned)")
            }
        }
    }
}
