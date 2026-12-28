import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import Playback

/// Round 46 (owner, 2026-12-28; D717): "the song starts again by itself on the lock screen after I paused it". Only the
/// listener starts sound. A recovery (a failed file falling back to the stream, a conversion to the original, a "server
/// is back" retry, an offline move to the next song that can play) keeps what the player was doing when the song failed:
/// playing plays on, paused stays paused and Play starts it from where it was.
@MainActor
@Suite struct PausedStaysPausedTests {
    typealias Skip = RemoteSkipTests
    typealias Fuzz = PlayerChaosFuzzTests
    typealias NoFallback = ErrorLifecycleTests.NoFallbackURLs

    static func song(_ id: String) -> Song { Song(id: id, title: id, artist: "A", album: "B", duration: 200) }

    /// Songs a, b, c playing "a" with 20 s listened; `pause` pauses before anything fails.
    func start(urls: StreamURLProvider, pause: Bool) -> (Player, Skip.SkipEngine, UUID) {
        let engine = Skip.SkipEngine()
        let player = Player(engine: engine, scrobbler: Fuzz.CountingScrobbler(), urls: urls)
        player.lookahead = 1
        player.play(["a", "b", "c"].map(Self.song), startAt: 0)
        let id = player.queue.current!.id
        player.handle(.time(id, 20, duration: nil))
        if pause { player.toggle() }
        return (player, engine, id)
    }

    // MARK: - A file that fails

    @Test func pausedSongWhoseFileFailsStaysPaused() {
        let urls = Fuzz.ChaosURLs()
        urls.local = ["a"]
        let (player, engine, id) = start(urls: urls, pause: true)
        #expect(engine.items.first?.1.isFileURL == true)
        player.handle(.failed(id, "no", undecodable: false))
        #expect(engine.items.first?.1.isFileURL == false, "it streams instead")
        #expect(!engine.wantsToPlay && !player.isPlaying, "but nothing starts")
        player.toggle()
        #expect(engine.wantsToPlay && player.isPlaying)
    }

    @Test func playingSongWhoseFileFailsPlaysOn() {
        let urls = Fuzz.ChaosURLs()
        urls.local = ["a"]
        let (player, engine, id) = start(urls: urls, pause: false)
        player.handle(.failed(id, "no", undecodable: false))
        #expect(engine.items.first?.1.isFileURL == false)
        #expect(engine.wantsToPlay && player.isPlaying)
    }

    // MARK: - A conversion that fails

    @Test func pausedSongWhoseConversionFailsFallsBackPaused() {
        let (player, engine, id) = start(urls: Fuzz.ChaosURLs(), pause: true)
        player.handle(.failed(id, "no"))
        #expect(engine.items.first?.1.query?.contains("format=raw") == true, "the original is loaded")
        #expect(!engine.wantsToPlay && !player.isPlaying)
    }

    @Test func playingSongWhoseConversionFailsPlaysOn() {
        let (player, engine, id) = start(urls: Fuzz.ChaosURLs(), pause: false)
        player.handle(.failed(id, "no"))
        #expect(engine.items.first?.1.query?.contains("format=raw") == true)
        #expect(engine.wantsToPlay && player.isPlaying)
    }

    // MARK: - A stream that fails, then the world changes

    @Test func pausedFailedSongIsNotStartedWhenTheServerAnswersAgain() {
        let (player, engine, id) = start(urls: NoFallback(), pause: true)
        player.handle(.failed(id, "no"))
        #expect(player.lastError != nil && !engine.wantsToPlay)
        player.retryAfterFailure()
        #expect(player.queue.current?.id == id && player.lastError == nil, "it is ready again")
        #expect(!engine.wantsToPlay && !player.isPlaying, "and waits for Play")
    }

    @Test func playingFailedSongPlaysAgainWhenTheServerAnswers() {
        let (player, engine, id) = start(urls: NoFallback(), pause: false)
        player.handle(.failed(id, "no"))
        #expect(!engine.wantsToPlay)
        player.retryAfterFailure()
        #expect(engine.wantsToPlay && player.isPlaying)
    }

    @Test func pausedFailedSongIsNotStartedWhenGoingOffline() {
        let urls = NoFallback()
        let (player, engine, id) = start(urls: urls, pause: true)
        player.handle(.failed(id, "no"))
        urls.local = ["a"]
        player.canReachServer = { false }
        player.retryAfterFailure()   // offline now, and the song is on the phone
        #expect(engine.items.first?.1.isFileURL == true, "it carries on from the phone's copy")
        #expect(!engine.wantsToPlay && !player.isPlaying)
    }

    @Test func pausedSongNotOnThePhoneOfflineMovesOnPausedOrHolds() {
        let (player, engine, id) = start(urls: NoFallback(), pause: true)
        player.handle(.failed(id, "no"))
        player.canReachServer = { false }
        player.isPlayable = { $0.id != "a" }
        player.retryAfterFailure()
        #expect(player.queue.current?.song.id == "b", "the next song that can play is current")
        #expect(!engine.wantsToPlay && !player.isPlaying, "but it waits for Play")
        player.toggle()
        #expect(engine.wantsToPlay && player.isPlaying)
    }

    @Test func playingSongNotOnThePhoneOfflineMovesOnPlaying() {
        let (player, engine, id) = start(urls: NoFallback(), pause: false)
        player.handle(.failed(id, "no"))
        player.canReachServer = { false }
        player.isPlayable = { $0.id != "a" }
        player.retryAfterFailure()
        #expect(player.queue.current?.song.id == "b" && engine.wantsToPlay && player.isPlaying)
    }

    @Test func pausedStreamFailureWithTheSongOnThePhoneStaysPaused() {
        let urls = NoFallback()
        let (player, engine, id) = start(urls: urls, pause: true)
        urls.local = ["a"]   // it landed while the stream was loaded; and the connection is gone
        player.canReachServer = { false }
        player.handle(.failed(id, "no"))
        #expect(engine.items.first?.1.isFileURL == true)
        #expect(!engine.wantsToPlay && !player.isPlaying)
    }

    @Test func playingStreamFailureWithTheSongOnThePhonePlaysOn() {
        let urls = NoFallback()
        let (player, engine, id) = start(urls: urls, pause: false)
        urls.local = ["a"]
        player.canReachServer = { false }
        player.handle(.failed(id, "no"))
        #expect(engine.items.first?.1.isFileURL == true)
        #expect(engine.wantsToPlay && player.isPlaying)
    }

    // MARK: - Play afterwards

    @Test func playAfterAPausedRecoveryStartsFromWhereItWas() {
        let (player, engine, id) = start(urls: NoFallback(), pause: true)
        player.handle(.failed(id, "no"))
        player.retryAfterFailure()
        #expect(!engine.wantsToPlay)
        player.toggle()
        #expect(engine.wantsToPlay && player.isPlaying)
        #expect(engine.seeks.last == 20, "from where it was")
        #expect(player.queue.current?.id == id)
    }
}
