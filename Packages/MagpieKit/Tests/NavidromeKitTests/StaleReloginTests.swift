import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
import os
@testable import NavidromeKit

/// Round 45 NT (Android port review, 2026-12-22): pins the stale-generation skip in `singleFlightLogin`
/// (`generation > stale && login != nil`). `concurrent401sLoginOnce` holds the login until every 401 has arrived, so
/// single-flight alone passes it; here a 401 reaches a request only after somebody else's re-login has finished.
@Suite struct StaleReloginTests {
    /// Holds the 401 of the request with `offset=1` (B) until A's retry arrives: A sends it only after its re-login has
    /// finished and the session is updated, so B's 401 is then processed under a stale generation with a newer login.
    private final class HeldSecondTransport: HTTPTransport, @unchecked Sendable {
        let inner: MockTransport
        let aRetried = OSAllocatedUnfairLock(initialState: false)
        let firstSeen = OSAllocatedUnfairLock(initialState: Set<String>())
        init(inner: MockTransport) { self.inner = inner }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let isList = request.url?.path.hasSuffix("/rest/getAlbumList2") == true
            let offset = queryValue(request, "offset") ?? ""
            let first = isList && firstSeen.withLock { $0.insert(offset).inserted }
            if first {
                if offset == "1" {   // B: its 401 is processed only once A has re-logged in
                    let deadline = ContinuousClock.now + .seconds(10)
                    while !aRetried.withLock({ $0 }), ContinuousClock.now < deadline {
                        await Task.yield()
                    }
                }
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
            if isList, offset == "0" { aRetried.withLock { $0 = true } }
            return try await inner.send(request)
        }
        func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) { try await send(request) }
    }

    @Test func staleGenerationSkipsASecondRelogin() async throws {
        let mock = MockTransport()
        _ = makeClient(transport: mock)   // stubs ping + login on the shared mock
        mock.stub(pathSuffix: "/rest/getAlbumList2", body: Fixtures.data("getAlbumList2"))
        let transport = HeldSecondTransport(inner: mock)
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [testBase]), credentials: testCredentials,
                                     transport: transport)
        _ = try await client.connect()   // generation 1
        func logins() -> Int { mock.requests.filter { $0.url?.path.hasSuffix("/auth/login") == true }.count }
        #expect(logins() == 1)
        async let a = client.albumList(.newest, size: 50, offset: 0).count
        async let b = client.albumList(.newest, size: 50, offset: 1).count
        let (ca, cb) = try await (a, b)
        #expect(ca == 7 && cb == 7)   // B retried with the session A's re-login made
        #expect(logins() == 2, "connect + A's re-login; B's stale 401 must not log in a third time")
    }

    /// No newer login exists (the request failed under the current generation): the stale check must not skip.
    @Test func aStaleCheckWithoutANewerLoginStillLogsIn() async throws {
        let (client, transport) = makeClient()
        let first = OSAllocatedUnfairLock(initialState: true)
        transport.stub(pathSuffix: "/rest/getAlbumList2") { _ in
            let wasFirst = first.withLock { v -> Bool in defer { v = false }; return v }
            return wasFirst ? .init(status: 401, body: Data(), headers: [:])
                            : .init(status: 200, body: Fixtures.data("getAlbumList2"), headers: [:])
        }
        _ = try await client.connect()
        #expect(try await client.albumList(.newest, size: 50, offset: 0).count == 7)
        #expect(transport.requests.filter { $0.url?.path.hasSuffix("/auth/login") == true }.count == 2)
    }

    /// A connect that failed leaves no login; the next request logs in rather than being skipped.
    @Test func aRequestAfterAFailedConnectStillLogsIn() async throws {
        let transport = MockTransport()
        let firstLogin = OSAllocatedUnfairLock(initialState: true)
        transport.stub(method: "POST", pathSuffix: "/auth/login") { _ in
            let wasFirst = firstLogin.withLock { v -> Bool in defer { v = false }; return v }
            return wasFirst ? .init(status: 500, body: Data(), headers: [:])
                            : .init(status: 200, body: Fixtures.data("login"), headers: [:])
        }
        let (client, _) = makeClient(transport: transport)   // its own login stub comes second, so never wins
        transport.stub(pathSuffix: "/rest/getAlbumList2", body: Fixtures.data("getAlbumList2"))
        await #expect(throws: (any Error).self) { try await client.connect() }
        #expect(try await client.albumList(.newest, size: 50, offset: 0).count == 7)
    }
}
