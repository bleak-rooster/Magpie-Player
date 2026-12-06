import Foundation
import MagpieCore
import NavidromeKit
import Testing
import TVCore
@testable import Magpie

/// Round 32 T1 (owner, 2026-12-06): the TV app's sign-in wiring (D458–D460): the phone's address rules and consent,
/// the TV's own Keychain, and the model's sign-in and sign-out. A loopback-free in-process transport; nothing leaves
/// the process.

/// Answers ping and login like Navidrome; records every request.
private final class FakeNavidrome: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { seen } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        let url = try #require(request.url)
        let body: String
        if url.path.hasSuffix("/auth/login") {
            body = #"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"s","subsonicToken":"t","token":"jwt","username":"jordan"}"#
        } else {
            body = #"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true}}"#
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))
        return (Data(body.utf8), response)
    }
}

/// R32T01 fix round 1 (M5): a session store whose delete fails while `refuse` is set (the Keychain refusing).
private final class RefusingClearStore: TVSessionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: TVSavedSession?
    private var refusing = false
    private var clearCount = 0
    var refuse: Bool {
        get { lock.withLock { refusing } }
        set { lock.withLock { refusing = newValue } }
    }
    var clears: Int { lock.withLock { clearCount } }
    func save(_ session: TVSavedSession) throws { lock.withLock { saved = session } }
    func load() -> TVSavedSession? { lock.withLock { saved } }
    func clear() throws {
        try lock.withLock {
            clearCount += 1
            if refusing { throw KeychainError(status: errSecInteractionNotAllowed) }
            saved = nil
        }
    }
}

@MainActor
@Suite struct TVSetupTests {
    private func defaults() -> UserDefaults {
        let name = "tv-setup-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func store() -> TVSessionStore {
        let s = TVSessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tv.tests.\(UUID().uuidString)"))
        try? s.clear()
        return s
    }

    /// The phone's rules: a public plain-http address needs consent until granted; home and Tailscale never do; no
    /// scheme means https for a public name.
    @Test func phoneRulesDecideConsent() {
        let consent = PlainHTTPConsent(defaults: defaults())
        let rules = TVAddressRules.phone(consent: consent)
        let publicHTTP = URL(string: "http://music.example:4533")!
        #expect(rules.needsConsent(publicHTTP, .navidrome))
        #expect(!rules.needsConsent(URL(string: "http://nas.local:4533")!, .navidrome))
        #expect(!rules.needsConsent(URL(string: "http://100.64.0.7:4533")!, .navidrome))
        #expect(!rules.needsConsent(URL(string: "https://music.example")!, .navidrome))
        #expect(rules.check("music.example") == .url(URL(string: "https://music.example")!))
        #expect(rules.check("jordan:pw@music.example") == .containsCredentials)
        consent.grant([publicHTTP])
        #expect(!rules.needsConsent(publicHTTP, .navidrome))
    }

    /// The TV's Keychain keeps the whole session and forgets it on clear.
    @Test func sessionStoreRoundTrips() throws {
        let s = store()
        #expect(s.load() == nil)
        let saved = TVSavedSession(source: .aurral, endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                                   credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"))
        try s.save(saved)
        let loaded = try #require(s.load())
        #expect(loaded.source == .aurral)
        #expect(loaded.endpoint.bases == saved.endpoint.bases)
        #expect(loaded.credentials.username == "jordan")
        try s.clear()
        #expect(s.load() == nil)
    }

    /// Signing in on the model: consent first for a public plain-http address (nothing sent), then signed in and
    /// saved; signing out forgets it. A saved sign-in opens the library at the next launch.
    @Test func modelSignsInAndOut() async throws {
        let transport = FakeNavidrome(), s = store(), d = defaults()
        let model = TVModel(store: s, transport: transport, defaults: d)
        #expect(model.phase == .signedOut)
        let form = TVSignInForm(source: .navidrome, address: "http://music.example:4533", username: "jordan",
                                password: "test-password-not-real")
        await #expect(throws: TVSignInError.consentRequired([URL(string: "http://music.example:4533")!])) {
            try await model.signIn(form)
        }
        #expect(transport.requests.isEmpty)
        #expect(model.phase == .signedOut)

        model.allowPlainHTTP([URL(string: "http://music.example:4533")!])
        try await model.signIn(form)
        #expect(model.phase == .signedIn)
        #expect(model.library.client != nil)
        #expect(s.load()?.credentials.username == "jordan")

        let relaunched = TVModel(store: s, transport: transport, defaults: d)
        #expect(relaunched.phase == .signedIn)

        model.signOut()
        #expect(model.phase == .signedOut)
        #expect(s.load() == nil)
        #expect(model.library.client == nil)
    }

