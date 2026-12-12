import Foundation
import NavidromeKit
import Testing

/// Round 37 A (owner, 2026-12-13: "even deleted playlists are visible but show an error when clicked", D573): the music
/// server's "not found" (Subsonic error 70, what Navidrome answers for a playlist deleted elsewhere) is told apart from
/// every other failure, so a page says the playlist is gone instead of "Something went wrong".
@Suite struct GoneTests {
    @Test func notFoundIsGone() {
        #expect(NavidromeError.isGone(NavidromeError.api(code: 70, message: "playlist not found")))
    }

    @Test func otherFailuresAreNotGone() {
        #expect(!NavidromeError.isGone(NavidromeError.api(code: 50, message: "not authorised")))
        #expect(!NavidromeError.isGone(NavidromeError.http(status: 404)), "a proxy's 404 isn't the server saying so")
        #expect(!NavidromeError.isGone(NavidromeError.noReachableServer))
        #expect(!NavidromeError.isGone(URLError(.timedOut)))
        #expect(!NavidromeError.isGone(CancellationError()))
    }
}
