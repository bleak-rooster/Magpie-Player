import Foundation
import HubKit
import TVCore

/// Round 44 T1 (owner, 2026-12-21: "I just migrated to the Magpie login and my aurral doesn't connect (ie Discovered is
/// showing an error) and I can't set my Aurral Playlists library"; D706–D710): what Discover and Playlists say and use
/// in Magpie server mode, worked out here so the screens stay thin and the hosted tests can read it.
enum TVDiscoverHubState: Equatable {
    /// The account answer hasn't come yet (a launch): Discover waits.
    case waiting
    /// The account answer couldn't be read: Discover isn't answering (Try Again reads it again).
    case unreachable
    /// Aurral isn't ready for this user on the server: "Set this up on your Magpie server." (D680).
    case setUpThere
}

extension TVModel {
    /// Discover's state through a Magpie server when Aurral can't be read through it; nil signed in directly, with an
    /// Aurral library, or while Aurral is read through the server.
    var discoverHubState: TVDiscoverHubState? {
        nil
    }

    /// Discover's line when Aurral asks to sign in again.
    var discoverSignInAgainLine: String { TVDiscoverCopy.signInAgain }

    /// Discover's heading when Aurral asks to sign in again before anything was read.
    var discoverSignInAgainTitle: String { TVDiscoverCopy.signInAgainTitle }

    /// Whose playlists are Yours (Playlists' All / Yours).
    var playlistOwnerName: String { session?.credentials.username ?? "" }
}
