import Foundation
import Testing
import os
import MagpieCore
import MagpieTestSupport
@testable import HubKit

/// Round 43 I1 (owner, 2026-12-18; D653): in Magpie server mode every request goes to the Magpie server, carrying the
/// device's bearer and none of the clients' own credentials; anything else is refused before it is sent.
@Suite struct HubTransportTests {
    static let hub = URL(string: "https://music.example")!
    static let token = "mgpd_" + String(repeating: "T", count: 43)
    static let credential = HubCredential(base: hub, token: token)

    static func request(_ url: String, method: String = "GET", headers: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        // G1 allowlist: hub transport test (handed to MockTransport; nothing leaves the process)
        r.httpMethod = method
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    @Test func stripsClientCredentialsAndAddsBearer() async throws {
        let inner = MockTransport()
        inner.stub(pathSuffix: "/rest/getAlbum", body: Data("{}".utf8))
        let t = HubTransport(inner, credential: Self.credential)
        let sent = Self.request("https://music.example/hub/navidrome/rest/getAlbum?id=1&u=jordan&t=abc&s=salt", headers: [
            "Authorization": "Bearer magpie.hub.session", "Cookie": "audiomuse_jwt=a.b.c", "X-Api-Key": "magpie-hub-1",
            "x-api-key": "lower", "X-API-Key": "slskd", "X-ND-Authorization": "Bearer jwt", "X-Magpie-AM-Session": "a.b.c",
            "Accept": "application/json",
        ])
        _ = try await t.send(sent)
        let got = try #require(inner.requests.first)
        #expect(got.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.token)")
        for name in ["Cookie", "X-Api-Key", "X-ND-Authorization", "X-Magpie-AM-Session"] {
            #expect(got.value(forHTTPHeaderField: name) == nil, "\(name)")
        }
        #expect(got.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(got.httpShouldHandleCookies == false)
        // The URL is left alone (the server strips u, t, s on a bearer's request).
        #expect(got.url == sent.url)
        #expect(got.value(forHTTPHeaderField: "X-Magpie-Client") == nil)
        // Fix round 1 (M1): a password, key or token in the query never reaches the server; `u`, `t`, `s` stay (the
        // server strips them on a bearer's request, and they are the library-key token on a media read).
        let keyed = Self.request("https://music.example/hub/navidrome/rest/getAlbum?id=1&u=jordan&t=abc&s=salt&p=pw&apiKey=k&JWT=j&Token=x&p")
        _ = try await t.send(keyed)
        let cleaned = try #require(inner.requests.last?.url)
        let names = (URLComponents(url: cleaned, resolvingAgainstBaseURL: false)?.queryItems ?? []).map(\.name)
        #expect(names == ["id", "u", "t", "s"])
        #expect(cleaned.absoluteString == "https://music.example/hub/navidrome/rest/getAlbum?id=1&u=jordan&t=abc&s=salt")
        _ = try await t.send(keyed, maxBytes: 1024)
        #expect(inner.requests.last?.url == cleaned)
        inner.stub(pathSuffix: "/hub/api/me", status: 200)
        // The hub's origin is scheme, host (any case) and port, default ports filled in.
        _ = try await t.send(Self.request("https://MUSIC.example:443/hub/api/me"))
        #expect(inner.requests.count == 4)
        // The capped send is wrapped the same way.
        _ = try await t.send(Self.request("https://music.example/hub/navidrome/rest/getAlbum", headers: ["Cookie": "x"]), maxBytes: 1024)
        #expect(inner.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.token)")
        #expect(inner.requests.last?.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func refusesOffHubURLsWhileActive() async throws {
        let inner = MockTransport()
        let t = HubTransport(inner, credential: Self.credential)
        for url in ["http://music.example/hub/api/me", "https://music.example:8443/hub/api/me", "https://nas.local/rest/ping",
                    "https://api.listenbrainz.org/1/validate-token", "https://musicbrainz.org/ws/2/recording",
                    "https://coverartarchive.org/release/x/front-250", "https://jordan:pw@music.example/hub/api/me",
                    "https://music.example.evil.example/hub/api/me"] {
            await #expect(throws: HubError.offHub, "\(url)") { _ = try await t.send(Self.request(url)) }
            await #expect(throws: HubError.offHub, "\(url)") { _ = try await t.send(Self.request(url), maxBytes: 10) }
        }
        #expect(inner.requests.isEmpty)
        // A hub on a path and a port is matched by origin.
        let other = HubTransport(inner, credential: HubCredential(base: URL(string: "http://nas.local:8080/magpie")!, token: Self.token))
        inner.stub(pathSuffix: "/me", status: 200)
        _ = try await other.send(Self.request("http://NAS.local:8080/magpie/hub/api/me"))
        await #expect(throws: HubError.offHub) { _ = try await other.send(Self.request("http://nas.local/magpie/hub/api/me")) }
        #expect(inner.requests.count == 1)
    }

    @Test func passesThroughWhileInactive() async throws {
        let inner = MockTransport()
        inner.stub(pathSuffix: "/1/validate-token", body: Data("{}".utf8))
        let t = HubTransport(inner)
        #expect(t.credential == nil)
        let sent = Self.request("https://api.listenbrainz.org/1/validate-token", method: "POST",
                                headers: ["Authorization": "Token lb-token", "Cookie": "c=1"])
        _ = try await t.send(sent)
        _ = try await t.send(sent, maxBytes: 100)
        #expect(inner.requests == [sent, sent])
        // Set, then cleared, at run time.
        t.setCredential(Self.credential)
        await #expect(throws: HubError.offHub) { _ = try await t.send(sent) }
        t.setCredential(nil)
        _ = try await t.send(sent)
        #expect(inner.requests.count == 3 && inner.requests.last == sent)
    }

    @Test func signedOutCalledOncePerCredential() async throws {
        let inner = MockTransport()
        inner.stub(pathSuffix: "/hub/api/me", status: 401, body: Data("{\"magpieHubError\":\"signed_out\"}".utf8),
                   headers: ["X-Magpie-Hub-Error": "signed_out", "X-Magpie-Refusal": "1"])
        inner.stub(pathSuffix: "/hub/navidrome/rest/ping", status: 401,
                   headers: ["X-Magpie-Hub-Error": "service_sign_in_refused"])
        let calls = OSAllocatedUnfairLock(initialState: [HubCredential]())
        let t = HubTransport(inner, credential: Self.credential)
        t.setOnSignedOut { credential in calls.withLock { $0.append(credential) } }
        _ = try await t.send(Self.request("https://music.example/hub/navidrome/rest/ping"))
        #expect(calls.withLock { $0 }.isEmpty)
        for _ in 0..<3 { _ = try await t.send(Self.request("https://music.example/hub/api/me")) }
        _ = try await t.send(Self.request("https://music.example/hub/api/me"), maxBytes: 1024)
        #expect(calls.withLock { $0 } == [Self.credential])
        // A new sign-in is told again when it ends.
        let next = HubCredential(base: Self.hub, token: "mgpd_" + String(repeating: "N", count: 43))
        t.setCredential(next)
        _ = try await t.send(Self.request("https://music.example/hub/api/me"))
        _ = try await t.send(Self.request("https://music.example/hub/api/me"))
        #expect(calls.withLock { $0 } == [Self.credential, next])
        // Concurrent answers still tell it once.
        let last = HubCredential(base: Self.hub, token: "mgpd_" + String(repeating: "L", count: 43))
        t.setCredential(last)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<20 { group.addTask { _ = try? await t.send(Self.request("https://music.example/hub/api/me")) } }
        }
        #expect(calls.withLock { $0 }.filter { $0 == last }.count == 1)
    }

