import Search
import SwiftUI
import Testing
@testable import Magpie

/// Round 30 F (owner item 13, 2026-11-30): a touch on the A–Z bar picks the letter under the finger, whatever the bar
/// has measured so far (D424). The bar's slots are fixed (8 pt of padding, then `minSlot` a letter), so the letter comes
/// from the touch's place in the bar's own frame, the frame the drag reports in, never from a height measured
/// separately (one not measured yet read 0, and sent every touch to "#").
@MainActor @Suite struct LetterIndexBarTests {
    /// The middle of `letter`'s slot, in the bar's frame (padding included), as a drag reports it.
    static func middle(of letter: String) -> CGFloat {
        let i = CGFloat(LetterIndexBar.letters.firstIndex(of: letter) ?? 0)
        return LetterIndexBar.padding + (i + 0.5) * LetterIndexBar.minSlot
    }

    /// Every slot maps to its own letter from the drag's location alone; the bar's frame is exactly its slots.
    @Test func everySlotPicksItsLetter() {
        for letter in LetterIndexBar.letters {
            #expect(LetterIndexBar.letter(atBarY: Self.middle(of: letter)) == letter, "\(letter)")
        }
        #expect(LetterIndexBar.barHeight == LetterIndexBar.minSlot * 27 + 2 * LetterIndexBar.padding)
        #expect(LetterIndexBar.neededHeight == LetterIndexBar.barHeight)
    }

    /// The owner's bug (RED: `letter(atY:height:)` gave "#" for heights 0, −16, NaN and ∞, and the wrong letter for a
    /// stale one): the mapping no longer takes a height at all, so a mid-bar touch on M is M from the first touch.
    @Test func aMidBarTouchNeverGoesToHash() {
        #expect(LetterIndexBar.letter(atBarY: Self.middle(of: "M")) == "M")
        #expect(LetterIndexBar.letter(atBarY: Self.middle(of: "A")) == "A")
        // Anywhere below "#"'s slot is a letter.
        for y in stride(from: LetterIndexBar.padding + LetterIndexBar.minSlot, to: LetterIndexBar.barHeight, by: 1) {
            #expect(LetterIndexBar.letter(atBarY: y) != "#", "y \(y)")
        }
    }

    /// The ends clamp: above the first slot is "#", below the last is "Z"; a location that isn't a number picks nothing.
    @Test func endsClamp() {
        #expect(LetterIndexBar.letter(atBarY: -40) == "#")
        #expect(LetterIndexBar.letter(atBarY: 2) == "#")
        #expect(LetterIndexBar.letter(atBarY: LetterIndexBar.barHeight + 40) == "Z")
        #expect(LetterIndexBar.letter(atBarY: -.greatestFiniteMagnitude) == "#")
        #expect(LetterIndexBar.letter(atBarY: .nan) == nil)
        #expect(LetterIndexBar.letter(atBarY: .infinity) == nil)
    }
}
