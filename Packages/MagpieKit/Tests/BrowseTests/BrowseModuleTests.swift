import Foundation
import Testing
import Browse

/// Round 32 T0 (owner, 2026-12-06): the browse rules the TV links on their own, without Search (PD10; D455). The
/// behaviour suites stay in SearchTests (Search re-exports Browse); this pins that Browse stands alone.
@Suite struct BrowseModuleTests {
    @Test func letterIndexWorksWithoutSearch() {
        #expect(LetterIndex.letters.count == 27)
        #expect(LetterIndex.key("The Midnight Cartographers", ignoringArticles: LetterIndex.navidromeArticles) == "M")
    }
}
