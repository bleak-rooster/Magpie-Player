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
    /// Discover's state through a Magpie server when Aurral can't be read through it (D707); nil signed in directly,
    /// with an Aurral library, or while Aurral is read through the server (Discover then reads as ever). Aurral is set
    /// up only from the account answer (`useAccount`), so before that answer Discover waits, an answer that couldn't
    /// be read is "isn't answering", and one without Aurral ready says to set it up there (D680), never "Connect
    /// Aurral in Settings › Aurral": Settings has no Aurral form in this mode.
    var discoverHubState: TVDiscoverHubState? {
        guard hubMode != nil, session?.source == .navidrome, !aurral.isThroughHub else { return nil }
        if hubState.services.isEmpty { return hubState.accountUnread ? .unreachable : .waiting }
        return .setUpThere
    }

    /// Discover's line when Aurral asks to sign in again: through the server, its Aurral sign-in is the server's to
    /// fix (D707); directly, Settings › Aurral's.
    var discoverSignInAgainLine: String { aurral.isThroughHub ? TVHubCopy.setUpThere : TVDiscoverCopy.signInAgain }

    /// Discover's heading when Aurral asks to sign in again before anything was read.
    var discoverSignInAgainTitle: String {
        aurral.isThroughHub ? TVDiscoverCopy.notConnectedTitle : TVDiscoverCopy.signInAgainTitle
    }

    /// Settings' Aurral row through the server: the account answer's state, unless the server's Aurral sign-in was
    /// refused since (then not ready: "Set this up on your Magpie server.", as Discover says, D707).
    var hubAurralRowState: HubServiceState? {
        aurral.isThroughHub && aurral.state == .needsSignIn ? .signInRefused : hubState.services[.aurral]
    }

    /// Whose playlists are Yours (Playlists' All / Yours, D708): the music library's own user. Through a Magpie server
    /// that is the account answer's upstream name, as Discover's owner already is (`discover.navidromeUsername`), not
    /// the Magpie username the library session signs in with.
    var playlistOwnerName: String { hubState.saved?.library?.username ?? session?.credentials.username ?? "" }
}
