import Foundation
import Testing
import os
import MagpieCore
import MagpieTestSupport
@testable import HubKit

/// Round 43 I1 (owner, 2026-12-18; D652): the sign-in client. Nothing but `info()` is sent until the address has
/// answered as a Magpie server speaking api 1; the password goes only in the sign-in's body.
@Suite struct HubClientTests {
    static let base = URL(string: "https://music.example")!

    static func hub(info: Data? = nil, infoStatus: Int = 200, infoHeaders: [String: String] = [:]) throws -> MockTransport {
        let t = MockTransport()
        t.stub(pathSuffix: "/hub/api/info", status: infoStatus, body: try info ?? HubFixtures.data("info.json"), headers: infoHeaders)
        t.stub(method: "POST", pathSuffix: "/hub/api/devices", status: 201, body: try HubFixtures.data("devices-sign-in.json"))
        t.stub(pathSuffix: "/hub/api/me", body: try HubFixtures.data("me.json"))
        t.stub(method: "DELETE", pathSuffix: "/hub/api/devices/current", status: 204)
        return t
    }

    static func info(state: String = "ready", api: Int = 1) -> Data {
        Data("{\"magpie\":\"hub\",\"api\":\(api),\"state\":\"\(state)\",\"directSignIn\":true}".utf8)
    }

    func signIn(_ client: HubClient) async throws -> HubSignIn {
        try await client.signIn(username: "jordan", password: "test-password-not-real", deviceName: "iPhone", deviceKind: .iphone)
    }

