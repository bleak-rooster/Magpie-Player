import AurralKit
import Foundation
import MagpieCore
import NavidromeKit
import Testing
import TVCore
@testable import Magpie

/// Round 33 A1 (owner, 2026-12-08, R4): the TV's Aurral sign-in and Discover (D514–D518). An in-process fake answers
/// as the music server on `music.example` and as Aurral on `nas.local:3001`; nothing leaves the process.

/// Answers as Navidrome (`music.example`) and as Aurral (`nas.local`); records every request.
private final class FakeServers: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { seen } }
    var aurralRequests: [URLRequest] { requests.filter { $0.url?.host == "nas.local" } }
    var aurralPassword = "test-password-not-real"
    var statusCode = 200
    /// Fix round 1: the status' body (I1 sends an empty one).
    var statusBody = FakeServers.fullStatus
    /// Fix round 1 (S-L3): the login waits while this is set (a deadline poll, never a bare sleep).
    var holdLogin: Bool { get { lock.withLock { held } } set { lock.withLock { held = newValue } } }
    private var held = false
    var statusReads: Int { requests.filter { $0.url?.path == "/api/playlists/status" }.count }
    static let fullStatus = #"{"flows":[{"id":"f1","name":"Weekly Flow","ownerUserId":1,"ownerUsername":"jordan"},{"id":"f2","name":"Fresh Finds","ownerUserId":1,"ownerUsername":"jordan"},{"id":"f9","name":"Late Night","ownerUserId":2,"ownerUsername":"sam"}],"sharedPlaylists":[{"id":"s1","name":"Chill Mix","ownerUserId":1,"ownerUsername":"jordan"}],"flowStats":{}}"#

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        let url = try #require(request.url)
        if url.host == "nas.local", url.path == "/api/auth/login" {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while holdLogin, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        }
        let (status, body) = url.host == "nas.local" ? aurral(request, url) : navidrome(url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil))
        return (Data(body.utf8), response)
    }

    private func navidrome(_ url: URL) -> (Int, String) {
        if url.path.hasSuffix("/auth/login") {
            return (200, #"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"s","subsonicToken":"t","token":"jwt","username":"jordan"}"#)
        }
        let ok = #"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true"#
        if url.path.hasSuffix("/getPlaylists") || url.path.hasSuffix("/getPlaylists.view") {
            return (200, ok + #","playlists":{"playlist":[{"id":"p1","name":"Weekly Flow","songCount":2,"duration":400,"owner":"jordan"},{"id":"p2","name":"jordan - Chill Mix","songCount":3,"duration":600,"owner":"jordan"},{"id":"p3","name":"sam - Late Night","songCount":4,"duration":800,"owner":"jordan"},{"id":"p4","name":"Road Trip","songCount":5,"duration":1000,"owner":"jordan"}]}}}"#)
        }
        return (200, ok + "}}")
    }

    private func aurral(_ request: URLRequest, _ url: URL) -> (Int, String) {
        switch (request.httpMethod ?? "GET", url.path) {
        case ("GET", "/api/health"):
            return (200, #"{"status":"ok","appVersion":"3.0.1"}"#)
        case ("POST", "/api/auth/login"):
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
            guard body["password"] == aurralPassword else { return (401, #"{"error":"Invalid credentials"}"#) }
            return (200, #"{"token":"test-token-not-real","expiresAt":4102444800000,"user":{"id":1,"username":"jordan","role":"user","permissions":{"accessFlow":true}}}"#)
        case ("POST", "/api/auth/logout"):
            return (200, "{}")
        case ("GET", "/api/playlists/status"):
            return (statusCode, statusBody)
        default:
            return (404, "{}")
        }
    }
}

/// The music server's sign-in, in memory.
private final class MemorySessionStore: TVSessionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: TVSavedSession?
    func save(_ session: TVSavedSession) throws { lock.withLock { saved = session } }
    func load() -> TVSavedSession? { lock.withLock { saved } }
    func clear() throws { lock.withLock { saved = nil } }
}

@MainActor
@Suite struct TVAurralSignInTests {
    private func defaults(installed: Bool = true) -> UserDefaults {
        let name = "tv-aurral-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        if installed { d.set(true, forKey: TVModel.installedKey) }
        return d
    }

    /// A model signed in to the music server on `music.example`, with the fake servers and an in-memory Aurral store.
    private func signedIn(_ servers: FakeServers, aurralStore: TVMemoryAurralStore = TVMemoryAurralStore(),
                          defaults: UserDefaults? = nil) async throws -> TVModel {
        let model = TVModel(store: MemorySessionStore(), transport: servers, defaults: defaults ?? self.defaults(),
                            aurralStore: aurralStore)
        try await model.signIn(TVSignInForm(source: .navidrome, address: "https://music.example", username: "jordan",
                                            password: "test-password-not-real"))
        return model
    }

    private func eventually(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Only a sign-in Aurral took is saved, in the TV's own store: the address, user, password and session; the
    /// health check goes first (it proves the address is Aurral), the password only in the login's body.
    @Test func signInSavesOnlyWhatAurralTook() async throws {
        let servers = FakeServers(), store = TVMemoryAurralStore()
        let model = try await signedIn(servers, aurralStore: store)
        #expect(!model.discover.isActive)
        try await model.aurral.signIn(address: "https://nas.local:3001", username: " jordan ", password: "test-password-not-real")
        #expect(model.aurral.state == .signedIn)
        #expect(model.aurral.username == "jordan")
        #expect(model.aurral.version == "3.0.1")
        #expect(model.discover.isActive)
        let saved = try #require(store.loadAurral())
        #expect(saved.base.absoluteString == "https://nas.local:3001")
        #expect(saved.password == "test-password-not-real")
        #expect(saved.login?.token == "test-token-not-real")
        let sent = servers.aurralRequests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        #expect(sent == ["GET /api/health", "POST /api/auth/login"])
        #expect(!servers.aurralRequests.contains { $0.url?.absoluteString.contains("test-password-not-real") == true })
    }

    /// A refused password saves nothing and says the phone's words.
    @Test func aRefusedSignInSavesNothing() async throws {
        let servers = FakeServers(), store = TVMemoryAurralStore()
        let model = try await signedIn(servers, aurralStore: store)
        await #expect(throws: (any Error).self) {
            try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "wrong-not-real")
        }
        do {
            try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "wrong-not-real")
        } catch {
            #expect(TVDiscoverCopy.message(for: error) == "That username or password didn\u{2019}t work.")
        }
        #expect(store.loadAurral() == nil)
        #expect(model.aurral.state == .signedOut)
        #expect(!model.discover.isActive)
    }

    /// A public plain-http address asks first: nothing at all goes to Aurral until "Send Anyway" (the TV's address
    /// rules, the Aurral password's own consent).
    @Test func plainHTTPToAPublicAddressAsksFirst() async throws {
        let servers = FakeServers()
        let model = try await signedIn(servers)
        await #expect(throws: TVSignInError.consentRequired([URL(string: "http://aurral.music.example")!])) {
            try await model.aurral.signIn(address: "http://aurral.music.example", username: "jordan", password: "x")
        }
        #expect(servers.requests.allSatisfy { $0.url?.host != "aurral.music.example" })
    }

    /// Sign Out ends the session in Aurral and forgets it on this TV; Discover goes.
    @Test func signOutForgetsAndEndsTheSession() async throws {
        let servers = FakeServers(), store = TVMemoryAurralStore()
        let model = try await signedIn(servers, aurralStore: store)
        try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        model.aurral.signOut()
        #expect(store.loadAurral() == nil)
        #expect(model.aurral.state == .signedOut)
        #expect(!model.discover.isActive)
        await eventually { servers.aurralRequests.contains { $0.url?.path == "/api/auth/logout" } }
        let logout = try #require(servers.aurralRequests.first { $0.url?.path == "/api/auth/logout" })
        #expect(logout.value(forHTTPHeaderField: "Authorization") == "Bearer test-token-not-real")
    }

    /// Aurral goes with the music server's account (the phone's `forgetDiscover`).
    @Test func signingOutOfTheMusicServerForgetsAurral() async throws {
        let servers = FakeServers(), store = TVMemoryAurralStore()
        let model = try await signedIn(servers, aurralStore: store)
        try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        model.signOut()
        #expect(store.loadAurral() == nil)
        #expect(model.aurral.state == .signedOut)
    }

    /// A saved Aurral sign-in comes back at launch beside the music server's, and the reinstall clear (no install
    /// marker: security H2) forgets it without a word to Aurral.
    @Test func restoreAndTheReinstallClear() async throws {
        let servers = FakeServers()
        let session = MemorySessionStore()
        try session.save(TVSavedSession(source: .navidrome, endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                                        credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real")))
        let login = AurralLogin(token: "test-token-not-real", expiresAt: nil, user: AurralUser(id: 1, username: "jordan", role: "user"))
        let saved = TVSavedAurral(base: URL(string: "https://nas.local:3001")!, username: "jordan",
                                  password: "test-password-not-real", login: login)

        let store = TVMemoryAurralStore()
        try store.saveAurral(saved)
        let restored = TVModel(store: session, transport: servers, defaults: defaults(installed: true), aurralStore: store)
        #expect(restored.aurral.state == .signedIn)
        #expect(restored.discover.isActive)

        let reinstalled = TVMemoryAurralStore()
        try reinstalled.saveAurral(saved)
        let fresh = TVModel(store: session, transport: servers, defaults: defaults(installed: false), aurralStore: reinstalled)
        #expect(reinstalled.loadAurral() == nil)
        #expect(fresh.aurral.state == .signedOut)
        #expect(!servers.aurralRequests.contains { $0.url?.path == "/api/auth/logout" })
    }
}

@MainActor
@Suite struct TVDiscoverModelTests {
    private func model(_ servers: FakeServers) async throws -> TVModel {
        let name = "tv-discover-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(true, forKey: TVModel.installedKey)
        let model = TVModel(store: MemorySessionStore(), transport: servers, defaults: d, aurralStore: TVMemoryAurralStore())
        try await model.signIn(TVSignInForm(source: .navidrome, address: "https://music.example", username: "jordan",
                                            password: "test-password-not-real"))
        return model
    }

    private let playlists = [
        Playlist(id: "p1", name: "Weekly Flow", songCount: 2, duration: 400),
        Playlist(id: "p2", name: "jordan - Chill Mix", songCount: 3, duration: 600),
        Playlist(id: "p3", name: "sam - Late Night", songCount: 4, duration: 800),
        Playlist(id: "p4", name: "Road Trip", songCount: 5, duration: 1000),
    ]

    /// Discover: jordan's flows and Aurral playlists together, each with its Navidrome playlist; Playlists leaves every
    /// one of Aurral's out (sam's too) while Aurral is signed in, and is unchanged without it.
    @Test func discoverAndPlaylistsAreToldApart() async throws {
        let servers = FakeServers()
        let model = try await model(servers)
        #expect(model.discover.playlistsShown(playlists).map(\.id) == ["p1", "p2", "p3", "p4"], "no Aurral: unchanged")
        try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        model.discover.sessionChanged()
        await model.discover.refresh()
        #expect(model.discover.phase == .loaded)
        let items = model.discover.items(for: .yours)
        #expect(items.map(\.name) == ["Chill Mix", "Fresh Finds", "Weekly Flow"])
        #expect(items.map { $0.playlist?.id } == ["p2", nil, "p1"])
        #expect(items.first { $0.id == "f2" }?.line == "Not ready yet. Check back later.")
        // Round 34 D1: under All, sam's too (with whose it is); none of Aurral's stays in Playlists.
        #expect(model.discover.items(for: .all).map(\.name) == ["Chill Mix", "Fresh Finds", "Late Night", "Weekly Flow"])
        #expect(model.discover.playlistsShown(playlists).map(\.id) == ["p4"])
        // Only reads went to Aurral: the health check, the login, the bootstrap (Round 34 D1) and the flows' status.
        let sent = Set(servers.aurralRequests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" })
        #expect(sent == ["GET /api/health", "POST /api/auth/login", "GET /api/health/bootstrap", "GET /api/playlists/status"])
    }

    /// Before Aurral answers (a failed read), the ids the last read found keep Aurral's out of Playlists (D185), and
    /// Discover says it isn't answering only when it never read.
    @Test func aFailedReadKeepsWhatWasRead() async throws {
        let servers = FakeServers()
        let model = try await model(servers)
        try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        model.discover.sessionChanged()
        await model.discover.refresh()
        servers.statusCode = 500
        await model.discover.refresh(force: true)
        #expect(model.discover.phase == .loaded)
        #expect(model.discover.playlistsShown(playlists).map(\.id) == ["p4"])

        let other = try await self.model(servers)
        try await other.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        other.discover.sessionChanged()
        await other.discover.refresh()
        #expect(other.discover.phase == .failed)
    }

    /// Aurral answers 403 for the flows (no accessFlow): Discover says so quietly and lists nothing.
    @Test func noFlowsPermissionSaysSo() async throws {
        let servers = FakeServers()
        servers.statusCode = 403
        let model = try await model(servers)
        try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        model.discover.sessionChanged()
        await model.discover.refresh()
        #expect(model.discover.phase == .notPermitted)
        #expect(model.discover.split.items.isEmpty)
    }
}

/// Round 33 A1 fix round 1: the read-only guard (S-M3), a late sign-in (S-L3), an empty status (I1), the read's pace
/// (M5), restoring a pending clear or a refused sign-in (M5), a long-press whose page has gone (P1 review M1), and
/// what Home and Playlists leave out (I2, R-M4).
@MainActor
@Suite struct TVAurralFixRoundTests {
    private func defaults(installed: Bool = true) -> UserDefaults {
        let name = "tv-aurral-fix-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        if installed { d.set(true, forKey: TVModel.installedKey) }
        return d
    }

    private func signedIn(_ servers: FakeServers, aurralStore: TVMemoryAurralStore = TVMemoryAurralStore(),
                          defaults: UserDefaults? = nil) async throws -> TVModel {
        let model = TVModel(store: MemorySessionStore(), transport: servers, defaults: defaults ?? self.defaults(),
                            aurralStore: aurralStore)
        try await model.signIn(TVSignInForm(source: .navidrome, address: "https://music.example", username: "jordan",
                                            password: "test-password-not-real"))
        return model
    }

    private func withAurral(_ servers: FakeServers) async throws -> TVModel {
        let model = try await signedIn(servers)
        try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        model.discover.sessionChanged()
        return model
    }

    private func eventually(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func request(_ method: String, _ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        // G1 allowlist: tv aurral guard test (requests the read-only guard must refuse; never sent anywhere)
        request.httpMethod = method
        return request
    }

    /// S-M3: the guard refuses a start, a download, a retry, another host, a query or a path outside the address,
    /// before anything is sent; the calls the TV makes go through (Round 34 D1: the bootstrap's too, pinned in
    /// `DiscoverOneVersionTests`).
    @Test func theGuardRefusesEverythingButItsCalls() async throws {
        let servers = FakeServers()
        let guarded = TVAurralReadOnlyTransport(base: URL(string: "https://nas.local:3001")!, inner: servers)
        let refused = [
            request("POST", "https://nas.local:3001/api/playlists/start/f1"),
            request("POST", "https://nas.local:3001/api/playlists/flows/f1/download"),
            request("POST", "https://nas.local:3001/api/playlists/shared-playlists/s1/tracks/j1/research"),
            request("POST", "https://nas.local:3001/api/playlists/static-playlists/s1/tracks/j1/research"),
            request("GET", "https://nas.local:3001/api/playlists/jobs"),
            request("DELETE", "https://nas.local:3001/api/playlists/flows/f1"),
            request("GET", "https://nas.local:3001/api/health?x=1"),
            request("GET", "https://music.example/api/health"),
            request("GET", "https://nas.local:3002/api/health"),
            request("POST", "https://nas.local:3001/api/health"),
            request("POST", "https://nas.local:3001/api/health/bootstrap"),
            request("GET", "https://nas.local:3001/api/auth/me"),
        ]
        for r in refused {
            await #expect(throws: TVAurralReadOnlyTransport.Refused.self) { _ = try await guarded.send(r) }
            await #expect(throws: TVAurralReadOnlyTransport.Refused.self) { _ = try await guarded.send(r, maxBytes: 1_000) }
        }
        #expect(servers.requests.isEmpty, "nothing refused was sent")
        let prefixed = TVAurralReadOnlyTransport(base: URL(string: "https://nas.local:3001/aurral")!, inner: servers)
        let outside = request("GET", "https://nas.local:3001/api/health")
        await #expect(throws: TVAurralReadOnlyTransport.Refused.self) { _ = try await prefixed.send(outside) }
        _ = try await guarded.send(request("GET", "https://nas.local:3001/api/health"))
        #expect(servers.requests.count == 1)
    }

    /// S-M3: signing in, reading and signing out send only the allowed pairs.
    @Test func signInReadAndSignOutSendOnlyTheAllowedPairs() async throws {
        let servers = FakeServers()
        let model = try await withAurral(servers)
        await model.discover.refresh()
        model.aurral.signOut()
        await eventually { servers.aurralRequests.contains { $0.url?.path == "/api/auth/logout" } }
        let sent = Set(servers.aurralRequests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" })
        #expect(sent == ["GET /api/health", "POST /api/auth/login", "GET /api/health/bootstrap", "GET /api/playlists/status",
                         "POST /api/auth/logout"])
    }

    /// S-L3: a sign-in that comes back after the music server's sign-out saves nothing and ends its session in Aurral.
    @Test func aSignInFinishingAfterSignOutSavesNothing() async throws {
        let servers = FakeServers(), store = TVMemoryAurralStore()
        let model = try await signedIn(servers, aurralStore: store)
        servers.holdLogin = true
        let aurral = model.aurral
        let signIn = Task { try await aurral.signIn(address: "https://nas.local:3001", username: "jordan",
                                                    password: "test-password-not-real") }
        await eventually { servers.aurralRequests.contains { $0.url?.path == "/api/auth/login" } }
        model.signOut()
        servers.holdLogin = false
        await #expect(throws: (any Error).self) { try await signIn.value }
        #expect(store.loadAurral() == nil)
        #expect(model.aurral.state == .signedOut)
        await eventually { servers.aurralRequests.contains { $0.url?.path == "/api/auth/logout" } }
        #expect(servers.aurralRequests.contains { $0.url?.path == "/api/auth/logout" }, "its session ended in Aurral")
    }

    /// I1 (D202) as amended by Round 37 A (owner, 2026-12-13, D570): a status listing nothing for the signed-in user is
    /// Aurral's answer (everything deleted): no tile is left, the claims go, and what was Aurral's stays out of
    /// Playlists (saved) while the server lists it.
    @Test func anEmptyStatusForTheSignedInUserLeavesNoTile() async throws {
        let servers = FakeServers()
        let model = try await withAurral(servers)
        await model.discover.refresh()
        #expect(model.discover.split.aurralPlaylistIds == ["p1", "p2", "p3"])   // Round 34 D1: sam's too
        servers.statusBody = #"{"flows":[],"sharedPlaylists":[],"flowStats":{}}"#
        await model.discover.refresh(force: true)
        #expect(model.discover.items(for: .all).isEmpty && model.discover.items(for: .yours).isEmpty)
        #expect(model.discover.split.aurralPlaylistIds == ["p1", "p2", "p3"])
        #expect(Set(model.defaults.stringArray(forKey: TVDiscoverModel.savedIdsKey) ?? []) == ["p1", "p2", "p3"])
        #expect((model.defaults.dictionary(forKey: TVDiscoverModel.savedClaimsKey) as? [String: String]) ?? [:] == [:])
    }

    /// Round 37 A (owner, 2026-12-13: "Old and deleted aurral playlists/flows are still visible and can be clicked",
    /// D570): jordan deletes "Weekly Flow" in Aurral; its Navidrome playlist lingers. At the next read it is no tile under
    /// All or Yours, and it stays out of Playlists.
    @Test func aFlowDeletedInAurralLeavesDiscoverAtTheNextRead() async throws {
        let servers = FakeServers()
        let model = try await withAurral(servers)
        await model.discover.refresh()
        #expect(model.discover.items(for: .yours).contains { $0.playlist?.id == "p1" }, "precondition")
        servers.statusBody = FakeServers.fullStatus.replacingOccurrences(
            of: #"{"id":"f1","name":"Weekly Flow","ownerUserId":1,"ownerUsername":"jordan"},"#, with: "")
        await model.discover.refresh(force: true)
        #expect(!model.discover.items(for: .all).contains { $0.playlist?.id == "p1" || $0.name == "Weekly Flow" })
        #expect(!model.discover.items(for: .yours).contains { $0.playlist?.id == "p1" || $0.name == "Weekly Flow" })
        #expect(!model.discover.split.playlistsShown([Playlist(id: "p1", name: "Weekly Flow", songCount: 2, duration: 400)]).contains { $0.id == "p1" }, "still out of Playlists")
    }

    /// M5: one read every 30 s unless forced, and a read under way is joined, not repeated.
    @Test func readsArePacedAndJoined() async throws {
        let servers = FakeServers()
        let model = try await withAurral(servers)
        let discover = model.discover
        async let first: Void = discover.refresh()
        async let second: Void = discover.refresh()
        _ = await (first, second)
        #expect(servers.statusReads == 1, "the second joined the first")
        await discover.refresh()
        #expect(servers.statusReads == 1, "within 30 s: not read again")
        await discover.refresh(force: true)
        #expect(servers.statusReads == 2, "forced: read again")
    }

    /// M5: a pending clear is finished at launch and nothing is restored; a saved sign-in with no password or session
    /// asks to sign in again, and Discover shows only that.
    @Test func restoreFinishesAPendingClearAndAsksToSignInAgain() throws {
        let servers = FakeServers()
        let session = MemorySessionStore()
        try session.save(TVSavedSession(source: .navidrome, endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                                        credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real")))
        let login = AurralLogin(token: "test-token-not-real", expiresAt: nil, user: AurralUser(id: 1, username: "jordan", role: "user"))

        let pending = TVMemoryAurralStore()
        try pending.saveAurral(TVSavedAurral(base: URL(string: "https://nas.local:3001")!, username: "jordan",
                                             password: "test-password-not-real", login: login))
        let d = defaults()
        d.set(true, forKey: TVAurral.pendingClearKey)
        let cleared = TVModel(store: session, transport: servers, defaults: d, aurralStore: pending)
        #expect(pending.loadAurral() == nil)
        #expect(cleared.aurral.state == .signedOut)
        #expect(!d.bool(forKey: TVAurral.pendingClearKey))

        let refused = TVMemoryAurralStore()
        try refused.saveAurral(TVSavedAurral(base: URL(string: "https://nas.local:3001")!, username: "jordan",
                                             password: nil, login: nil))
        let asking = TVModel(store: session, transport: servers, defaults: defaults(), aurralStore: refused)
        #expect(asking.aurral.state == .needsSignIn)
        #expect(asking.discover.isActive)
        #expect(asking.discover.needsSignInOnly, "only the sign-in-again state, never \u{201C}can\u{2019}t reach\u{201D}")
        #expect(servers.aurralRequests.isEmpty, "nothing is sent for either")
    }

    /// P1 review M1: a Play or Shuffle whose songs arrive after its page has gone starts nothing; Play Next and Play
    /// Later still add; no songs says so.
    @Test func aStartWhosePageHasGoneStartsNothing() {
        let song = Song(id: "s1", title: "One", artist: "Sam", album: "North", duration: 200)
        var started = 0, noticed = 0
        TVStartLife.finish([song], startsMusic: true, alive: false, notice: { noticed += 1 }, action: { _ in started += 1 })
        #expect(started == 0)
        TVStartLife.finish([song], startsMusic: false, alive: false, notice: { noticed += 1 }, action: { _ in started += 1 })
        #expect(started == 1)
        TVStartLife.finish([song], startsMusic: true, alive: true, notice: { noticed += 1 }, action: { _ in started += 1 })
        #expect(started == 2)
        TVStartLife.finish([], startsMusic: true, alive: true, notice: { noticed += 1 }, action: { _ in started += 1 })
        #expect(noticed == 1 && started == 2)
        let life = TVStartLife()
        life.disappear()
        #expect(!life.isAlive)
        life.appear()
        #expect(life.isAlive)
    }

    /// I2: what Home's Playlists shelf and Playlists list while Aurral is signed in. Round 34 D1 (supersedes R-M4 on the
    /// TV): every playlist named as Aurral's is left out, sam's too. A version that loses its name's tile is left out on
    /// purpose (one version per name), but nothing that is the user's own is unreachable: each of jordan's own Aurral
    /// playlists is a tile under All and under Yours (fix round 1, F10).
    @Test func homeAndPlaylistsLeaveOutAurralsButNothingOfYoursIsUnreachable() async throws {
        let servers = FakeServers()
        let model = try await withAurral(servers)
        await model.discover.refresh()
        let lists = [Playlist(id: "p1", name: "Weekly Flow", songCount: 2, duration: 400),
                     Playlist(id: "p3", name: "sam - Late Night", songCount: 4, duration: 800),
                     Playlist(id: "p4", name: "Road Trip", songCount: 5, duration: 1000)]
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p4"])
        let all = Set(model.discover.items(for: .all).compactMap { $0.playlist?.id })
        let yours = Set(model.discover.items(for: .yours).compactMap { $0.playlist?.id })
        #expect(model.discover.split.aurralPlaylistIds == ["p1", "p2", "p3"])
        #expect(all == ["p1", "p2", "p3"], "under All, each name's tile")
        #expect(yours == ["p1", "p2"], "jordan's own (the flow's and the Aurral playlist's) under Yours too")
    }
}

/// Round 33 A1 fix round 2 (re-review R1): what launch's saved ids leave out of Playlists is always reachable.
@MainActor
@Suite struct TVAurralFixRound2Tests {
    private let lists = [Playlist(id: "p1", name: "Weekly Flow", songCount: 2, duration: 400),
                         Playlist(id: "p2", name: "jordan - Chill Mix", songCount: 3, duration: 600),
                         Playlist(id: "p4", name: "Road Trip", songCount: 5, duration: 1000)]

    /// A TV relaunched with a music-server sign-in, `aurral` saved, and `saved` as the last read's ids.
    private func relaunched(_ servers: FakeServers, aurral: TVSavedAurral, saved: [String]) throws -> TVModel {
        let name = "tv-aurral-fix2-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(true, forKey: TVModel.installedKey)
        d.set(saved, forKey: TVDiscoverModel.savedIdsKey)
        let session = MemorySessionStore()
        try session.save(TVSavedSession(source: .navidrome, endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                                        credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real")))
        let store = TVMemoryAurralStore()
        try store.saveAurral(aurral)
        return TVModel(store: session, transport: servers, defaults: d, aurralStore: store)
    }

    private let base = URL(string: "https://nas.local:3001")!
    private let login = AurralLogin(token: "test-token-not-real", expiresAt: nil,
                                    user: AurralUser(id: 1, username: "jordan", role: "user"))

    /// Saved ids, then a first read whose status lists nothing (the flows deleted in Aurral). Round 37 A (owner,
    /// 2026-12-13, D570, amends D516's fix round 2 R1 for this case): Aurral answered for the signed-in user, so nothing
    /// is a Discover tile; what was Aurral's stays out of Playlists while the server lists it.
    @Test func anEmptyFirstReadShowsNothingDeleted() async throws {
        let servers = FakeServers()
        servers.statusBody = #"{"flows":[],"sharedPlaylists":[],"flowStats":{}}"#
        let model = try relaunched(servers, aurral: TVSavedAurral(base: base, username: "jordan",
                                                                   password: "test-password-not-real", login: login),
                                   saved: ["p1", "p2", "gone"])
        #expect(model.aurral.state == .signedIn)
        await model.discover.refresh()
        #expect(model.discover.phase == .loaded)
        let left = model.discover.split.aurralPlaylistIds
        #expect(left == ["p1", "p2"], "'gone' isn't on the server")
        #expect(model.discover.split.items.isEmpty, "Round 37 A: nothing Aurral no longer lists is a tile")
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p4"])
        #expect(Set(model.defaults.stringArray(forKey: TVDiscoverModel.savedIdsKey) ?? []) == ["p1", "p2"])
    }

    /// A launch asked to sign in again (nothing read, Discover shows only that) hides nothing it can't show.
    @Test func aSignInAgainLaunchHidesNothingUnreachable() async throws {
        let servers = FakeServers()
        let model = try relaunched(servers, aurral: TVSavedAurral(base: base, username: "jordan", password: nil, login: nil),
                                   saved: ["p1", "p2"])
        #expect(model.aurral.state == .needsSignIn)
        await model.discover.refresh()
        #expect(model.discover.needsSignInOnly)
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p1", "p2", "p4"])
    }

    /// A first read that fails (Aurral down) hides nothing either; while it is still to come, the saved ids keep
    /// Aurral's out (D185).
    @Test func aFailedFirstReadHidesNothing() async throws {
        let servers = FakeServers()
        servers.statusCode = 500
        let model = try relaunched(servers, aurral: TVSavedAurral(base: base, username: "jordan",
                                                                   password: "test-password-not-real", login: login),
                                   saved: ["p1", "p2"])
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p4"], "before the read: the saved ids")
        await model.discover.refresh()
        #expect(model.discover.phase == .failed)
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p1", "p2", "p4"])
    }
}
