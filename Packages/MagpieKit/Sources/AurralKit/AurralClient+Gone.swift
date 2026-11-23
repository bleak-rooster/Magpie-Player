import Foundation
import MagpieCore

/// Round 29 A fix round 1 (owner, 2026-11-23; task I2, security M1, task M3; D354): when in doubt, don't forget.
/// A renamed route (a shared/static playlist's delete, a chart flow's songs out or in) that answers 404 may mean the item
/// is gone, or that Aurral changed under Magpie (2.13 upgraded to 3 mid-session, so 2.13's spelling no longer exists).
/// Before a 404 is read as "gone", the bootstrap is read once more (which the session notes, so a retry sends the
/// right spelling): only when it names the same contract Magpie sent with, and a fresh status doesn't list the item,
/// is it gone. Otherwise `AurralError.aurralChanged`, retryable, and nothing is forgotten. Reads only.
extension AurralClient {
    func confirmGone(_ id: String, sentWith contract: AurralContract) async throws {
        guard contract != .none else { throw AurralError.aurralChanged }
        let fresh: AurralBootstrap
        let status: AurralStatus
        do {
            fresh = try await bootstrap()
            guard fresh.capabilities.contract == contract else { throw AurralError.aurralChanged }
            status = try AurralStatus.decode(try await ok(method: "GET", path: "api/playlists/status"))
        } catch {
            throw Self.unsure(error)
        }
        guard !(status.flows + status.sharedPlaylists).contains(where: { $0.id == id }) else { throw AurralError.aurralChanged }
    }

    /// Fix round 2 (R1): a re-read that failed proves nothing: `aurralChanged`, whatever went wrong (a 404, a server
    /// error, no answer), so the caller never reads it as "gone". Only a lost or refused sign-in keeps its own error.
    static func unsure(_ error: Error) -> Error {
        switch error as? AurralError {
        case .unauthorized?, .signInNeeded?, .badLogin?, .notPermitted?: error
        default: AurralError.aurralChanged
        }
    }
}
