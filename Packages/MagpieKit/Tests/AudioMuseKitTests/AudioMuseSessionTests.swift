import Foundation
import MagpieCore
import MagpieTestSupport
import os
import Testing
@testable import AudioMuseKit

/// A client of `stub`, and what its call failed with.
func client(_ stub: StubAudioMuse, username: String = "jordan", password: String = "test-key",
            base: String = "http://nas.local:8000", onRefused: @escaping @Sendable () -> Void = {},
            now: @escaping @Sendable () -> Date = { Date() },
            sleep: @escaping Deadline.Sleep = { try await Task.sleep(for: $0) }) -> AudioMuseClient {
    AudioMuseClient(base: URL(string: base)!, username: username, password: password, transport: stub,
                    onRefused: onRefused, now: now, sleep: sleep)
}

func failure(_ work: () async throws -> Void) async -> AudioMuseError? {
    do { try await work(); return nil } catch { return error as? AudioMuseError }
}

let ask = SimilarRequest(id: "s1", n: 24)

/// Round 41 A1 (D601): the web player's cases (its `audiomuse.test.ts`), over the stub.
@Suite struct AudioMuseSessionTests {
    static func stub(username: String? = "jordan", password: String = "test-key") -> StubAudioMuse {
        let stub = StubAudioMuse(username: username, password: password)
        stub.setSimilar(["a1"], to: "s1")
        return stub
    }

    static func cookies(_ stub: StubAudioMuse) -> [String?] {
        stub.requests.filter { $0.httpMethod == "GET" }.map { $0.value(forHTTPHeaderField: "Cookie") }
    }

    /// Waits (with a limit) until `done`.
    static func until(_ done: @Sendable () -> Bool) async {
        let limit = ContinuousClock.now + .seconds(10)
        while !done(), ContinuousClock.now < limit { await Task.yield() }
    }

