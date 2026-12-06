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

    /// Fix round 1 (I1): a device that sends the Siri Remote's press both to the window and as the system's Play/Pause
    /// command toggles once. A command within the window after the press is ignored; one outside it toggles. Play and
    /// Pause are held to the same window.
    @Test func pressThenSystemCommandTogglesOnce() throws {
        let engine = RecordingEngine()
        let np = model(engine)
        var clock = ContinuousClock.now
        np.now = { clock }
        np.player.play([song("a")], startAt: 0)
        #expect(np.player.isPlaying)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let recogniser = try #require(TVPlayPauseRemote.install(on: window) { np.playPausePressed() })
        recogniser.fire()   // the press, through the window: paused
        #expect(!np.player.isPlaying)
        clock += .milliseconds(120)
        #expect(np.remoteCommand(.toggle) == .ignored)   // the same press again, as a command: nothing
        #expect(np.remoteCommand(.play) == .ignored)
        #expect(np.remoteCommand(.pause) == .ignored)
        #expect(!np.player.isPlaying)
        #expect(engine.pauses == 1)
        clock += .milliseconds(400)   // outside the window: a command toggles
        #expect(np.remoteCommand(.toggle) == .done)
        #expect(np.player.isPlaying)
        #expect(np.remoteCommand(.play) == .done)   // already playing: stays
        #expect(np.player.isPlaying)
        #expect(np.remoteCommand(.pause) == .done)
        #expect(!np.player.isPlaying)
        #expect(TVNowPlayingModel.doublePressWindow == .milliseconds(300))
    }

    /// Round 32 TV security fix round (L2): the guard holds the other way too: a system command and then the window's
    /// press of the same Play/Pause within the window toggles once.
    @Test func systemCommandThenPressTogglesOnce() {
        let engine = RecordingEngine()
        let np = model(engine)
        var clock = ContinuousClock.now
        np.now = { clock }
        np.player.play([song("a")], startAt: 0)
        #expect(np.remoteCommand(.toggle) == .done)   // the command: paused
        #expect(!np.player.isPlaying)
        clock += .milliseconds(120)
        np.playPausePressed()   // the same press through the window: nothing
        #expect(!np.player.isPlaying)
        #expect(engine.pauses == 1)
        clock += .milliseconds(400)
        np.playPausePressed()   // outside the window: toggles
        #expect(np.player.isPlaying)
    }

    /// Fix round 1 (M2, I1): while the player waits on a song it can't play, the remote's press does nothing and the
    /// system's Play and Play/Pause answer that there is nothing to play.
    @Test func heldSongIgnoresPlayPause() {
        let engine = RecordingEngine()
        let np = model(engine)
        np.player.play([song("a")], startAt: 0)
        np.player.isPlayable = { _ in false }
        np.player.stopUnplayableCurrent(message: "Not here")
        #expect(np.player.isHeldUnplayable)
        let plays = engine.plays
        np.playPausePressed()
        #expect(!np.player.isPlaying)
        #expect(np.lastRemoteToggle == nil)
        #expect(np.remoteCommand(.toggle) == .nothingToPlay)
        #expect(np.remoteCommand(.play) == .nothingToPlay)
        #expect(engine.plays == plays)
        #expect(np.player.isHeldUnplayable)
    }

    /// Fix round 1 (M1): a scrub marker placed on one song seeks nothing once another plays.
    @Test func scrubOnAnEarlierSongSeeksNothing() {
        let engine = RecordingEngine()
        let np = model(engine)
        np.player.play([song("a"), song("b")], startAt: 0)
        let first = np.player.queue.current?.id
        np.scrub.swipe(by: 40, from: 0, duration: 200, entry: first) { np.seek($0) }
        np.player.next()
        #expect(np.scrub.click { np.seek($0) })
        #expect(engine.seeks.isEmpty)
    }

    /// Fix round 1 (M3): the app's model (publishing to the system) puts its recogniser on a window that becomes key,
    /// and takes it away when the model goes.
    @Test func releasedModelLeavesNoRecogniser() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        // The host app's own model also answers the notification; only this model's recogniser is counted.
        var owner: ObjectIdentifier?
        func ours() -> Int {
            (window.gestureRecognizers ?? []).compactMap { $0 as? TVPlayPauseRemote }.filter { $0.owner == owner }.count
        }
        do {
            let np = TVNowPlayingModel(quality: .original, engine: RecordingEngine())
            owner = ObjectIdentifier(np)
            NotificationCenter.default.post(name: UIWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.post(name: UIWindow.didBecomeKeyNotification, object: window)
            #expect(ours() == 1)   // once, however often the window becomes key
        }
        let deadline = ContinuousClock.now + .seconds(10)
        while ours() > 0, ContinuousClock.now < deadline { await Task.yield() }
        #expect(ours() == 0)
    }
}
