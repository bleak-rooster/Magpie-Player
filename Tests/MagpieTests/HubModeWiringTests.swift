import AurralKit
import Foundation
import HubKit
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
import Playback
import Testing
@testable import Magpie

// MARK: - The rig every Hub* suite uses

/// The stub Magpie server on `music.example`; the library (direct, and behind the server) on `nas.local`; anything else
/// to `other`, which records what was sent there. Never a real server.
final class HubRouting: HTTPTransport, @unchecked Sendable {
    let hub: StubHub
    let navidrome = MockTransport()
    let other = MockTransport()

    init(hub: StubHub = StubHub()) { self.hub = hub }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        switch request.url?.host() {
        case hub.base.host(): return try await hub.send(request)
        case HubRig.libraryBase.host(): return try await navidrome.send(request)
        default: return try await other.send(request)
        }
    }
}

/// One library's songs, as `getSong` answers them (by `id`), and the rest of a small Navidrome.
enum HubLibrary {
    static let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
    static func login(_ user: String = "jordan") -> Data {
        Data(#"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"\#(user)"}"#.utf8)
    }

    static func song(_ id: String, title: String, albumId: String = "al1", duration: Int = 200, suffix: String = "flac") -> String {
        #"{"id":"\#(id)","title":"\#(title)","artist":"Corin Hale","album":"Saltwater Hymns","albumId":"\#(albumId)","duration":\#(duration),"suffix":"\#(suffix)"}"#
    }

    /// Answers a Navidrome with `songs` (id → JSON), its folders, ping and login.
    static func serve(_ t: MockTransport, songs: [String: String], folders: [Int] = [1], user: String = "jordan") {
        t.stub(pathSuffix: "/rest/ping", body: ok)
        t.stub(method: "POST", pathSuffix: "/auth/login", body: login(user))
        t.stub(pathSuffix: "/rest/getSong") { request in
            let id = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value ?? ""
            guard let json = songs[id] else {
                return .init(status: 200, body: Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":70,"message":"not found"}}}"#.utf8))
            }
            return .init(status: 200, body: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","song":\#(json)}}"#.utf8))
        }
        let list = folders.map { #"{"id":\#($0),"name":"Music \#($0)"}"# }.joined(separator: ",")
        t.stub(pathSuffix: "/api/library", body: Data("[\(list)]".utf8))
        t.stub(pathSuffix: "/rest/getMusicFolders", body: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","musicFolders":{"musicFolder":[\#(list)]}}}"#.utf8))
        t.stub(pathSuffix: "/api/song", body: Data("[]".utf8))
        // A play queued across a move is drained against the new address: this library answers it "try later", so it stays
        // queued and a test can count it (otherwise the drain after a move races the count).
        t.stub(pathSuffix: "/rest/scrobble") { _ in .init(status: 503, body: Data()) }
    }
}

@MainActor
final class HubRig {
    static let libraryBase = URL(string: "http://nas.local:4533")!
    static let hubBase = StubHub.defaultBase

    let routing: HubRouting
    let hubStore = InMemoryHubConnectionStore()
    let sessionStore = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.hub.\(UUID().uuidString)"))
    let lidarrStore = MemoryLidarrStore()
    let tokenStore = MemoryTokenStore()
    let aurralStore = MemoryAurralStore()
    let defaults = UserDefaults(suiteName: "HubTests.\(UUID().uuidString)")!
    /// The write switches' suite ("Allow Magpie to change Lidarr", slskd's).
    let gateSuite = "HubTests.gate.\(UUID().uuidString)"
    var gateDefaults: UserDefaults { UserDefaults(suiteName: gateSuite)! }
    let data = FileManager.default.temporaryDirectory.appending(path: "magpie-hub-\(UUID().uuidString)")
    let engine = FakeEngine()

    init(hub: StubHub = StubHub(), songs: [String: String] = ["s1": HubLibrary.song("s1", title: "Harbour Lights")]) {
        routing = HubRouting(hub: hub)
        HubLibrary.serve(routing.navidrome, songs: songs)
    }

    var hub: StubHub { routing.hub }

    func makeModel() -> AppModel {
        let model = AppModel(store: sessionStore, lidarrStore: lidarrStore, tokenStore: tokenStore, aurralStore: aurralStore,
                             matchIndexDirectory: nil, dataDirectory: data, gateDefaultsSuite: gateSuite,
                             transport: routing, probeTransport: routing, engine: engine, previewTransport: routing, defaults: defaults, systemNowPlaying: false,
                             notifications: false, hubStore: hubStore)
        model.hub.deviceName = "iPhone"
        model.hub.deviceKind = .iphone
        return model
    }

    /// The server's library: this rig's Navidrome, with Jordan's sign-in saved there.
    @discardableResult
    func setNavidrome(transport: HTTPTransport? = nil) -> String {
        hub.setUpstream(.navidrome, base: Self.libraryBase, transport: transport ?? routing.navidrome,
                        signIn: .password(username: "jordan", password: "pw-not-real"))
    }

    /// Signed in to the Magpie server, the library open and connected.
    func signedInToHub() async throws -> AppModel {
        let model = makeModel()
        try await model.signInToHub(address: Self.hubBase, username: "jordan", password: StubHub.defaultPassword)
        await model.reconnect(rebuildAlways: false)
        return model
    }

    /// Signed in directly to the same library.
    func signedInDirectly() async throws -> AppModel {
        let model = makeModel()
        try await model.signIn(urls: [Self.libraryBase], username: "jordan", password: "pw-not-real")
        // S43 M3 (D684): a move needs one song to prove the library, so the phone knows one (a download of s1).
        if seedsProofSong { try await HubMoveTests.download(model) }
        return model
    }

    /// Off in the tests that pin "no song to prove with".
    var seedsProofSong = true

    /// Polls until `condition` holds (no sleeps; at most `seconds`).
    func until(_ seconds: Double = 5, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await condition() { return true }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }
}

// MARK: - Wiring

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 items 3–5; D660, D663): in Magpie server mode the app builds its
/// connections from `me`, for ready services only, writes none of them to its Keychain stores, and sends nothing but
/// to the server.
@MainActor @Suite(.serialized) struct HubModeWiringTests {
    @Test func buildsOnlyReadyServices() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let lidarrInstance = rig.hub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8686")!, transport: MockTransport(),
                                                 signIn: .apiKey("test-key"))
        rig.hub.setUpstream(.aurral, base: URL(string: "http://nas.local:3001")!, transport: MockTransport(), signIn: nil)   // needs_sign_in
        let model = try await rig.signedInToHub()
        #expect(model.hubMode?.username == "jordan")
        #expect(model.session?.endpoint.bases == [URL(string: "https://music.example/hub/navidrome")!])
        #expect(model.session?.credentials.password.hasPrefix("mgpl_") == true)
        #expect(model.lidarr?.base == URL(string: "https://music.example/hub/lidarr")!)
        #expect(model.lidarr?.apiKey == HubPlaceholders.lidarrKey(instance: lidarrInstance))
        #expect(model.discover.connection == nil)   // Aurral needs a sign-in on the server: not built
        #expect(model.slskd == nil)
        #expect(model.audioMuseState.connection == nil)
        #expect(!model.hasListenBrainzToken)
        // Nothing written to the device's own sign-in stores.
        #expect(rig.lidarrStore.load() == nil)
        #expect(rig.sessionStore.load().saved == nil)
        #expect(rig.aurralStore.load() == nil)
        // The device item: this server, the credential, `me` as read.
        let item = try #require(rig.hubStore.load().connection)
        #expect(item.base == HubRig.hubBase && item.credential != nil && item.me != nil)
        // A stream URL carries the library-key token (u = the Magpie username), never a password.
        let stream = try #require(model.session?.client.streamURL(songId: "s1", maxBitRate: nil, format: nil))
        #expect(stream.host() == "music.example" && stream.path().hasPrefix("/hub/navidrome/rest/stream"))
        let items = URLComponents(url: stream, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "u" }?.value == "jordan")
        #expect(!items.contains { $0.name == "p" || $0.name == "apiKey" })
        #expect(rig.routing.other.requests.isEmpty)
    }

    @Test func aurralLibraryWhenNoNavidrome() async throws {
        let rig = HubRig()
        let aurral = StubAurral()
        rig.hub.setUpstream(.aurral, base: aurral.base, transport: aurral, signIn: .password(username: "jordan", password: "pw-not-real"))
        let model = try await rig.signedInToHub()
        #expect(model.isAurralOnly)
        #expect(model.discover.connection?.base == URL(string: "https://music.example/hub/aurral")!)
        #expect(model.discover.connection?.password == HubPlaceholders.aurralPassword)
        // The library flavour's password is the device's library key (§4.5), never Aurral's placeholder.
        let key = try #require(rig.hubStore.load().connection?.libraryKey)
        #expect(model.session?.credentials.password == key)
        #expect(model.navidromeScope?.isEmpty == false)
    }

    @Test func newInstanceIsANewLibrary() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInToHub()
        let before = try #require(model.navidromeScope)
        let artworkBefore = model.artworkScope
        rig.setNavidrome()   // the admin set Navidrome again: a new instance
        await model.refreshHubMe()
        let after = try #require(model.navidromeScope)
        #expect(after != before)
        #expect(model.artworkScope != artworkBefore)
    }

