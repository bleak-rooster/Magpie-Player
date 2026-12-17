import AVFoundation
import Foundation
import MagpieCore
import Playback
import Testing
@testable import Magpie

/// Round 41 A4 fix round 1 (I1; D617): with the real engine: the headphones (or the car) going, or a call, after the queue
/// ran out, so a late answer never plays from the phone's speaker.
@MainActor @Suite(.serialized) struct KeepPlayingEngineTests {
    private func ranOut() async throws -> (Player, URL) {
        let wav = try AVQueueEngineTests.silentWAV(seconds: 1)
        let player = Player(engine: AVQueueEngine(activateSession: {}), scrobbler: FakeScrobbler(),
                            urls: AVQueueEngineSessionTests.FileURLs(wav))
        player.play([Song(id: "s1", title: "T", artist: "A", album: "B", duration: 1)], startAt: 0)
        #expect(await eventually(15) { player.ranOut })
        return (player, wav)
    }

    private func route(_ reason: AVAudioSession.RouteChangeReason) {
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
                                        userInfo: [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
    }

    @Test func headphonesGoneAfterTheEnd() async throws {
        let (player, wav) = try await ranOut()
        defer { try? FileManager.default.removeItem(at: wav) }
        route(.newDeviceAvailable)
        for _ in 0..<20 { await Task.yield() }
        #expect(player.ranOut, "a new device changes nothing")
        route(.oldDeviceUnavailable)
        #expect(await eventually(2) { !player.ranOut })
        #expect(player.hasEnded && !player.isPlaying)
    }

    @Test func aCallAfterTheEnd() async throws {
        let (player, wav) = try await ranOut()
        defer { try? FileManager.default.removeItem(at: wav) }
        if #available(iOS 27, *) {
            NotificationCenter.default.post(name: AVAudioSession.didBecomeInactiveNotification, object: AVAudioSession.sharedInstance())
        } else {
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                                            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        }
        #expect(await eventually(2) { !player.ranOut })
        #expect(player.hasEnded && !player.isPlaying)
    }

    /// Paused and not ended: the route going says nothing new.
    @Test func pausedStaysAsItWas() async throws {
        let wav = try AVQueueEngineTests.silentWAV(seconds: 10)
        defer { try? FileManager.default.removeItem(at: wav) }
        let player = Player(engine: AVQueueEngine(activateSession: {}), scrobbler: FakeScrobbler(), urls: AVQueueEngineSessionTests.FileURLs(wav))
        player.play([Song(id: "s1", title: "T", artist: "A", album: "B", duration: 10)], startAt: 0)
        player.toggle()
        route(.oldDeviceUnavailable)
        for _ in 0..<20 { await Task.yield() }
        #expect(!player.isPlaying && !player.hasEnded && player.queue.current?.song.id == "s1" && player.lastError == nil)
    }
}
