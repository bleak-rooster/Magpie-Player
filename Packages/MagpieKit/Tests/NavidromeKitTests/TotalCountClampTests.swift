import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import NavidromeKit

/// Round 32 TV security fix round (M1; D454): a hostile or broken `X-Total-Count` can't hand the A–Z seek or a pager a
/// count that overflows their arithmetic. The total is clamped to `0...50_000_000` (no library is that big); a
/// negative count is 0; a header that isn't a number is no count, as before.
@Suite struct TotalCountClampTests {
    private func total(_ header: String) async throws -> Int? {
        let (client, t) = makeClient()
        t.stub(pathSuffix: "/api/song", body: Data(#"[{"id":"s1","title":"North"}]"#.utf8),
               headers: ["X-Total-Count": header])
        return try await client.songTitle(at: 0).total
    }

    @Test func hugeTotalIsClamped() async throws {
        #expect(try await total(String(Int.max)) == 50_000_000)
        #expect(try await total("50000001") == 50_000_000)
    }

    @Test func negativeTotalIsZero() async throws {
        #expect(try await total("-7") == 0)
    }

    @Test func ordinaryAndUnreadableTotalsAreUnchanged() async throws {
        #expect(try await total("1234") == 1234)
        #expect(try await total("lots") == nil)
    }

    @Test func pagedTotalIsClampedToo() async throws {
        let (client, t) = makeClient()
        t.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": String(Int.max)])
        #expect(try await client.songsPage(start: 0, end: 100).total == 50_000_000)
    }
}