    @Test func signsInOnFirstUseAndSendsTheSessionOnlyAsItsCookie() async throws {
        let stub = Self.stub(), client = client(stub)
        _ = try await client.similar(ask)
        _ = try await client.similar(ask)
        let read = "GET api/similar_tracks?item_id=s1&n=24&eliminate_duplicates=true&radius_similarity=false"
        #expect(stub.calls == ["POST auth", read, read])
        #expect(Self.cookies(stub) == ["audiomuse_jwt=head.1.sig", "audiomuse_jwt=head.1.sig"])
        let signIn = try #require(stub.requests.first)
        #expect(signIn.value(forHTTPHeaderField: "X-Requested-With") == "XMLHttpRequest")
        #expect(signIn.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(signIn.httpBody == Data(#"{"password":"test-key","user":"jordan"}"#.utf8))
        for request in stub.requests {
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            for secret in ["test-key", "jordan", "head."] { #expect(request.url?.absoluteString.contains(secret) == false) }
            #expect(!Log.describe(request).contains("head."))
        }
    }

    @Test func descriptionsHideEverything() async throws {
        let client = client(Self.stub())
        _ = try await client.similar(ask)
        var dumped = ""
        dump(client, to: &dumped)
        dump([client], to: &dumped)
        for text in [dumped, String(describing: client), String(reflecting: client), "\(AudioMuseError.needsSignIn)"] {
            for secret in ["test-key", "jordan", "head.", "nas.local"] { #expect(!text.contains(secret)) }
        }
    }

    @Test func oneRenewalForManyCalls() async throws {
        let stub = Self.stub(), client = client(stub)
        _ = try await client.similar(ask)
        stub.endSessions()
        // The sign-in is held until all eight reads have been refused, so each of them has to share it.
        stub.override { request in
            if request.httpMethod != "GET" { await Self.until { stub.refusals == 8 } }
            return nil
        }
        let counts = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<8 { group.addTask { try await client.similar(ask).count } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(counts == Array(repeating: 1, count: 8))
        #expect(stub.signIns == 2)
        #expect(stub.requests.count == 19, "the first sign-in and read, eight refused, one sign-in, eight asked again")
    }

    @Test func refusedPasswordNeverRetried() async {
        let stub = Self.stub(password: "another")
        let told = OSAllocatedUnfairLock(initialState: 0)
        let client = client(stub, onRefused: { told.withLock { $0 += 1 } })
        #expect(await !client.needsSignIn)
        await withTaskGroup(of: AudioMuseError?.self) { group in
            for _ in 0..<4 { group.addTask { await failure { _ = try await client.similar(ask) } } }
            for await error in group { #expect(error == .needsSignIn) }
        }
        #expect(await failure { _ = try await client.similar(ask) } == .needsSignIn)
        #expect(await failure { try await client.check() } == .needsSignIn)
        #expect(stub.calls == ["POST auth"])
        #expect(await client.needsSignIn)
        #expect(told.withLock { $0 } == 1)
    }

    /// The password was changed while the session was good: one try, then nothing more is asked at all.
    @Test func refusedAfterTheSessionEndedNeverRetried() async throws {
        let stub = Self.stub(), client = client(stub)
        _ = try await client.similar(ask)
        stub.endSessions()
        stub.override { $0.httpMethod == "GET" ? nil : StubAudioMuse.says(401) }
        for _ in 0..<2 { #expect(await failure { _ = try await client.similar(ask) } == .needsSignIn) }
        #expect(stub.requests.count == 4)
    }

    @Test func openServerNeedsNoSignIn() async throws {
        let stub = Self.stub(username: nil), open = client(stub, username: "", password: "")
        try await open.check()
        #expect(try await open.similar(ask).map(\.id) == ["a1"])
        #expect(await !open.needsSignIn)
        #expect(stub.calls.allSatisfy { $0.hasPrefix("GET ") })
        // With a name and password saved all the same: it says so once, and the reads go without a session.
        let other = Self.stub(username: nil), named = client(other)
        for _ in 0..<2 { #expect(try await named.similar(ask).count == 1) }
        #expect(other.calls.filter { $0 == "POST auth" }.count == 1)
        #expect(Self.cookies(other) == [nil, nil])
    }

    @Test func noPasswordSavedAsksForOne() async {
        let stub = Self.stub(), client = client(stub, password: "")
        #expect(await failure { try await client.check() } == .needsSignIn)
        #expect(await client.needsSignIn)
        #expect(stub.calls == ["GET api/similar_tracks"])
    }

    @Test func oneRetryAfterA401ThenItWaits() async {
        let stub = Self.stub()
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000))
        stub.override { $0.httpMethod == "GET" ? StubAudioMuse.says(401) : nil }
        let client = client(stub, now: { clock.withLock { $0 } })
        #expect(await failure { _ = try await client.similar(ask) } == .needsSignIn)
        #expect(stub.calls.map { $0.prefix(4) } == ["POST", "GET ", "POST", "GET "])
        #expect(await !client.needsSignIn, "the password wasn't refused")
        clock.withLock { $0 += 29 }
        #expect(await failure { _ = try await client.similar(ask) } == .needsSignIn)
        #expect(stub.requests.count == 4)
        clock.withLock { $0 += 1 }
        _ = await failure { _ = try await client.similar(ask) }
        #expect(stub.signIns > 2)
    }

    @Test func failedSignInWaits30Seconds() async {
        let stub = Self.stub()
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000))
        stub.override { _ in throw URLError(.cannotConnectToHost) }
        let client = client(stub, now: { clock.withLock { $0 } })
        for _ in 0..<2 { #expect(await failure { _ = try await client.similar(ask) } == .network) }
        #expect(stub.requests.count == 1)
        #expect(await !client.needsSignIn)
        stub.override(nil)
        clock.withLock { $0 += 30 }
        #expect(await failure { _ = try await client.similar(ask) } == nil)
    }

    /// A caller that leaves doesn't end the sign-in others wait for, and asks nothing more itself.
    @Test func leavingDoesNotEndTheSharedSignIn() async throws {
        let stub = Self.stub(), client = client(stub)
        let held = OSAllocatedUnfairLock(initialState: true)
        stub.override { request in
            if request.httpMethod != "GET" { await Self.until { !held.withLock { $0 } } }
            return nil
        }
        let leaving = Task { try await client.similar(ask) }
        await Self.until { stub.requests.count == 1 }
        let staying = Task { try await client.similar(ask) }
        leaving.cancel()
        held.withLock { $0 = false }
        await #expect(throws: CancellationError.self) { _ = try await leaving.value }
        #expect(try await staying.value.count == 1)
        #expect(stub.signIns == 1)
        #expect(stub.requests.count == 2)
    }

    /// Fix round 1 (M4): a caller that left hears only that it left, however the sign-in it waited for ended.
    @Test(arguments: [401, 500]) func leavingIsACancellationWhenTheSignInFails(_ status: Int) async throws {
        let stub = Self.stub(), client = client(stub)
        let held = OSAllocatedUnfairLock(initialState: true)
        stub.override { request in
            guard request.httpMethod != "GET" else { return nil }
            await Self.until { !held.withLock { $0 } }
            return StubAudioMuse.says(status)
        }
        let starting = Task { try await client.similar(ask) }
        await Self.until { stub.requests.count == 1 }
        let waiting = Task { try await client.similar(ask) }
        let staying = Task { await failure { _ = try await client.similar(ask) } }
        starting.cancel()
        waiting.cancel()
        held.withLock { $0 = false }
        for left in [starting, waiting] { await #expect(throws: CancellationError.self) { _ = try await left.value } }
        #expect(await staying.value == (status == 401 ? .needsSignIn : .network))
        #expect(stub.requests.count == 1)
    }

    @Test func theTokenIsReadByItsExactNameAndShape() {
        let read = AudioMuseSession.token(fromSetCookie:)
        #expect(read("audiomuse_jwt=a-_.B9.c; HttpOnly; SameSite=Strict") == "a-_.B9.c")
        #expect(read("x=1; Expires=Thu, 17 Dec 2026 20:00:00 GMT, audiomuse_jwt=a.b.c; Path=/") == "a.b.c")
        for odd in [nil, "", "audiomuse_jwt=", "audiomuse_jwt", "Audiomuse_jwt=a.b.c", "xaudiomuse_jwt=a.b.c", "other=audiomuse_jwt=a.b.c",
                    "audiomuse_jwt=a.b", "audiomuse_jwt=a.b.c.d", "audiomuse_jwt=a..c", "audiomuse_jwt=a.b.c d", "audiomuse_jwt=\"a.b.c\"",
                    "audiomuse_jwt=a.b.c, audiomuse_jwt=d.e.f", "audiomuse_jwt=a.é.c", "audiomuse_jwt=a.b." + String(repeating: "c", count: 4_093)] {
            #expect(read(odd) == nil, "\(odd ?? "nil")")
        }
        #expect(read("audiomuse_jwt=a.b." + String(repeating: "c", count: 4_092)) != nil)
    }

    @Test func aSignInWithoutASessionIsNotAudioMuse() async {
        let ok = Data(#"{"status":"ok"}"#.utf8)
        for answer: StubAudioMuse.Answer in [(200, ok, [:]), (200, ok, ["Set-Cookie": "audiomuse_jwt=hello"]), StubAudioMuse.says(404),
                                             (302, Data(), ["Location": "/login"]), (200, Data("<html>".utf8), [:])] {
            let stub = Self.stub()
            let (status, body, headers) = answer
            stub.override { $0.httpMethod == "GET" ? nil : (status, body, headers) }
            #expect(await failure { try await client(stub).check() } == .notAudioMuse, "\(status)")
        }
    }
}
