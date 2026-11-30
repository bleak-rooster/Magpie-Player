import CarPlay
import Foundation
import MagpieCore
import MagpieTestSupport
import Playback
import Testing
@testable import CarPlayUI
@testable import Magpie

/// Round 30 A (owner item 11, 2026-11-30; D399): "On CarPlay, the shuffle icon should be far left, the star in the
/// middle and repeat on the far right." CarPlay lays Now Playing's buttons out in the order given; with Keep shown (a
/// find), it sits between the star and repeat. Read from this controller, not the shared template (fix round 1 M5, R24).
@MainActor @Suite(.serialized) final class CarPlayNowPlayingOrderTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "CarPlayNowPlayingOrderTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "CarPlayNowPlayingOrderTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    func car() -> (AppModel, CarPlayController) {
        let transport = MockTransport()
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport, probeTransport: transport,
                             engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false,
                             network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
        let controller = CarPlayController(interfaceController: FakeCarInterface(), library: CarPlayLibraryAdapter(model: model),
                                           player: model.player)
        model.player.play([Song(id: "s1", title: "Song", artist: "A", album: "B", duration: 60)], startAt: 0)
        return (model, controller)
    }

    /// What each button is, left to right.
    static func kinds(_ buttons: [CPNowPlayingButton]) -> [String] {
        buttons.map { button in
            switch button {
            case is CPNowPlayingShuffleButton: "shuffle"
            case is CPNowPlayingRepeatButton: "repeat"
            case is CPNowPlayingAddToLibraryButton: "keep"
            case is CPNowPlayingImageButton: "star"
            default: "other"
            }
        }
    }

    @Test func shuffleStarRepeat() {
        let (_, controller) = car()
        defer { controller.disconnect() }
        #expect(Self.kinds(controller.nowPlayingButtons()) == ["shuffle", "star", "repeat"])
    }

    @Test func withKeepShuffleStarKeepRepeat() {
        let (_, controller) = car()
        defer { controller.disconnect() }
        controller.kept.insert("s1")   // a find just kept: Keep shows (selected)
        #expect(Self.kinds(controller.nowPlayingButtons()) == ["shuffle", "star", "keep", "repeat"])
    }
}
