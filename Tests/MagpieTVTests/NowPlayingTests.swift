import Foundation
import MagpieCore
import Playback
import Testing
import TVCore
import UIKit
@testable import Magpie

/// Round 32 T3 (owner, 2026-12-06): the TV's Now Playing model and the remote's Play/Pause (plan §5.9; D472–D476).
/// A recording engine stands in for AVFoundation; nothing is streamed and nothing reaches the system's Now Playing.

/// Records what the player asks of the engine.
@MainActor
private final class RecordingEngine: PlaybackEngine {
    let events: AsyncStream<EngineEvent>
    private let continuation: AsyncStream<EngineEvent>.Continuation
    private(set) var items: [UUID] = []
    private(set) var plays = 0
    private(set) var pauses = 0
    private(set) var seeks: [TimeInterval] = []

    init() { (events, continuation) = AsyncStream<EngineEvent>.makeStream() }

    func setItems(_ urls: [(UUID, URL)], startAt: Int) { items = urls.map(\.0) }
    func play() { plays += 1 }
    func pause() { pauses += 1 }
    func seek(to t: TimeInterval) { seeks.append(t) }
    func next() {}
}

private struct CountingScrobbler: Scrobbler {
    func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {}
}

@MainActor
@Suite struct TVNowPlayingTests {
    private func song(_ id: String, library: Int? = 1) -> Song {
        Song(id: id, title: "Song \(id)", artist: "Kestrel", album: "Rooks", duration: 200, libraryId: library)
    }

    private func model(_ engine: RecordingEngine) -> TVNowPlayingModel {
        TVNowPlayingModel(quality: .original, engine: engine, publishesToSystem: false)
    }

    /// Plan §5.9: Play/Pause toggles what is playing, from anywhere; with nothing queued it does nothing; it never
    /// starts the focused item. The remote's press is taken by the window before any focused tile or row sees it.
    @Test func playPauseNeverStartsTheFocusedItem() throws {
        let engine = RecordingEngine()
        let np = model(engine)
        // Nothing queued: nothing happens (a focused tile is not started).
        np.playPausePressed()
        #expect(np.player.queue.current == nil)
        #expect(!np.player.isPlaying)
        #expect(engine.plays == 0)
        #expect(!np.hasQueue)

        np.player.play([song("a"), song("b")], startAt: 0)
        let playing = try #require(np.player.queue.current)
        #expect(np.player.isPlaying)
        np.playPausePressed()
        #expect(!np.player.isPlaying)
        #expect(engine.pauses == 1)
        np.playPausePressed()
        #expect(np.player.isPlaying)
        #expect(np.player.queue.current?.id == playing.id)   // the same song, not another one
        #expect(np.player.queue.upcoming.map(\.song.id) == ["b"])

        // The window takes the remote's Play/Pause press (and only it), so a focused button never receives it.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        var pressed = 0
        TVPlayPauseRemote.install(on: window) { pressed += 1 }
        TVPlayPauseRemote.install(on: window) { pressed += 1 }   // once per window
        let taken = (window.gestureRecognizers ?? []).compactMap { $0 as? TVPlayPauseRemote }
        #expect(taken.count == 1)
        let recogniser = try #require(taken.first)
        #expect(recogniser.allowedPressTypes == [NSNumber(value: UIPress.PressType.playPause.rawValue)])
        #expect(recogniser.allowedTouchTypes.isEmpty)
        #expect(recogniser.cancelsTouchesInView)
        recogniser.fire()
        #expect(pressed == 1)
    }

    /// Plan §5.9: a song from Finds says "Find · not counted"; T4's counting reads the same rule (`isFind`).
    @Test func findShowsNotCounted() {
        let engine = RecordingEngine()
        let np = model(engine)
        np.findsLibraryId = 7
        np.player.play([song("f", library: 7), song("m", library: 1)], startAt: 0)
        #expect(np.currentIsFind)
        #expect(np.findLine == "Find \u{00B7} not counted")
        #expect(np.isFind(song("f", library: 7)))
        np.player.next()
        #expect(np.player.queue.current?.song.id == "m")
        #expect(!np.currentIsFind)
        #expect(np.findLine == nil)
        // No Finds library known: nothing is marked.
        np.findsLibraryId = nil
        #expect(!np.isFind(song("f", library: 7)))
    }

    /// Plan §5.9: Select on a song in Up Next plays it (no reordering).
    @Test func upNextSelectPlaysThatSong() throws {
        let engine = RecordingEngine()
        let np = model(engine)
        np.player.play([song("a"), song("b"), song("c"), song("d")], startAt: 0)
        #expect(np.upNext.map(\.song.id) == ["b", "c", "d"])
        let c = try #require(np.upNext.first { $0.song.id == "c" })
        np.playFromUpNext(c.id)
        #expect(np.player.queue.current?.id == c.id)
        #expect(np.player.isPlaying)
        #expect(np.upNext.map(\.song.id) == ["d"])   // the order stays; b counts as played
        np.playFromUpNext(UUID())   // not upcoming: nothing changes
        #expect(np.player.queue.current?.id == c.id)
    }

    /// The scrub on the screen seeks the player once, where the marker was; T4's scrobbler goes in through `init`.
    @Test func scrubCommitsOneSeekAndTheScrobblerIsInjected() {
        let engine = RecordingEngine()
        let np = TVNowPlayingModel(quality: .original, engine: engine, scrobbler: CountingScrobbler(),
                                   publishesToSystem: false)
        np.player.play([song("a")], startAt: 0)
        np.scrub.swipe(by: 40, from: 0, duration: 200) { np.seek($0) }
        #expect(np.scrub.marker == 40)
        #expect(np.scrub.click { np.seek($0) })
        #expect(engine.seeks == [40])
        // Back with no marker isn't the scrub's.
        #expect(!np.scrub.back())
    }
}
