import Search
import SwiftUI
import Testing
@testable import Magpie

/// Round 32 I1 (owner, 2026-12-06; §6): on a tall regular-width window the A–Z bar's fixed slots grow with the list's
/// height, so the letters are easier to read and hit on an iPad; every iPhone (a compact width) keeps D424's 13 pt
/// slots exactly, and the touch mapping stays a fixed-slot one (D424) at whatever slot the window gives.
extension LetterIndexBarTests {
    @Test func slotsScaleAtIPadHeight() {
        // Every phone, and every compact iPad window, keeps 13 pt slots, however tall.
        for (width, height) in [(375.0, 600.0), (402, 700), (440, 860), (507, 1100), (678, 1300)] {
            #expect(LetterIndexBar.slot(width: width, height: height) == LetterIndexBar.minSlot, "\(width) × \(height)")
        }
        // A regular-width window: bigger slots on a taller list, never more than the cap, never less than 13.
        // Round 47 A2 (D724): 28 slots under the same 45% rule, so a 900 pt list now keeps 13 pt ((405 − 16) / 28 is
        // 13.9) and the slots start to grow from about 920 pt.
        #expect(LetterIndexBar.slot(width: 1376, height: 900) == LetterIndexBar.minSlot)
        let landscape = LetterIndexBar.slot(width: 1376, height: 1000)
        let portrait = LetterIndexBar.slot(width: 1032, height: 1240)
        #expect(landscape > LetterIndexBar.minSlot)
        #expect(portrait > landscape)
        #expect(portrait <= LetterIndexBar.maxSlot)
        #expect(LetterIndexBar.slot(width: 1210, height: 500) == LetterIndexBar.minSlot, "a short regular window")
        #expect(LetterIndexBar.slot(width: 1210, height: 10_000) == LetterIndexBar.maxSlot)
        #expect(LetterIndexBar.slot(width: .nan, height: .infinity) == LetterIndexBar.minSlot)
        // The bar still fits within the list at the slot it gets.
        #expect(LetterIndexBar.barHeight(slot: portrait) <= 1240)
        // Fixed-slot mapping at the bigger slot: every slot's middle picks its own letter.
        for (i, letter) in LetterIndexBar.letters.enumerated() {
            let y = LetterIndexBar.padding + (CGFloat(i) + 0.5) * portrait
            #expect(LetterIndexBar.letter(atBarY: y, slot: portrait) == letter, "\(letter)")
        }
        #expect(LetterIndexBar.letter(atBarY: .nan, slot: portrait) == nil)
        // At 13 pt the mapping is D424's, unchanged.
        #expect(LetterIndexBar.barHeight(slot: LetterIndexBar.minSlot) == LetterIndexBar.barHeight)
        #expect(LetterIndexBar.letter(atBarY: Self.middle(of: "M"), slot: LetterIndexBar.minSlot) == "M")
    }

    /// Round 47 A2 fix round 1 (M8): on a tall iPad window, the globe ("Other alphabets") is the bar's last slot, under Z,
    /// at the bigger slot the window gives; below the bar clamps to it.
    @Test func theGlobeIsTheLastSlotAtIPadSize() {
        let slot = LetterIndexBar.slot(width: 1032, height: 1240)
        #expect(slot > LetterIndexBar.minSlot)
        #expect(LetterIndexBar.letters.last == LetterIndex.otherAlphabets && LetterIndexBar.letters.count == 28)
        #expect(LetterIndexBar.letter(atBarY: LetterIndexBar.padding + 27.5 * slot, slot: slot) == "~")
        #expect(LetterIndexBar.letter(atBarY: LetterIndexBar.padding + 26.5 * slot, slot: slot) == "Z")
        #expect(LetterIndexBar.letter(atBarY: LetterIndexBar.barHeight(slot: slot) + 50, slot: slot) == "~")
        #expect(LetterIndexBar.spoken(LetterIndexBar.letters[27]) == "Other alphabets")
    }
}