    /// R32T01 fix round 1 (M1; D460): consent is per secret, as on the phone (`aurralAllows`, Z1 fix M1). A yes given
    /// for Navidrome on an address doesn't let the Aurral library's sign-in to it skip the question; "Send Anyway" on
    /// the Aurral sign-in grants both lists (the phone's keys, the TV's own UserDefaults).
    @Test func aurralSignInNeedsItsOwnConsent() async throws {
        let transport = FakeNavidrome(), d = defaults()
        let publicHTTP = URL(string: "http://music.example:4533")!
        let consent = PlainHTTPConsent(defaults: d)
        consent.grant([publicHTTP])
        let rules = TVAddressRules.phone(consent: consent)
        #expect(!rules.needsConsent(publicHTTP, .navidrome))
        #expect(rules.needsConsent(publicHTTP, .aurral))
        #expect(!rules.needsConsent(URL(string: "http://nas.local:4533")!, .aurral))

        let model = TVModel(store: store(), transport: transport, defaults: d)
        let form = TVSignInForm(source: .aurral, address: publicHTTP.absoluteString, username: "jordan",
                                password: "test-password-not-real")
        await #expect(throws: TVSignInError.consentRequired([publicHTTP])) { try await model.signIn(form) }
        #expect(transport.requests.isEmpty)

        model.allowPlainHTTP([publicHTTP])
        #expect(!rules.needsConsent(publicHTTP, .aurral))
        #expect(d.stringArray(forKey: "magpie.plainHTTPConsent.aurralPassword") == ["http://music.example:4533"])
    }

    /// R32T01 fix round 1 (M1): "Send Anyway" on a Navidrome sign-in grants Navidrome's list only.
    @Test func navidromeSendAnywayLeavesAurralAsking() async throws {
        let d = defaults(), publicHTTP = URL(string: "http://music.example:4533")!
        let model = TVModel(store: store(), transport: FakeNavidrome(), defaults: d)
        await #expect(throws: TVSignInError.consentRequired([publicHTTP])) {
            try await model.signIn(TVSignInForm(source: .navidrome, address: publicHTTP.absoluteString, username: "jordan",
                                                password: "test-password-not-real"))
        }
        model.allowPlainHTTP([publicHTTP])
        let rules = TVAddressRules.phone(consent: PlainHTTPConsent(defaults: d))
        #expect(!rules.needsConsent(publicHTTP, .navidrome))
        #expect(rules.needsConsent(publicHTTP, .aurral))
    }

    /// R32T01 fix round 1 (M5; D459): a sign-out whose Keychain delete fails still shows signed out, and the next
    /// launch finishes the clear instead of restoring the old sign-in.
    @Test func failedSignOutIsFinishedAtNextLaunch() async throws {
        let s = RefusingClearStore(), d = defaults()
        try s.save(TVSavedSession(source: .navidrome, endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                                  credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real")))
        let model = TVModel(store: s, transport: FakeNavidrome(), defaults: d)
        #expect(model.phase == .signedIn)
        s.refuse = true
        model.signOut()
        #expect(model.phase == .signedOut)
        #expect(s.load() != nil)

        let stillRefusing = TVModel(store: s, transport: FakeNavidrome(), defaults: d)
        #expect(stillRefusing.phase == .signedOut)
        s.refuse = false
        let relaunched = TVModel(store: s, transport: FakeNavidrome(), defaults: d)
        #expect(relaunched.phase == .signedOut)
        #expect(s.load() == nil)
        #expect(s.clears == 3)
    }

    /// PD13: the TV streams at Original until the owner picks a preset.
    @Test func streamingQualityDefaultsToOriginal() {
        let model = TVModel(store: store(), transport: FakeNavidrome(), defaults: defaults())
        #expect(model.settings.streamingQuality == .original)
        #expect(model.nowPlaying.quality.value == .original)
        model.settings.streamingQuality = .allCases.first { $0 != .original } ?? .original
        #expect(model.nowPlaying.quality.value == model.settings.streamingQuality)
    }
}
