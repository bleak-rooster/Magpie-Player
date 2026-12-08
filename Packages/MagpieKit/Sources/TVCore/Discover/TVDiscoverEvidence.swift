import AurralKit
import Foundation
import MagpieCore

/// Round 34 D1 (owner, 2026-12-08): what a read-only TV knows about Aurral's Navidrome playlists beyond Aurral's status
/// and the music server's playlist list, so it tells them apart as the phone does (D204, D360–D362):
/// - `bootstrap`: Aurral's `GET /api/health/bootstrap` as last read this session (its contract decides step 0, its user
///   whether every user's items are listed); nil when not read (a failure is no evidence, never a failed Discover);
/// - `paths`: each playlist's file path from Navidrome's native list (`nativePlaylists()`, read only; "" for no file); nil
///   when not read or unreadable;
/// - `savedClaims`: D204's claims saved by an earlier read (`[aurralItemId: playlistId]`); nil when none were saved yet;
/// - `savedLeftovers`: D362's old copies saved by an earlier read (`[playlistId: aurralItemId]`).
/// Songs and Aurral's jobs (D203 step 3, D251) stay out: the TV never reads them.
public struct TVDiscoverEvidence: Sendable, Equatable {
    public var bootstrap: AurralBootstrap?
    public var paths: [String: String]?
    public var savedClaims: [String: String]?
    public var savedLeftovers: [String: String]

    public init(bootstrap: AurralBootstrap? = nil, paths: [String: String]? = nil, savedClaims: [String: String]? = nil,
                savedLeftovers: [String: String] = [:]) {
        self.bootstrap = bootstrap; self.paths = paths; self.savedClaims = savedClaims; self.savedLeftovers = savedLeftovers
    }

    /// Nothing beyond the status and the playlist list.
    public static let none = TVDiscoverEvidence()
}
