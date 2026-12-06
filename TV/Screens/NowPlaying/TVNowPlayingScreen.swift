import SwiftUI

/// Round 32 T1: Now Playing's placeholder (the tab shows only while something is queued). Round 32 T3 owns this file
/// and the folder (plan §5.9, PD15; D472–D477).
struct TVNowPlayingScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        // Round 32 T3 hook: the standard tvOS music layout (art left, title and artist, the transport bar).
        TVPlaceholder(title: model.nowPlaying.player.queue.current?.song.title ?? "Now Playing",
                      line: model.nowPlaying.player.queue.current?.song.artist ?? "",
                      symbol: "music.note")
            .accessibilityIdentifier("tv-now-playing")
    }
}
