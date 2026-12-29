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
}
