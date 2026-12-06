import Foundation
import NavidromeKit
import Observation
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV's browsing state (Home, Playlists, Library, Search, Finds). A stub here;
/// Round 32 T2 owns this file and fills it in (plan §5.4–§5.8, PD14, PD16; D465–D471).
@MainActor @Observable
final class TVLibraryModel {
    /// The signed-in library's client; nil when signed out. Set by `TVModel` on sign-in, sign-out and launch.
    private(set) var client: NavidromeClient?
    /// Where the library comes from (Navidrome, or Aurral 3's `/rest`; Finds are hidden in Aurral only, D387).
    private(set) var source: TVLibrarySource?

    // Round 32 T2 hook: browsing state (home sections, playlists, artists, albums, songs, genres, favourites, finds).

    func sessionChanged(client: NavidromeClient?, source: TVLibrarySource?) {
        self.client = client
        self.source = source
        // Round 32 T2 hook: reset and reload what was read for the previous session.
    }
}
