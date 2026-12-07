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

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        let url = try #require(request.url)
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
            return (statusCode, #"{"flows":[{"id":"f1","name":"Weekly Flow","ownerUserId":1,"ownerUsername":"jordan"},{"id":"f2","name":"Fresh Finds","ownerUserId":1,"ownerUsername":"jordan"},{"id":"f9","name":"Late Night","ownerUserId":2,"ownerUsername":"sam"}],"sharedPlaylists":[{"id":"s1","name":"Chill Mix","ownerUserId":1,"ownerUsername":"jordan"}],"flowStats":{}}"#)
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
        #expect(!model.discover.isShown)
        try await model.aurral.signIn(address: "https://nas.local:3001", username: " jordan ", password: "test-password-not-real")
        #expect(model.aurral.state == .signedIn)
        #expect(model.aurral.username == "jordan")
        #expect(model.aurral.version == "3.0.1")
        #expect(model.discover.isShown)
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
        #expect(!model.discover.isShown)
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
        #expect(!model.discover.isShown)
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
        #expect(restored.discover.isShown)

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
        let items = model.discover.split.items
        #expect(items.map(\.name) == ["Chill Mix", "Fresh Finds", "Weekly Flow"])
        #expect(items.map { $0.playlist?.id } == ["p2", nil, "p1"])
        #expect(items.first { $0.id == "f2" }?.line == "Not ready yet. Check back later.")
        #expect(model.discover.playlistsShown(playlists).map(\.id) == ["p4"])
        // Only reads went to Aurral: the health check, the login and the flows' status.
        let sent = Set(servers.aurralRequests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" })
        #expect(sent == ["GET /api/health", "POST /api/auth/login", "GET /api/playlists/status"])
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