    @Test func newLidarrInstanceNewLedgerScope() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        rig.hub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8686")!, transport: MockTransport(), signIn: .apiKey("test-key"))
        let model = try await rig.signedInToHub()
        let before = try #require(model.lidarrScope)
        rig.hub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8687")!, transport: MockTransport(), signIn: .apiKey("test-key"))
        await model.refreshHubMe()
        let after = try #require(model.lidarrScope)
        #expect(after != before)
    }

    @Test func signedOutReturnsToSignIn() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInToHub()
        model.play([Song(id: "s1", title: "Harbour Lights", artist: "Corin Hale", album: "Saltwater Hymns", duration: 200)], startAt: 0)
        rig.hub.revokeAll()
        await model.refreshHubMe()
        #expect(await rig.until { model.hub.signedOutNotice })
        #expect(model.session == nil)
        #expect(model.hubMode == nil)
        let kept = try #require(rig.hubStore.load().connection)
        #expect(kept.base == HubRig.hubBase && kept.username == "jordan")
        #expect(kept.credential == nil)   // the token and library key forgotten
        #expect(model.hubSavedForm?.username == "jordan")
        #expect(HubCopy.signedOut(.phone) == "Your Magpie server signed this iPhone out. Sign in again to carry on.")
        // The stores read nothing, never the direct sign-ins behind them.
        #expect(model.sessionStore.load().saved == nil)
    }

    @Test func allowChangesStillOffByDefault() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        rig.hub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8686")!, transport: MockTransport(), signIn: .apiKey("test-key"))
        rig.hub.setUpstream(.slskd, base: URL(string: "http://nas.local:5030")!, transport: MockTransport(), signIn: .apiKey("test-key"))
        let model = try await rig.signedInToHub()
        #expect(model.lidarr != nil && model.slskd != nil)
        #expect(!model.changesAllowed)
        #expect(!model.slskdChangesAllowed)
    }

    @Test func mainTransportRefusesOffHubURLs() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInToHub()
        await #expect(throws: HubError.offHub) {
            _ = try await model.transport.send(URLRequest(url: URL(string: "http://nas.local:4533/rest/ping")!))
        }
        #expect(rig.routing.navidrome.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    /// Direct mode is unchanged: no credential, everything passes through as before.
    @Test func directModePassesThrough() async throws {
        let rig = HubRig()
        let model = try await rig.signedInDirectly()
        #expect(model.hubMode == nil)
        #expect(model.session?.endpoint.bases == [HubRig.libraryBase])
        #expect(rig.hub.requests.isEmpty)
        #expect(rig.routing.navidrome.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer mgpd_") != true })
    }
}

