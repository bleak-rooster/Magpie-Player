import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":true,"name":"Admin","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
"""#.utf8)
private let home = URL(string: "https://music.example")!
private let cell = NetworkStatus(isConnected: true, isCellular: true, isConstrained: false)
private let lowData = NetworkStatus(isConnected: true, isCellular: false, isConstrained: true)

/// Round 30 B (owner item 2a, D404): on Wi-Fi, a song whose phone copy is a cache entry below the Wi-Fi quality streams
/// at that quality, and its cached copy is replaced at once. A download always plays from the phone.
@MainActor @Suite(.serialized) final class StreamOverCacheTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "StreamOverCacheTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "StreamOverCacheTests.\(UUID().uuidString)")!
    let engine = FakeEngine()

    deinit {
        store.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    let transport = HostSwitchTransport()

    func signedInModel(fetcher: FakeFetcher, network: FakeNetwork) async throws -> AppModel {
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok)
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        transport.inner.stub(pathSuffix: "/rest/scrobble", body: ok)
        transport.inner.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: engine, defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: network,
                             audioFetcher: fetcher)
        try await model.signIn(urls: [home], username: "jordan", password: "pw")
        await model.downloads!.settled()
        model.downloads!.loadPlayableForCheck = { _ in true }
        return model
    }

    func song(_ id: String) -> Song {
        Song(id: id, title: "T\(id)", artist: "A", album: "B", albumId: "al", duration: 200, suffix: "flac")
    }

    /// c1 pre-downloaded into the cache at `cached` while s0 plays on Wi-Fi.
    func cache(_ model: AppModel, at cached: StreamQuality) async throws -> DownloadManager {
        model.updatePreferences { $0.playback.wifi = cached; $0.downloads.preDownload = 1 }
        model.play([song("s0"), song("c1")], startAt: 0)
        let manager = try #require(model.downloads)
        #expect(await eventually { manager.localQualities["c1"] == cached && manager.kind(of: "c1") == .cache })
        await manager.settled()
        return manager
    }

    func isStream(_ url: URL?) -> Bool { url.map { !$0.isFileURL && $0.path.hasSuffix("/rest/stream") } ?? false }

    @Test func wifiStreamsAboveALowerCache() async throws {
        let model = try await signedInModel(fetcher: FakeFetcher(), network: FakeNetwork(.wifi))
        _ = try await cache(model, at: .opusMedium)
        model.updatePreferences { $0.playback.wifi = .original }
        model.player.next()
        #expect(model.player.queue.current?.song.id == "c1")
        let url = model.player.currentURL
        #expect(isStream(url), "the cached Opus 160 is below Original on Wi-Fi: it streams")
        #expect(url.flatMap(NavidromeStreamURLs.isOriginalStream) == true)
    }

    @Test func mobileKeepsTheCache() async throws {
        let net = FakeNetwork(.wifi)
        let model = try await signedInModel(fetcher: FakeFetcher(), network: net)
        _ = try await cache(model, at: .opusMedium)
        model.updatePreferences { $0.playback.cellular = .original; $0.downloads.overMobileData = true }
        net.status = cell
        model.player.next()
        #expect(model.player.currentURL?.isFileURL == true, "on mobile data the cached copy plays")
    }

    @Test func lowDataModeKeepsTheCache() async throws {
        let net = FakeNetwork(.wifi)
        let model = try await signedInModel(fetcher: FakeFetcher(), network: net)
        _ = try await cache(model, at: .opusMedium)
        model.updatePreferences { $0.playback.wifi = .original; $0.playback.cellular = .original }
        net.status = lowData
        // Enqueued as a stream on Wi-Fi a moment ago: Low Data Mode sends it again, from the phone.
        #expect(await eventually { self.engine.setItemsCalls.last?.items.last?.1.isFileURL == true })
        model.player.next()
        #expect(model.player.currentURL?.isFileURL == true, "Low Data Mode counts as mobile (D280)")
    }

    /// Fix round 1 (M4): offline nothing is streamed: the cached copy plays.
    @Test func offlineKeepsTheCache() async throws {
        let model = try await signedInModel(fetcher: FakeFetcher(), network: FakeNetwork(.wifi))
        _ = try await cache(model, at: .opusMedium)
        model.updatePreferences { $0.playback.wifi = .original }
        model.setOfflineMode(on: true)
        defer { model.setOfflineMode(on: false) }
        #expect(await eventually { model.isOffline })
        model.player.next()
        #expect(model.player.queue.current?.song.id == "c1")
        #expect(model.player.currentURL?.isFileURL == true, "offline: the phone's copy")
    }

    /// Fix round 1 (M4): while the server is suspect a stream would likely fail: the cached copy plays.
    @Test func suspectKeepsTheCache() async throws {
        let model = try await signedInModel(fetcher: FakeFetcher(), network: FakeNetwork(.wifi))
        model.useReachabilityClock(ManualReachabilityClock())
        _ = try await cache(model, at: .opusMedium)
        transport.setDown(["music.example"])
        await #expect(throws: URLError.self) { _ = try await model.request { try await $0.albumList(.newest, size: 1, offset: 0) } }
        #expect(model.reachability.isSuspect && !model.isOffline)
        model.updatePreferences { $0.playback.wifi = .original }
        model.player.next()
        #expect(model.player.queue.current?.song.id == "c1")
        #expect(model.player.currentURL?.isFileURL == true, "suspect: the phone's copy")
        transport.setDown([])
    }

    @Test func downloadAlwaysPlaysFromThePhone() async throws {
        let model = try await signedInModel(fetcher: FakeFetcher(), network: FakeNetwork(.wifi))
        model.updatePreferences { $0.downloads.quality = .opusLow; $0.playback.wifi = .original }
        let manager = try #require(model.downloads)
        model.download([song("d1")], reason: .song)
        await manager.settled()
        #expect(manager.kind(of: "d1") == .download && manager.localQualities["d1"] == .opusLow)
        model.play([song("d1")], startAt: 0)
        #expect(await eventually { model.player.currentURL != nil })
        #expect(model.player.currentURL?.isFileURL == true, "a download is never bypassed")
    }

    @Test func sameRateOtherFormatKeepsTheCache() async throws {
        let model = try await signedInModel(fetcher: FakeFetcher(), network: FakeNetwork(.wifi))
        _ = try await cache(model, at: .opusMedium)
        model.updatePreferences { $0.playback.wifi = .aacMedium }   // 160 kbps both
        model.player.next()
        #expect(model.player.currentURL?.isFileURL == true, "the same rate in another format is not below")
    }

    @Test func failedStreamFallsBackToTheCache() async throws {
        let f = FakeFetcher()
        let model = try await signedInModel(fetcher: f, network: FakeNetwork(.wifi))
        let manager = try await cache(model, at: .opusMedium)
        f.hold(after: f.urls.count)   // the refetch never lands: the cached copy stays
        model.updatePreferences { $0.playback.wifi = .original }
        model.player.next()
        #expect(isStream(model.player.currentURL))
        let id = try #require(model.player.queue.current?.id)
        model.player.handle(.failed(id, "the stream failed"))
        #expect(await eventually { model.player.currentURL?.isFileURL == true }, "it plays the cached copy instead")
        #expect(model.player.queue.current?.id == id, "no skip")
        #expect(model.player.isPlaying && model.player.lastError == nil)
        #expect(manager.kind(of: "c1") == .cache)
        f.release()
    }

    @Test func refetchSwapsAtOnceWhileStreaming() async throws {
        let f = FakeFetcher()
        let model = try await signedInModel(fetcher: f, network: FakeNetwork(.wifi))
        let manager = try await cache(model, at: .opusMedium)
        model.updatePreferences { $0.playback.wifi = .original }
        model.player.next()
        #expect(isStream(model.player.currentURL))
        #expect(await eventually { manager.localQualities["c1"] == .original },
                "the player isn't holding the cached file: swapped at once, not after the song")
        #expect(model.player.queue.current?.song.id == "c1")
        #expect(manager.kind(of: "c1") == .cache)
    }
}
