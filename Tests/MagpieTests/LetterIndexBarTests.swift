import Search
import SwiftUI
import Testing
@testable import Magpie

/// Round 30 F (owner item 13, 2026-11-30; D424, hardening): a touch on the A–Z bar picks the letter under the finger
/// from the touch's place in the bar's own frame (8 pt of padding, then `minSlot` a letter), with no measured height.
/// Fix round 1 (I1): the old height was measured on that frame before any touch (always 367 pt), so its 0 case wasn't
/// reachable and wasn't the owner's cause (the server's order was, D425); these pin the simpler mapping.
@MainActor @Suite struct LetterIndexBarTests {
    /// The middle of `letter`'s slot, in the bar's frame (padding included), as a drag reports it.
    static func middle(of letter: String) -> CGFloat {
        let i = CGFloat(LetterIndex.barLetters.firstIndex(of: letter) ?? 0)
        return LetterIndexBar.padding + (i + 0.5) * LetterIndexBar.minSlot
    }

    /// Every slot maps to its own letter from the drag's location alone; the bar's frame is exactly its slots.
    @Test func everySlotPicksItsLetter() {
        for letter in LetterIndexBar.letters {
            #expect(LetterIndexBar.letter(atBarY: Self.middle(of: letter)) == letter, "\(letter)")
        }
        #expect(LetterIndexBar.barHeight == LetterIndexBar.minSlot * 28 + 2 * LetterIndexBar.padding)
        #expect(LetterIndexBar.neededHeight == LetterIndexBar.barHeight)
    }

    /// The old mapping (`letter(atY:height:)`) gave "#" for heights 0, −16, NaN and ∞, and the wrong letter for a
    /// stale one; unreachable in practice): the mapping no longer takes a height, so a mid-bar touch on M is M.
    @Test func aMidBarTouchNeverGoesToHash() {
        #expect(LetterIndexBar.letter(atBarY: Self.middle(of: "M")) == "M")
        #expect(LetterIndexBar.letter(atBarY: Self.middle(of: "A")) == "A")
        // Anywhere below "#"'s slot is a letter.
        for y in stride(from: LetterIndexBar.padding + LetterIndexBar.minSlot, to: LetterIndexBar.barHeight, by: 1) {
            #expect(LetterIndexBar.letter(atBarY: y) != "#", "y \(y)")
        }
    }

    /// The ends clamp: above the first slot is "#", below the last is "~" (Round 47: Other alphabets, after Z); a location
    /// that isn't a number picks nothing.
    @Test func endsClamp() {
        #expect(LetterIndexBar.letter(atBarY: -40) == "#")
        #expect(LetterIndexBar.letter(atBarY: 2) == "#")
        #expect(LetterIndexBar.letter(atBarY: LetterIndexBar.barHeight + 40) == "~")
        #expect(LetterIndexBar.letter(atBarY: -.greatestFiniteMagnitude) == "#")
        #expect(LetterIndexBar.letter(atBarY: .nan) == nil)
        #expect(LetterIndexBar.letter(atBarY: .infinity) == nil)
    }

    // MARK: - Round 47 A2 (owner, 2026-12-29; D724)

    /// 28 fixed slots: "#", A to Z, then the globe for names in other alphabets; every slot's middle picks its own mark
    /// and the bar is exactly 28 slots and its padding (D424's mapping, one slot more).
    @Test func twentyEightSlotsMapByFixedSlot() {
        #expect(LetterIndexBar.letters == LetterIndex.barLetters)
        #expect(LetterIndexBar.letters.count == 28 && LetterIndexBar.letters.last == LetterIndex.otherAlphabets)
        for (i, mark) in LetterIndexBar.letters.enumerated() {
            let y = LetterIndexBar.padding + (CGFloat(i) + 0.5) * LetterIndexBar.minSlot
            #expect(LetterIndexBar.letter(atBarY: y) == mark, "\(mark)")
        }
        #expect(LetterIndexBar.letter(atBarY: LetterIndexBar.padding + 27.5 * LetterIndexBar.minSlot) == "~")
        #expect(LetterIndexBar.letter(atBarY: LetterIndexBar.padding + 26.5 * LetterIndexBar.minSlot) == "Z")
        #expect(LetterIndexBar.letter(atBarY: .greatestFiniteMagnitude) == "~")
    }

    /// The globe is read "Other alphabets" (header and bar), "#" "Numbers and symbols"; letters as themselves.
    @Test func otherAlphabetsIsReadAsOtherAlphabets() {
        #expect(LetterSectionHeader.accessibilityLabel("~") == "Other alphabets")
        #expect(LetterSectionHeader.accessibilityLabel("#") == "Numbers and symbols")
        #expect(LetterSectionHeader.accessibilityLabel("Q") == "Q")
        #expect(LetterSectionHeader.label("~") == "Other alphabets")
    }

    /// The bar steps aside one slot sooner (D15): it needs 28 slots' height and its padding.
    @Test func barStepsAsideBelowTwentyEightSlots() {
        let needed = LetterIndexBar.minSlot * 28 + 2 * LetterIndexBar.padding
        #expect(LetterIndexBar.neededHeight == needed)
        #expect(LetterIndexBar.barHeight(slot: LetterIndexBar.minSlot) == needed)
        #expect(LetterIndexBar.barHeight(slot: 20) == 20 * 28 + 2 * LetterIndexBar.padding)
    }
}
