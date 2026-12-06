import Foundation
import MagpieCore

#if DEBUG
/// Round 32 T3 (D476): UI tests only (Debug, with `-MagpieTVUITest` and `-MagpieTVUITestQueue`): once signed in to the
/// test's 127.0.0.1 fake, three songs are queued and play, so `NowPlayingUITests` can press the remote's Play/Pause on
/// any tab before browsing (T2) is there to start music. Never in a Release build.
extension TVNowPlayingModel {
    static var seedsUITestQueue: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-MagpieTVUITest") && arguments.contains("-MagpieTVUITestQueue")
    }

    func seedUITestQueue() {
        guard Self.seedsUITestQueue, player.queue.current == nil else { return }
        let songs = (1...3).map {
            Song(id: "uitest-\($0)", title: "Test Song \($0)", artist: "Kestrel", album: "Rooks", duration: 60)
        }
        player.play(songs, startAt: 0)
    }
}
#endif
