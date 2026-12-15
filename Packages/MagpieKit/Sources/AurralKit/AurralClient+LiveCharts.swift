import Foundation
import MagpieCore

/// Round 40 A1 (owner, 2026-12-15, Q3; D586): Update now on a live chart Aurral keeps (its synced import of a chart).
/// `POST /api/playlists/static-playlists/:id/sync` (Aurral 3.0.1 `staticPlaylists.ts`: the playlist's owner only; a
/// forced re-read of its import source, which replaces its songs with the chart's as the daily sync does). Aurral 3
/// only: 2.13's live charts are chart flows, kept by Magpie (D584). No body, no query; a plain id only (refused unsent
/// otherwise); sent once, only on the owner's tap (the only resend is the one after a 401 a fresh login cured, as every
/// Aurral call). This file is its only send (pinned by `scripts/check-writes.sh`).
public extension AurralClient {
    /// Update now. `notFound`: the playlist is gone (or never the user's: Aurral answers both alike); `aurralChanged`:
    /// a 404 Aurral may have caused by changing under Magpie (`confirmGone`); `http(status: 400)`: Aurral says it
    /// follows nothing (a playlist with no import source); `notPermitted`: the playlist permission is off.
    func syncLiveChart(playlistId: String) async throws {
        let contract = await contract
        guard let path = AurralSpelling.staticPlaylistSync(id: playlistId, contract: contract) else {
            throw AurralError.forbidden("live chart sync \(playlistId.count) chars")
        }
        do {
            _ = try await ok(method: AurralRoute.staticPlaylistSyncMethod, path: path)
        } catch AurralError.notFound {
            try await confirmGone(playlistId, sentWith: contract)   // round 29 A fix round 1: Aurral may have changed
            throw AurralError.notFound
        }
    }
}
