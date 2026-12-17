import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
@testable import Magpie

/// Round 32 K1 (D436–D442): one iPhone or iPad for the sharing tests: its own settings, its own Keychain (local items)
/// on an in-memory iCloud Keychain that other devices may share, and every sign-in store on it, in the mode its
/// "Share sign-ins" choice gives. Never a real Keychain or iCloud; addresses are fixtures.
@MainActor final class SharingDevice {
    static let service = "com.bleak-rooster.magpie.tests.sharing"
    static let home = URL(string: "http://192.168.1.2:4533")!
    static let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
    static let loginJSON = Data(#"""
    {"id":"u1","isAdmin":true,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
    """#.utf8)

    let suite = "SharingDevice.\(UUID().uuidString)"
    let gateSuite = "SharingDevice.gate.\(UUID().uuidString)"
    let defaults: UserDefaults
    let backend: InMemoryKeychain
    let keychain: KeychainStore
    let sharing: SignInSharing
    let transport = MockTransport()
    /// Navidrome's ping answers (false: 503).
    let serverUp = ServerSwitch()
    let tmp = FileManager.default.temporaryDirectory.appending(path: "SharingDevice-\(UUID().uuidString)")

    init(cloud: InMemoryKeychain.Cloud = .init(), sharing on: Bool = false) {
        defaults = UserDefaults(suiteName: suite)!
        backend = InMemoryKeychain(cloud: cloud)
        keychain = SignInSharing.keychain(service: Self.service, backend: backend, defaults: defaults)
        sharing = SignInSharing(keychain: keychain, defaults: defaults)
        if on { defaults.set(true, forKey: SignInSharing.defaultsKey) }
        let ok = Self.ok
        transport.stub(pathSuffix: "/rest/ping") { [serverUp] _ in
            serverUp.isUp ? .init(status: 200, body: ok) : .init(status: 503)
        }
        transport.stub(method: "POST", pathSuffix: "/auth/login", body: Self.loginJSON)
        transport.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
    }

    var cloud: InMemoryKeychain.Cloud { backend.cloud }
    /// This device's own Keychain items but its bookkeeping (which Lidarr link and account it last saw: no secret).
    var localSignIns: [String] {
        backend.localAccounts.filter { $0 != LidarrConnectionStore.seenKey && $0 != SessionStore.accountHereKey }
    }
    var session: SessionStore { SessionStore(keychain: keychain) }
    var lidarr: LidarrConnectionStore { LidarrConnectionStore(keychain: keychain) }
    var token: ListenBrainzTokenStore { ListenBrainzTokenStore(keychain: keychain) }
    var aurral: AurralConnectionStore { AurralConnectionStore(keychain: keychain) }
    var slskd: SlskdConnectionStore { SlskdConnectionStore(keychain: keychain) }
    var audioMuse: AudioMuseConnectionStore { AudioMuseConnectionStore(keychain: keychain) }

    /// A launch on this device's stores (nothing resumed).
    func makeModel(protectedDataAvailable: Bool? = nil) -> AppModel {
        let model = AppModel(store: session, lidarrStore: lidarr, tokenStore: token, aurralStore: aurral,
                             matchIndexDirectory: tmp, dataDirectory: tmp, gateDefaultsSuite: gateSuite,
                             transport: transport, probeTransport: transport, engine: FakeEngine(),
                             previewTransport: transport, defaults: defaults, systemNowPlaying: false,
                             notifications: false, network: FakeNetwork(.wifi), audioFetcher: FakeFetcher(),
                             protectedDataAvailableAtLaunch: protectedDataAvailable)
        model.slskdStore = slskd
        model.audioMuseState.store = audioMuse
        model.useSignInSharing(sharing)
        return model
    }

    /// Every sign-in saved on this device (in its current mode), as the app would after connecting each.
    func saveEverySignIn(username: String = "jordan", aurralToken: String = "aurral-session-token") throws {
        try session.save(endpoint: ServerEndpoint(bases: [Self.home]),
                         credentials: NavidromeCredentials(username: username, password: "navidrome-pw"))
        try lidarr.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key-lidarr"))
        try token.save("test-key-listenbrainz")
        try slskd.save(SlskdConnection(base: URL(string: "http://192.168.1.2:5030")!, apiKey: "test-key-slskd"))
        try aurral.save(Self.aurralConnection(username: username, token: aurralToken))
        try audioMuse.save(AudioMuseConnection(base: URL(string: "http://192.168.1.2:8000")!, username: "jordan", password: "test-key-audiomuse"))
    }

    static func aurralConnection(username: String = "jordan", token: String = "aurral-session-token",
                                 password: String = "aurral-pw") -> AurralConnection {
        AurralConnection(base: URL(string: "http://nas.local:3001")!, username: username, password: password,
                         login: AurralLogin(token: token, expiresAt: nil,
                                            user: AurralUser(id: 1, username: username, role: "user")))
    }

    nonisolated func clean() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        UserDefaults(suiteName: gateSuite)?.removePersistentDomain(forName: gateSuite)
        try? FileManager.default.removeItem(at: tmp)
    }
}

/// Whether the stub Navidrome answers its ping.
final class ServerSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var _isUp = true
    var isUp: Bool {
        get { lock.withLock { _isUp } }
        set { lock.withLock { _isUp = newValue } }
    }
}