/// Round 43 I2 (D660, D661): every transport that can carry something in Magpie server mode is bound to the server.
@MainActor @Suite(.serialized) struct HubTransportCoverageTests {
    @Test func everyHubBoundTransportIsWrapped() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInToHub()
        let elsewhere = URLRequest(url: URL(string: "https://img.example.net/a.jpg")!)
        let bound: [(String, HTTPTransport)] = [("main", model.transport), ("preview", model.previewTransport),
                                                ("lrclib", model.lrclibHubTransport)]
        for (name, transport) in bound {
            await #expect(throws: HubError.offHub, "\(name)") { _ = try await transport.send(elsewhere) }
        }
        // The probe: a ping anywhere but the server is refused before it is sent.
        let probed = await model.probe(HubRig.libraryBase)
        #expect((probed as? HubError) == .offHub)
        #expect(model.hub.transports.count >= 4)
        #expect(model.hub.transports.allSatisfy { $0.credential?.base == HubRig.hubBase })
        // ListenBrainz, MusicBrainz and LRCLIB clients are made with the server's base.
        #expect(model.hubBase == HubRig.hubBase)
        // Outside pictures: asked of the server only.
        let loader = model.makeOutsideArt()
        _ = await loader.image(.releaseGroup(MBID("b1392450-e666-3926-a536-22c65f834433")!))
        #expect(rig.routing.other.requests.isEmpty)
        #expect(rig.hub.requests.contains { $0.url?.path().hasPrefix("/hub/ext/art/") == true })
    }
}
