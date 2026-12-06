import Foundation
import MagpieCore

/// Round 32 T2 (owner, 2026-12-06): Playlists' All / Yours on the TV (plan §5.5; D467), as the phone's (D179). All is
/// every playlist the account sees, flows included as the server names them (Q5: flows are ordinary playlists);
/// Yours is the ones this user owns.
public enum TVPlaylistShow: String, CaseIterable, Hashable, Sendable {
    case all, yours

    /// The phone's stored value (`magpie.playlistShow.<scope>`); anything else reads as All.
    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .all
    }

    public var title: String {
        switch self {
        case .all: "All"
        case .yours: "Yours"
        }
    }

    /// Owned by `username`, compared case-insensitively as Navidrome signs in. A playlist without an owner isn't Yours.
    public func filter(_ playlists: [Playlist], username: String) -> [Playlist] {
        switch self {
        case .all: playlists
        case .yours: playlists.filter { $0.owner?.caseInsensitiveCompare(username) == .orderedSame }
        }
    }
}
