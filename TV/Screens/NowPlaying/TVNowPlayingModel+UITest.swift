import Foundation
import MagpieCore

#if DEBUG
/// Round 32 T3 (D476): UI tests only (Debug, with `-MagpieTVUITest` and `-MagpieTVUITestQueue`): once signed in to the
/// test's 127.0.0.1 fake, three songs are queued and play, so `NowPlayingUITests` can press the remote's Play/Pause on
/// any tab before browsing (T2) is there to start music. Never in a Release build.
/// Round 33 N1 (D512): the songs carry a cover (the fake draws one), and their lyrics come from memory here, not the
/// fake: song 1 synced (a line every 2 s), song 2 unsynced, song 3 none.
extension TVNowPlayingModel {
    static var seedsUITestQueue: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-MagpieTVUITest") && arguments.contains("-MagpieTVUITestQueue")
    }

    func seedUITestQueue() {
        guard Self.seedsUITestQueue, player.queue.current == nil else { return }
        let songs = (1...3).map {
            Song(id: "uitest-\($0)", title: "Test Song \($0)", artist: "Kestrel", album: "Rooks", duration: 60,
                 coverArtId: "uitest-cover")
        }
        lyrics.fetch = { id in Self.uiTestLyrics[id] }
        player.play(songs, startAt: 0)
    }

    private static let uiTestLyrics: [String: Lyrics] = [
        "uitest-1": Lyrics(synced: true, lines: [
            "Morning comes in over the water", "The rooks are calling from the trees", "", "Kestrel hangs above the field",
            "Holding still against the breeze", "We walked out before the sunrise", "Counting every gate we passed",
            "", "Home again before the evening", "Home again, home at last", "Morning comes in over the water",
            "The rooks are calling from the trees", "Kestrel hangs above the field", "Holding still against the breeze",
        ].enumerated().map { LyricLine(start: Double($0.offset) * 2, text: $0.element) }),
        "uitest-2": Lyrics(synced: false, lines: [
            "Under the long grey sky", "We followed the river down", "", "Every bend a little wider",
            "Every field a softer brown",
        ].map { LyricLine(text: $0) }),
    ]
}
#endif