    @Test func writesCarryMagpieClient() async throws {
        let inner = MockTransport()
        let t = HubTransport(inner, credential: Self.credential)
        for method in ["POST", "PUT", "DELETE", "PATCH", "HEAD"] {
            _ = try await t.send(Self.request("https://music.example/hub/lidarr/api/v1/command", method: method))
            #expect(inner.requests.last?.value(forHTTPHeaderField: "X-Magpie-Client") == "1", "\(method)")
        }
        _ = try await t.send(Self.request("https://music.example/hub/lidarr/api/v1/system/status"))
        #expect(inner.requests.last?.value(forHTTPHeaderField: "X-Magpie-Client") == nil)
    }

    /// Fix round 1 (M2): a token not in Magpie's shape is never put in a header: the transport holds no credential and
    /// refuses to send anything (it never falls back to sending directly) until a good one or none is set.
    @Test func aBadTokenSendsNothing() async throws {
        let inner = MockTransport()
        for bad in ["", "Bearer x", "mgpd_short", "mgpd_" + String(repeating: "a", count: 42) + "\n", "mgpl_" + String(repeating: "a", count: 43)] {
            let t = HubTransport(inner, credential: HubCredential(base: Self.hub, token: bad))
            #expect(t.credential == nil)
            await #expect(throws: HubError.signedOut) { _ = try await t.send(Self.request("https://music.example/hub/api/me")) }
            await #expect(throws: HubError.signedOut) { _ = try await t.send(Self.request("https://api.listenbrainz.org/1/x"), maxBytes: 9) }
            let later = HubTransport(inner)
            later.setCredential(HubCredential(base: Self.hub, token: bad))
            #expect(later.credential == nil)
            await #expect(throws: HubError.signedOut) { _ = try await later.send(Self.request("https://nas.local/rest/ping")) }
            later.setCredential(Self.credential)
            #expect(later.credential == Self.credential)
        }
        #expect(inner.requests.isEmpty)
        let cleared = HubTransport(inner, credential: HubCredential(base: Self.hub, token: "nope"))
        cleared.setCredential(nil)
        _ = try await cleared.send(Self.request("https://nas.local/rest/ping"))
        #expect(inner.requests.count == 1)
    }

    @Test func credentialDescriptionHidesTheToken() {
        #expect(!"\(Self.credential)".contains(Self.token))
        #expect(!String(reflecting: Self.credential).contains(Self.token))
        #expect(!String(describing: Mirror(reflecting: Self.credential).children.map(\.value)).contains(Self.token))
    }
}
