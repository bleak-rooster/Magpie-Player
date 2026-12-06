import Foundation
import Testing
@testable import TVCore

/// Round 32 TV security fix round (M1; D454): a page's next offset is overflow-safe; an offset past `Int.max` is the
/// list's end, never a trap.
@Suite struct LetterListOverflowTests {
    @Test func nextOffsetOverflowIsTheEnd() {
        #expect(TVLetterList<String>.after(0, 100) == 100)
        #expect(TVLetterList<String>.after(Int.max - 10, 100) == nil)
        #expect(TVLetterList<String>.after(Int.max, 1) == nil)
    }
}
