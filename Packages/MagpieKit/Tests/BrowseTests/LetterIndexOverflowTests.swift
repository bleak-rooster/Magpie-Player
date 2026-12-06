import Foundation
import Testing
@testable import Browse

/// Round 32 TV security fix round (M1; D454): a huge total (a hostile `X-Total-Count`) and a list whose every name
/// sorts before the letter can't overflow the seek's look-ahead (`lo + lookahead`): the seek ends without trapping.
@Suite struct LetterIndexOverflowTests {
    @Test func hugeTotalWithAConstantNameDoesNotTrap() async throws {
        let offset = try await LetterIndex.seek("Z", total: Int.max) { _ in "Abba" }
        #expect(offset >= 0)
        let past = try await LetterIndex.seekPastZ(total: Int.max) { _ in "Abba" }
        #expect(past >= 0)
    }
}
