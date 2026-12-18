import Foundation
import HubKit
import MagpieCore
import MagpieTestSupport
import Testing
@testable import TVCore

/// Round 43 I4 (owner, 2026-12-18; D675, D676): the Apple TV's typed sign-in to a Magpie server (D-P19): the address
/// rules and plain-http consent as the TV's other sign-ins, the password sent only after `info` proves the address,
/// device kind `tv`, and nothing kept until the server took it. Everything runs against `StubHub`; nothing leaves the
/// process.

/// The TV's address rules reduced for the package (as `TVSessionTests`): a plain-http host that isn't `nas.local`,
/// `127.0.0.1` or `100.64.x.x` is public.
func tvHubRules() -> TVAddressRules {
    TVAddressRules(
        check: { text in
            let t = text.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return .invalid }
            if t.contains("@") { return .containsCredentials }
            guard let url = URL(string: t.contains("://") ? t : "https://" + t), url.host != nil else { return .invalid }
            return .url(url)
        },
        needsConsent: { _, _ in false })
}

/// Plain http to a host that isn't at home, without a yes in `granted`.
func tvHubConsent(granted: Set<String> = []) -> @Sendable (URL) -> Bool {
    { url in
        guard url.scheme == "http", let host = url.host else { return false }
        let isPrivate = host == "nas.local" || host == "127.0.0.1" || host.hasPrefix("100.64.")
        return !isPrivate && !granted.contains(host)
    }
}

@Suite struct TVHubSignInTests {
    /// The source picker's three choices, Magpie server last, in §6's words; only Magpie server is a hub sign-in.
    @Test func offersMagpieServer() {
        #expect(TVSignInChoice.allCases.map(\.title) == ["Navidrome", "Aurral", "Magpie server"])
        #expect(TVSignInChoice.magpieServer.source == nil)
        #expect(TVSignInChoice.navidrome.source == .navidrome && TVSignInChoice.aurral.source == .aurral)
        #expect(TVHubCopy.firstRunLine == "Sign in once and your music is ready.")
        #expect(TVHubCopy.heading == "Sign in to your Magpie server")
        #expect(TVHubCopy.footer == "Your Magpie server keeps the sign-ins for your music, so you don't enter them here.")
    }

    /// `info` is asked first; the password goes only in the device sign-in after it, as kind `tv`; a server that isn't
    /// ready (or isn't a Magpie server) never sees the password.
    @Test func passwordOnlyAfterInfo() async throws {
        let stub = StubHub()
        stub.setUpstream(.navidrome, base: URL(string: "http://nas.local:4533")!, transport: MockTransport(),
                         signIn: .password(username: "jordan", password: "nd-secret"))
        let signIn = TVHubSignIn(transport: stub, rules: tvHubRules(), needsConsent: tvHubConsent(), deviceName: "Living Room")
        let form = TVHubForm(address: "https://music.example", username: "jordan", password: StubHub.defaultPassword)
        let result = try await signIn.signIn(form)
        let paths = stub.requests.map { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" }
        #expect(paths == ["GET /hub/api/info", "POST /hub/api/devices"])
        let body = try #require(try JSONSerialization.jsonObject(with: stub.requests[1].httpBody ?? Data()) as? [String: String])
        #expect(body["deviceKind"] == "tv" && body["deviceName"] == "Living Room" && body["password"] == StubHub.defaultPassword)
        #expect(stub.requests[0].httpBody == nil)
        #expect(String(decoding: try JSONSerialization.data(withJSONObject: stub.requests[0].allHTTPHeaderFields ?? [:]), as: UTF8.self)
            .contains(StubHub.defaultPassword) == false)
        #expect(result.base == URL(string: "https://music.example")!)
        #expect(result.username == "jordan")
        #expect(HubTokens.isDeviceToken(result.credential.deviceToken) && HubTokens.isLibraryKey(result.credential.libraryKey))
        #expect(result.account.service(.navidrome).state == .ready)

        // Not set up yet: info says so, and nothing else is sent.
        let empty = StubHub()
        empty.setState("setup")
        await #expect(throws: HubError.setupNeeded) {
            _ = try await TVHubSignIn(transport: empty, rules: tvHubRules(), needsConsent: tvHubConsent(), deviceName: "TV")
                .signIn(form)
        }
        #expect(empty.requests.map { $0.url?.path } == ["/hub/api/info"])

        // A Navidrome at the address: not a Magpie server; the password never leaves.
        let navidrome = MockTransport()
        navidrome.stub(pathSuffix: "/hub/api/info", status: 404, body: Data("<html></html>".utf8))
        await #expect(throws: HubError.notMagpie) {
            _ = try await TVHubSignIn(transport: navidrome, rules: tvHubRules(), needsConsent: tvHubConsent(), deviceName: "TV")
                .signIn(form)
        }
        #expect(navidrome.requests.count == 1 && navidrome.requests[0].httpBody == nil)
        #expect(TVHubCopy.message(for: HubError.notMagpie, address: form.address)
                == "That address isn't a Magpie server. Check it and try again.")
        #expect(TVHubCopy.message(for: HubError.setupNeeded, address: form.address)
                == "This Magpie server has no accounts yet. Open it in a browser to create the first one.")
        #expect(TVHubCopy.message(for: HubError.wrongSignIn, address: form.address) == "That username and password didn't work.")
        #expect(TVHubCopy.message(for: HubError.passwordChangeRequired, address: form.address)
                == "Choose a new password on your Magpie server first, then sign in here.")
    }

    /// Plain http to a public address asks first ("Send Anyway"): nothing at all is sent until the owner says yes. A
    /// home address never asks. The form's own checks come first.
    @Test func plainHttpPublicAsksFirst() async throws {
        let base = URL(string: "http://music.example:8080")!
        let stub = StubHub(base: base)
        let form = TVHubForm(address: "http://music.example:8080", username: "jordan", password: StubHub.defaultPassword)
        await #expect(throws: TVSignInError.consentRequired([base])) {
            _ = try await TVHubSignIn(transport: stub, rules: tvHubRules(), needsConsent: tvHubConsent(), deviceName: "TV")
                .signIn(form)
        }
        #expect(stub.requests.isEmpty)
        _ = try await TVHubSignIn(transport: stub, rules: tvHubRules(), needsConsent: tvHubConsent(granted: ["music.example"]),
                                  deviceName: "TV").signIn(form)
        #expect(stub.activeDevices == 1)

        let home = StubHub(base: URL(string: "http://nas.local:8080")!)
        _ = try await TVHubSignIn(transport: home, rules: tvHubRules(), needsConsent: tvHubConsent(), deviceName: "TV")
            .signIn(TVHubForm(address: "http://nas.local:8080", username: "jordan", password: StubHub.defaultPassword))
        #expect(home.activeDevices == 1)

        let quiet = StubHub()
        let signIn = TVHubSignIn(transport: quiet, rules: tvHubRules(), needsConsent: tvHubConsent(), deviceName: "TV")
        await #expect(throws: TVSignInError.noAddress) { _ = try await signIn.signIn(TVHubForm(address: " ", username: "j", password: "p")) }
        await #expect(throws: TVSignInError.credentialsInAddress) {
            _ = try await signIn.signIn(TVHubForm(address: "jordan:pw@music.example", username: "j", password: "p"))
        }
        await #expect(throws: TVSignInError.missingCredentials) {
            _ = try await signIn.signIn(TVHubForm(address: "https://music.example", username: "jordan", password: ""))
        }
        #expect(quiet.requests.isEmpty)
    }
}
