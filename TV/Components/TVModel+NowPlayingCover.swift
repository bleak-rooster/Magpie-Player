import SwiftUI

/// Round 33 P1 (owner, 2026-12-08; R2, D504, D505): "The tvOS version should immediately go to Now playing when anything
/// is selected to play." `TVPlay` is the one place music starts from browsing, so it asks here; `TVRootView` shows Now
/// Playing full screen while the ask stands and something is queued. Play Next and Play Later start nothing and ask
/// nothing.
extension TVModel {
    /// Now Playing is shown full screen: asked for, and there is still something to play (a queue that empties under
    /// it closes it).
    var showsNowPlaying: Bool { nowPlayingRequested && nowPlaying.hasQueue }

    /// Music just started: open Now Playing.
    func openNowPlaying() { nowPlayingRequested = true }

    /// Menu on Now Playing (or the queue emptying, or leaving the tabs): back to the page it was opened from.
    func closeNowPlaying() { nowPlayingRequested = false }
}
