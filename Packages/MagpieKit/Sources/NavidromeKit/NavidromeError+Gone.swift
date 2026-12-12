import Foundation

/// Round 37 A (owner, 2026-12-13: "In the home screen, even deleted playlists are visible but show an error when
/// clicked", D573): the music server said what was asked for isn't there (Subsonic error 70, "the requested data was
/// not found": what Navidrome answers for a playlist deleted elsewhere). Only that answer: a proxy's 404, a timeout or a
/// refusal is not the server saying so, and never drops anything.
extension NavidromeError {
    public static let notFoundCode = 70

    public static func isGone(_ error: Error) -> Bool {
        if case .api(let code, _)? = error as? NavidromeError { return code == notFoundCode }
        return false
    }
}
