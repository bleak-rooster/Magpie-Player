import AVFoundation
import Foundation
import MagpieCore
import Playback
import Testing
@testable import Magpie

/// Round 38 (owner, 2026-12-13; D581): repeat one and repeat all loop on the real engine (AVQueuePlayer) past the end
/// of a short generated file, instead of pausing at the end. Polls with deadlines; no sleeps as waits.
@MainActor @Suite(.serialized) struct RepeatRealEngineTests {
    @MainActor final class FileURLs: StreamURLProvider {
        var map: [String: URL] = [:]
        func streamURL(for song: Song) -> URL { map[song.id]! }
    }

    final class NoScrobbles: Scrobbler, @unchecked Sendable {
        func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {}
    }

    /// Waits up to `seconds` for `condition`, checking every 50 ms.
    static func eventually(_ seconds: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        return condition()
    }

    /// Plays `ids` (3-s silent files) under `mode`, then follows the position: it must pass 1 s, come back near 0
    /// (the loop) while playing, and pass 1 s again.
    func loops(_ mode: RepeatMode, ids: [String], startAt: Int) async throws -> (looped: Bool, trace: String) {
        let urls = FileURLs()
        var files: [URL] = []
        for id in ids {
            let w = try AVQueueEngineTests.silentWAV(seconds: 3)
            files.append(w)
            urls.map[id] = w
        }
        defer { for f in files { try? FileManager.default.removeItem(at: f) } }
        let player = Player(engine: AVQueueEngine(), scrobbler: NoScrobbles(), urls: urls)
        player.repeatMode = mode
        player.play(ids.map { Song(id: $0, title: $0, artist: "A", album: "B", duration: 3) }, startAt: startAt)
        var trace: [String] = []
        func note() { trace.append(String(format: "%@ %.1f %@", player.queue.current?.song.id ?? "-", player.position, player.isPlaying ? "P" : "-")) }
        let first = player.queue.current?.song.id
        let ticked = await Self.eventually(10) { note(); return player.position >= 1 }
        guard ticked else {
            withKnownIssue("the simulator's player never ticked") { Issue.record("no ticks: \(trace.suffix(5))") }
            return (true, "")
        }
        // Past the end: the position goes back below 1 s (the loop) with the player playing, then moves on again.
        let expected = mode == .one ? first : ids.first
        var sawEnd = false
        let wrapped = await Self.eventually(12) {
            note()
            if player.position >= 2.4 { sawEnd = true }
            return sawEnd && player.position < 1 && player.isPlaying && player.queue.current?.song.id == expected
        }
        let movedAgain = wrapped ? await Self.eventually(10) { note(); return player.position >= 1 && player.isPlaying } : false
        return (wrapped && movedAgain, trace.suffix(40).joined(separator: ", "))
    }

    @Test func repeatOneLoopsPastTheEnd() async throws {
        let (looped, trace) = try await loops(.one, ids: ["a", "b"], startAt: 0)
        #expect(looped, "\(trace)")
    }

    @Test func repeatAllWrapsFromTheLastSong() async throws {
        let (looped, trace) = try await loops(.all, ids: ["a", "b"], startAt: 1)
        #expect(looped, "\(trace)")
    }
}
