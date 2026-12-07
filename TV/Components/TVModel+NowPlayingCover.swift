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

    /// Play Next or Play Later: an ask left from a queue that has since run out goes, so adding songs never opens Now
    /// Playing.
    func addingStartsNothing() {
        if !showsNowPlaying { nowPlayingRequested = false }
    }
}

extension View {
    /// Round 33 P1 (D504, D505): Now Playing over the tabs, full screen, while `showsNowPlaying`. Menu closes it (the
    /// system's way for a full-screen presentation) and focus goes back to what started the music. N1's
    /// `TVNowPlayingScreen` is shown as it is (no arguments), on black: a full-screen cover is see-through on tvOS, and
    /// the page that started the music must not show through it.
    func tvNowPlayingCover(_ model: TVModel) -> some View {
        fullScreenCover(isPresented: Binding(get: { model.showsNowPlaying },
                                             set: { if !$0 { model.closeNowPlaying() } })) {
            ZStack {
                Color.black.ignoresSafeArea().accessibilityHidden(true)
                TVNowPlayingScreen()
            }
            .environment(model)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tv-now-playing-full-screen")
        }
        .onChange(of: model.nowPlaying.hasQueue) { _, queued in
            if !queued { model.closeNowPlaying() }
        }
        .onDisappear { model.closeNowPlaying() }   // signed out: nothing is waiting to open at the next sign-in
    }
}