    @Test func infoBeforeAnyPassword() async throws {
        // Something else answers 200 at the address: the password never leaves.
        let other = try Self.hub(info: Data("{\"status\":\"ok\"}".utf8))
        await #expect(throws: HubError.notMagpie) { try await signIn(HubClient(base: Self.base, transport: other)) }
        #expect(other.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } == ["GET /hub/api/info"])
        #expect(other.requests.allSatisfy { $0.httpBody == nil })
        // An HTML page, a 404: not a Magpie server either.
        for (body, status) in [(Data("<html></html>".utf8), 200), (Data(), 404)] {
            let t = try Self.hub(info: body, infoStatus: status)
            await #expect(throws: HubError.notMagpie) { try await signIn(HubClient(base: Self.base, transport: t)) }
            #expect(t.requests.count == 1)
        }
        // A Magpie server: info first, once, then the sign-in; me() asks nothing more of info.
        let t = try Self.hub()
        let client = HubClient(base: Self.base, transport: t)
        _ = try await signIn(client)
        _ = try await client.me()
        #expect(t.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
                == ["GET /hub/api/info", "POST /hub/api/devices", "GET /hub/api/me"])
        // me() on a fresh client proves the address first too.
        let fresh = try Self.hub()
        _ = try await HubClient(base: Self.base, transport: fresh, deviceToken: "mgpd_" + String(repeating: "a", count: 43)).me()
        #expect(fresh.requests.first?.url?.path == "/hub/api/info")
    }

    @Test func signInGivesTheDeviceCredential() async throws {
        let t = try Self.hub()
        let answer = try await signIn(HubClient(base: Self.base, transport: t))
        #expect(answer.credential.deviceId == "d_0f3a9c1e7b2d4a60")
        #expect(answer.credential.deviceToken.hasPrefix("mgpd_"))
        #expect(answer.credential.libraryKey.hasPrefix("mgpl_"))
        #expect(answer.me.user.username == "jordan")
        let post = try #require(t.requests.last)
        #expect(post.url?.absoluteString == "https://music.example/hub/api/devices")
        #expect(post.value(forHTTPHeaderField: "X-Magpie-Client") == "1")
        #expect(post.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(post.value(forHTTPHeaderField: "Authorization") == nil)
        let sentBody = try #require(post.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sentBody) as? [String: String])
        #expect(body == ["username": "jordan", "password": "test-password-not-real", "deviceName": "iPhone", "deviceKind": "iphone"])
        // The password is never in the URL, and the credential never prints its secrets.
        #expect(post.url?.query == nil)
        #expect(!"\(answer.credential)".contains(answer.credential.deviceToken))
        #expect(!String(reflecting: answer.credential).contains(answer.credential.libraryKey))
    }

    @Test func newerServerSaysSo() async throws {
        let t = try Self.hub(info: Self.info(api: 2))
        await #expect(throws: HubError.newerServer) { try await signIn(HubClient(base: Self.base, transport: t)) }
        #expect(t.requests.count == 1)
    }

    @Test func misdirectedHostSaysSo() async throws {
        let t = try Self.hub(info: Data(), infoStatus: 421, infoHeaders: ["X-Magpie-Refusal": "1"])
        await #expect(throws: HubError.misdirected) { try await signIn(HubClient(base: Self.base, transport: t)) }
        #expect(t.requests.count == 1)
    }

    @Test func serverStatesSaySo() async throws {
        for (state, error) in [("setup", HubError.setupNeeded), ("off", .hubOff), ("unavailable", .unavailable), ("later", .unavailable)] {
            let t = try Self.hub(info: Self.info(state: state))
            await #expect(throws: error) { try await signIn(HubClient(base: Self.base, transport: t)) }
            #expect(t.requests.count == 1, "\(state)")
        }
    }

    @Test func refusalsSaySo() async throws {
        let cases: [(String, Int, [String: String], HubError)] = [
            ("error-wrong-sign-in.json", 401, [:], .wrongSignIn),
            ("error-password-change-required.json", 403, [:], .passwordChangeRequired),
            ("error-busy.json", 429, ["Retry-After": "30"], .busy(retryAfter: 30)),
            ("error-hub-unavailable.json", 503, [:], .unavailable),
        ]
        for (name, status, headers, error) in cases {
            let t = MockTransport()
            t.stub(pathSuffix: "/hub/api/info", body: Self.info())
            t.stub(method: "POST", pathSuffix: "/hub/api/devices", status: status, body: try HubFixtures.data(name), headers: headers)
            await #expect(throws: error) { try await signIn(HubClient(base: Self.base, transport: t)) }
        }
        // Unreachable, and an answer too big to be one.
        let down = MockTransport()
        down.stub(pathSuffix: "/hub/api/info") { _ in throw URLError(.cannotConnectToHost) }
        await #expect(throws: HubError.transport(.unreachable)) { try await HubClient(base: Self.base, transport: down).info() }
        let slow = MockTransport()
        slow.stub(pathSuffix: "/hub/api/info") { _ in throw URLError(.timedOut) }
        await #expect(throws: HubError.transport(.timedOut)) { try await HubClient(base: Self.base, transport: slow).info() }
        let big = MockTransport()
        big.stub(pathSuffix: "/hub/api/info", body: Data(count: HubContract.maxAnswerBytes + 1))
        await #expect(throws: HubError.badAnswer) { try await HubClient(base: Self.base, transport: big).info() }
        // An address that isn't a web address sends nothing.
        let none = MockTransport()
        await #expect(throws: HubError.notMagpie) { try await HubClient(base: URL(string: "ftp://music.example")!, transport: none).info() }
        #expect(none.requests.isEmpty)
    }

    /// Fix round 1 (M3): a sign-out with no device token to send says so, and sends nothing.
    @Test func signOutNeedsADeviceToken() async throws {
        let t = try Self.hub()
        for client in [HubClient(base: Self.base, transport: t), HubClient(base: Self.base, transport: t, deviceToken: "not-a-token")] {
            await #expect(throws: HubError.signedOut) { try await client.signOut() }
        }
        #expect(t.requests.isEmpty)
    }

    /// Fix round 1 (M4): only the proof (a Magpie server, api 1) is kept; each sign-in reads the server's state afresh.
    @Test func signInReadsTheStateAfresh() async throws {
        let t = MockTransport()
        let reads = OSAllocatedUnfairLock(initialState: 0)
        t.stub(pathSuffix: "/hub/api/info") { _ in
            let n = reads.withLock { $0 += 1; return $0 }
            return .init(status: 200, body: Self.info(state: n == 1 ? "setup" : "ready"))
        }
        t.stub(method: "POST", pathSuffix: "/hub/api/devices", status: 201, body: try HubFixtures.data("devices-sign-in.json"))
        let client = HubClient(base: Self.base, transport: t)
        await #expect(throws: HubError.setupNeeded) { try await signIn(client) }
        _ = try await signIn(client)
        #expect(t.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
                == ["GET /hub/api/info", "GET /hub/api/info", "POST /hub/api/devices"])
    }

    @Test func meAndSignOutCarryTheDeviceToken() async throws {
        let token = "mgpd_" + String(repeating: "Z", count: 43)
        let t = try Self.hub()
        let client = HubClient(base: Self.base, transport: t, deviceToken: token)
        let me = try await client.me()
        #expect(me.service(.lidarr).instance == "c07e2b9a51d4f368")
        try await client.signOut()
        let (get, delete) = (t.requests[1], t.requests[2])
        #expect(get.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        #expect(get.value(forHTTPHeaderField: "X-Magpie-Client") == nil)
        #expect(delete.httpMethod == "DELETE" && delete.url?.path == "/hub/api/devices/current")
        #expect(delete.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        #expect(delete.value(forHTTPHeaderField: "X-Magpie-Client") == "1")
        // Signed out already: the sign-out is done; me() says signed out.
        let gone = MockTransport()
        gone.stub(pathSuffix: "/hub/api/info", body: Self.info())
        let signedOut = try HubFixtures.data("error-signed-out.json")
        gone.stub(pathSuffix: "/hub/api/me", status: 401, body: signedOut, headers: ["X-Magpie-Hub-Error": "signed_out"])
        gone.stub(method: "DELETE", pathSuffix: "/hub/api/devices/current", status: 401, body: signedOut)
        let goneClient = HubClient(base: Self.base, transport: gone, deviceToken: token)
        await #expect(throws: HubError.signedOut) { try await goneClient.me() }
        try await goneClient.signOut()
    }
}
