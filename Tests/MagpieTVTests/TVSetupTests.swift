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
        s.clear()
        return s
    }

    /// The phone's rules: a public plain-http address needs consent until granted; home and Tailscale never do; no
    /// scheme means https for a public name.
    @Test func phoneRulesDecideConsent() {
        let consent = PlainHTTPConsent(defaults: defaults())
        let rules = TVAddressRules.phone(consent: consent)
        let publicHTTP = URL(string: "http://music.example:4533")!
        #expect(rules.needsConsent(publicHTTP))
        #expect(!rules.needsConsent(URL(string: "http://nas.local:4533")!))
        #expect(!rules.needsConsent(URL(string: "http://100.64.0.7:4533")!))
        #expect(!rules.needsConsent(URL(string: "https://music.example")!))
        #expect(rules.check("music.example") == .url(URL(string: "https://music.example")!))
        #expect(rules.check("jordan:pw@music.example") == .containsCredentials)
        consent.grant([publicHTTP])
        #expect(!rules.needsConsent(publicHTTP))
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
        s.clear()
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

    /// PD13: the TV streams at Original until the owner picks a preset.
    @Test func streamingQualityDefaultsToOriginal() {
        let model = TVModel(store: store(), transport: FakeNavidrome(), defaults: defaults())
        #expect(model.settings.streamingQuality == .original)
        #expect(model.nowPlaying.quality.value == .original)
        model.settings.streamingQuality = .allCases.first { $0 != .original } ?? .original
        #expect(model.nowPlaying.quality.value == model.settings.streamingQuality)
    }
}
