import AurralKit
import Foundation
import MagpieCore

/// Round 34 D1 (owner, 2026-12-08): what a read-only TV knows about Aurral's Navidrome playlists beyond Aurral's status
/// and the music server's playlist list, so it tells them apart as the phone does (D204, D360–D362):
/// - `bootstrap`: Aurral's `GET /api/health/bootstrap` as last read this session (its contract decides step 0); nil when
///   not read (a failure is no evidence, never a failed Discover);
/// - `bootstrapIsFresh` (fix round 1, F5): the bootstrap was read in this same pass. Only then does its user decide
///   whether every user's items are listed (exact file names, D361); a bootstrap kept from an earlier read gives only the
///   contract, so a user who stopped being an admin is never matched by an admin's names;
/// - `paths`: each playlist's file path from Navidrome's native list (`nativePlaylists()`, read only; "" for no file); nil
///   when not read or unreadable;
/// - `savedClaims`: D204's claims saved by an earlier read (`[aurralItemId: playlistId]`); nil when none were saved yet;
/// - `savedLeftovers`: D362's old copies saved by an earlier read (`[playlistId: aurralItemId]`);
/// - `navidromeUsername` (fix round 1, F2, F7): who is signed in to the music server: the user's own plain playlists
///   (D182's "the owner's own same-named playlist") and which D75 kept tiles are theirs.
/// Songs and Aurral's jobs (D203 step 3, D251) stay out: the TV never reads them.
public struct TVDiscoverEvidence: Sendable, Equatable {
    public var bootstrap: AurralBootstrap?
    public var bootstrapIsFresh: Bool
    public var paths: [String: String]?
    public var savedClaims: [String: String]?
    public var savedLeftovers: [String: String]
    public var navidromeUsername: String?
    /// Fix round 2 (N1): the user's own plain playlists an earlier read proved (an empty path, owned by the user), reused
    /// while the paths can't be read (the phone's `discoverLeftoversUncounted`).
    public var savedUsersOwnPlain: Set<String>

    public init(bootstrap: AurralBootstrap? = nil, bootstrapIsFresh: Bool = true, paths: [String: String]? = nil,
                savedClaims: [String: String]? = nil, savedLeftovers: [String: String] = [:],
                navidromeUsername: String? = nil, savedUsersOwnPlain: Set<String> = []) {
        self.bootstrap = bootstrap; self.bootstrapIsFresh = bootstrapIsFresh; self.paths = paths
        self.savedClaims = savedClaims; self.savedLeftovers = savedLeftovers; self.navidromeUsername = navidromeUsername
        self.savedUsersOwnPlain = savedUsersOwnPlain
    }

    /// Nothing beyond the status and the playlist list.
    public static let none = TVDiscoverEvidence()

    /// F5: exact file names only from a bootstrap read in this pass that names an admin.
    var exactNames: Bool { bootstrapIsFresh && bootstrap?.user?.isAdmin == true }
}
