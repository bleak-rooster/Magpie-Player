import AurralKit
import Foundation
import MagpieCore
import NavidromeKit
import Testing
import TVCore
@testable import Magpie

/// Round 34 D1 (owner, 2026-12-08): "ensure all of the flows and playlists that are part of Aurral are included in the
/// discover section and are not shown in the playlists section … This should work in any combination that exists of
/// logins … In Discover, it should only show one version, and there should be a setting to only show your own
/// playlists/flows." An in-process fake answers as the music server on `music.example` and as Aurral on
/// `nas.local:3001`; nothing leaves the process.

/// Answers as Navidrome (`music.example`, Subsonic and the native list) and as Aurral (`nas.local`); records every
/// request. Each answer can be changed per test.
private final class OneVersionServers: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { seen } }
    var aurralRequests: [URLRequest] { requests.filter { $0.url?.host == "nas.local" } }
    var aurralSent: Set<String> { Set(aurralRequests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }) }
    var nativeReads: Int { requests.filter { $0.url?.host == "music.example" && $0.url?.path == "/api/playlist" }.count }

    /// Aurral's user as the login names it.
    var aurralUser = #"{"id":1,"username":"jordan","role":"admin","permissions":{"accessFlow":true}}"#
    var statusBody = OwnersServerJSON.status
    var statusCode = 200
    var bootstrapBody = OwnersServerJSON.bootstrap(version: "3.0.1", api: 2, role: "admin")
    var bootstrapCode = 200
    var playlistsBody = OwnersServerJSON.playlists
    var nativeBody = OwnersServerJSON.native
    var nativeCode = 200
    /// Aurral won't take the saved password again (the session ended and the password changed).
    var refuseLogin = false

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
        if url.path == "/api/playlist" { return (nativeCode, nativeBody) }
        let ok = #"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true"#
        if url.path.hasSuffix("/getPlaylists") || url.path.hasSuffix("/getPlaylists.view") {
            return (200, ok + #","playlists":{"playlist":"# + playlistsBody + "}}}")
        }
        return (200, ok + "}}")
    }

    private func aurral(_ request: URLRequest, _ url: URL) -> (Int, String) {
        switch (request.httpMethod ?? "GET", url.path) {
        case ("GET", "/api/health"):
            return (200, #"{"status":"ok","appVersion":"3.0.1"}"#)
        case ("GET", "/api/health/bootstrap"):
            return (bootstrapCode, bootstrapBody)
        case ("POST", "/api/auth/login"):
            if refuseLogin { return (401, #"{"error":"Invalid credentials"}"#) }
            return (200, #"{"token":"test-token-not-real","expiresAt":4102444800000,"user":"# + aurralUser + "}")
        case ("POST", "/api/auth/logout"):
            return (200, "{}")
        case ("GET", "/api/playlists/status"):
            return (statusCode, statusBody)
        default:
            return (404, "{}")
        }
    }
}

/// The owner's server as JSON: admin jordan's four flows whose names other users' share (jordan's made first, so
/// jordan's files keep the bare names), the flow jordan just made, sam's "Late Night", and jordan's own "Road Trip".
private enum OwnersServerJSON {
    static func flow(_ id: String, _ name: String, _ owner: Int, _ username: String, _ day: Int) -> String {
        #"{"id":"\#(id)","name":"\#(name)","ownerUserId":\#(owner),"ownerUsername":"\#(username)","createdAt":"2026-11-\#(String(format: "%02d", day))T10:00:00Z"}"#
    }

    static let status = #"{"flows":["# + [
        flow("f1", "Weekly Flow", 1, "jordan", 1), flow("f2", "Daily Mix", 1, "jordan", 2), flow("f3", "Chill", 1, "jordan", 3),
        flow("f4", "Top 40", 1, "jordan", 4), flow("f5", "Fresh Finds Today", 1, "jordan", 28),
        flow("o1", "Weekly Flow", 2, "sam", 10), flow("o2", "Daily Mix", 2, "sam", 11), flow("o3", "Chill", 3, "alex", 12),
        flow("o4", "Top 40", 3, "alex", 13), flow("o5", "Late Night", 2, "sam", 14),
    ].joined(separator: ",") + #"],"sharedPlaylists":[],"flowStats":{}}"#

    static func bootstrap(version: String, api: Int, role: String, username: String = "jordan") -> String {
        #"{"appVersion":"\#(version)","api":{"version":\#(api),"features":["discover","flows"]},"user":{"id":1,"username":"\#(username)","role":"\#(role)"}}"#
    }

    static let names: [(String, String)] = [
        ("p1", "Weekly Flow"), ("p2", "sam - Weekly Flow"), ("p3", "Daily Mix"), ("p4", "sam - Daily Mix"),
        ("p5", "Chill"), ("p6", "alex - Chill"), ("p7", "Top 40"), ("p8", "alex - Top 40"),
        ("p9", "Fresh Finds Today"), ("p11", "Late Night"),
    ]

    static let playlists = "[" + (names.map { id, name in
        #"{"id":"\#(id)","name":"\#(name)","songCount":3,"duration":600,"owner":"admin"}"#
    } + [#"{"id":"p10","name":"Road Trip","songCount":5,"duration":1000,"owner":"jordan"}"#]).joined(separator: ",") + "]"

    static let native = "[" + (names.map { id, name in
        #"{"id":"\#(id)","name":"\#(name)","ownerName":"admin","path":"/music/_playlists/\#(name).m3u","sync":true}"#
    } + [#"{"id":"p10","name":"Road Trip","ownerName":"jordan","path":"","sync":false}"#]).joined(separator: ",") + "]"
}

/// The music server's sign-in, in memory.
private final class OneVersionSessionStore: TVSessionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: TVSavedSession?
    func save(_ session: TVSavedSession) throws { lock.withLock { saved = session } }
    func load() -> TVSavedSession? { lock.withLock { saved } }
    func clear() throws { lock.withLock { saved = nil } }
}

@MainActor
@Suite struct TVDiscoverOneVersionModelTests {
    private func defaults() -> UserDefaults {
        let name = "tv-one-version-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(true, forKey: TVModel.installedKey)
        return d
    }

    /// Signed in to the music server as jordan, then (unless `aurral` is false) to Aurral, and Discover read once.
    private func model(_ servers: OneVersionServers, aurral: Bool = true, defaults: UserDefaults? = nil) async throws -> TVModel {
        let model = TVModel(store: OneVersionSessionStore(), transport: servers, defaults: defaults ?? self.defaults(),
                            aurralStore: TVMemoryAurralStore())
        try await model.signIn(TVSignInForm(source: .navidrome, address: "https://music.example", username: "jordan",
                                            password: "test-password-not-real"))
        guard aurral else { return model }
        try await model.aurral.signIn(address: "https://nas.local:3001", username: "jordan", password: "test-password-not-real")
        model.discover.sessionChanged()
        await model.discover.refresh()
        return model
    }

    private func pairs(_ items: [TVDiscoverItem]) -> Set<String> { Set(items.map { "\($0.id)=\($0.playlist?.id ?? "none")" }) }

    private let allLists = OwnersServerJSON.names.map { Playlist(id: $0.0, name: $0.1, songCount: 3, duration: 600, owner: "admin") }
        + [Playlist(id: "p10", name: "Road Trip", songCount: 5, duration: 1000, owner: "jordan")]

    /// The read-only guard lets the bootstrap read through (the contract and the user decide step 0), and still refuses
    /// everything else.
    @Test func theGuardLetsTheBootstrapReadThrough() async throws {
        let servers = OneVersionServers()
        let guarded = TVAurralReadOnlyTransport(base: URL(string: "https://nas.local:3001")!, inner: servers)
        _ = try await guarded.send(URLRequest(url: URL(string: "https://nas.local:3001/api/health/bootstrap")!))
        #expect(servers.aurralSent == ["GET /api/health/bootstrap"])
        // Anything but a plain GET of it, and every other read, stays refused (the POST form: DiscoverTests' guard test).
        for url in ["https://nas.local:3001/api/health/bootstrap?x=1", "https://nas.local:3001/api/auth/me",
                    "https://nas.local:3001/api/playlists/jobs", "https://nas.local:3002/api/health/bootstrap"] {
            let request = URLRequest(url: URL(string: url)!)
            await #expect(throws: TVAurralReadOnlyTransport.Refused.self) { _ = try await guarded.send(request) }
        }
        #expect(servers.requests.count == 1, "nothing refused was sent")
    }

    /// The owner's bug, end to end (Navidrome + Aurral 3, an admin): every flow is in Discover, each with its own copy;
    /// one tile per name under All (sam's "Late Night" says whose it is); none of Aurral's in Playlists. Only reads went
    /// to Aurral; Navidrome's native list was read once; the claims and old copies are saved for the next read.
    @Test func navidromeAndAurralAdmin() async throws {
        let servers = OneVersionServers()
        let model = try await model(servers)
        let discover = model.discover
        #expect(discover.phase == .loaded)
        #expect(pairs(discover.items(for: .yours)) == ["f1=p1", "f2=p3", "f3=p5", "f4=p7", "f5=p9"])
        #expect(pairs(discover.items(for: .all)) == ["f1=p1", "f2=p3", "f3=p5", "f4=p7", "f5=p9", "o5=p11"])
        #expect(discover.items(for: .all).first { $0.id == "o5" }?.owner == "sam")
        #expect(discover.playlistsShown(allLists).map(\.id) == ["p10"])
        #expect(servers.aurralSent == ["GET /api/health", "POST /api/auth/login", "GET /api/health/bootstrap",
                                       "GET /api/playlists/status"])
        #expect(servers.nativeReads == 1)
        let claims = try #require(model.defaults.dictionary(forKey: TVDiscoverModel.savedClaimsKey) as? [String: String])
        #expect(claims["f1"] == "p1" && claims["o1"] == "p2")
    }

    /// One setting, both tabs: Yours on Discover lists only the user's own; on Playlists, the playlists the music
    /// server names them the owner of. Stored once (`magpie.tv.playlistShow`).
    @Test func theSharedChoiceDrivesBothLists() async throws {
        let servers = OneVersionServers()
        let model = try await model(servers)
        model.library.setPlaylistShow(.yours)
        let show = model.library.layout.playlistShow
        #expect(show == .yours)
        #expect(!model.discover.items(for: show).contains { $0.id == "o5" })
        #expect(show.filter(model.discover.playlistsShown(allLists), username: "jordan").map(\.id) == ["p10"])
        #expect(model.defaults.string(forKey: TVLibraryModel.playlistShowKey) == "yours")
        model.library.setPlaylistShow(.all)
        #expect(model.discover.items(for: model.library.layout.playlistShow).contains { $0.id == "o5" })
    }

    /// Navidrome alone: Discover isn't active (its tab explains connecting Aurral) and Playlists is unchanged; nothing
    /// goes to Aurral.
    @Test func navidromeOnly() async throws {
        let servers = OneVersionServers()
        let model = try await model(servers, aurral: false)
        #expect(!model.discover.isActive)
        #expect(model.discover.playlistsShown(allLists) == allLists)
        #expect(servers.aurralRequests.isEmpty)
    }

    /// A user who isn't an admin: Aurral lists only their own items, published as "jordan - <name>" where an older
    /// user's has the bare name; their own copy is the tile, and the other leaves Playlists too.
    @Test func navidromeAndAurralNotAnAdmin() async throws {
        let servers = OneVersionServers()
        servers.aurralUser = #"{"id":1,"username":"jordan","role":"user","permissions":{"accessFlow":true}}"#
        servers.bootstrapBody = OwnersServerJSON.bootstrap(version: "3.0.1", api: 2, role: "user")
        servers.statusBody = #"{"flows":["# + OwnersServerJSON.flow("f1", "Weekly Flow", 1, "jordan", 20) + #"],"sharedPlaylists":[],"flowStats":{}}"#
        servers.playlistsBody = #"[{"id":"p1","name":"Weekly Flow","songCount":3,"duration":600,"owner":"admin"},{"id":"p2","name":"jordan - Weekly Flow","songCount":3,"duration":600,"owner":"admin"},{"id":"p10","name":"Road Trip","songCount":5,"duration":1000,"owner":"jordan"}]"#
        servers.nativeBody = #"[{"id":"p1","name":"Weekly Flow","path":"/music/_playlists/Weekly Flow.m3u"},{"id":"p2","name":"jordan - Weekly Flow","path":"/music/_playlists/jordan - Weekly Flow.m3u"},{"id":"p10","name":"Road Trip","path":""}]"#
        let model = try await model(servers)
        #expect(pairs(model.discover.items(for: .yours)) == ["f1=p2"])
        #expect(pairs(model.discover.items(for: .all)) == ["f1=p2"])
        let lists = [Playlist(id: "p1", name: "Weekly Flow", songCount: 3, duration: 600),
                     Playlist(id: "p2", name: "jordan - Weekly Flow", songCount: 3, duration: 600),
                     Playlist(id: "p10", name: "Road Trip", songCount: 5, duration: 1000)]
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p10"])
    }

    /// Aurral asks to sign in again after a read: what was read stays (Discover and what Playlists leaves out), and
    /// nothing more is asked of Aurral.
    @Test func aurralNeedingSignInAgainKeepsWhatWasRead() async throws {
        let servers = OneVersionServers()
        let model = try await model(servers)
        servers.statusCode = 401
        servers.refuseLogin = true
        await model.discover.refresh(force: true)
        #expect(model.aurral.state == .needsSignIn)
        #expect(model.discover.items(for: .all).count == 6)
        #expect(model.discover.playlistsShown(allLists).map(\.id) == ["p10"])
    }

    /// Aurral as the TV's library: an Aurral sign-in saved beside it isn't restored, and Discover isn't active (its tab
    /// says Discover isn't available); nothing goes to Aurral's flows.
    @Test func aurralLibraryAsTheSource() throws {
        let servers = OneVersionServers()
        let session = OneVersionSessionStore()
        try session.save(TVSavedSession(source: .aurral, endpoint: ServerEndpoint(bases: [URL(string: "https://nas.local:3001")!]),
                                        credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real")))
        let store = TVMemoryAurralStore()
        try store.saveAurral(TVSavedAurral(base: URL(string: "https://nas.local:3001")!, username: "jordan",
                                           password: "test-password-not-real", login: nil))
        let model = TVModel(store: session, transport: servers, defaults: defaults(), aurralStore: store)
        #expect(model.session?.source == .aurral)
        #expect(!model.discover.isActive)
        #expect(model.discover.playlistsShown(allLists) == allLists)
        #expect(!servers.aurralSent.contains("GET /api/playlists/status"))
    }

    /// Aurral 2.13 (contract 1): no step 0 and no native read; the name rules alone. jordan's flows tie with the other
    /// users' bare names, so those tiles have no owner, one per name under All; still none of Aurral's in Playlists.
    @Test func aurral213NameRulesOnly() async throws {
        let servers = OneVersionServers()
        servers.bootstrapBody = OwnersServerJSON.bootstrap(version: "2.13.0", api: 1, role: "admin")
        let model = try await model(servers)
        #expect(servers.nativeReads == 0)
        let all = model.discover.items(for: .all)
        let names = all.map { DiscoverRules.versionKey($0.name.replacingOccurrences(of: "sam - ", with: "")
            .replacingOccurrences(of: "alex - ", with: "")) }
        #expect(Set(names).count == 6 && names.count == 6, "one per name")
        #expect(model.discover.playlistsShown(allLists).map(\.id) == ["p10"])
        #expect(model.defaults.dictionary(forKey: TVDiscoverModel.savedLeftoversKey) == nil, "2.13 has no old copies")
    }

    /// The music server's username differs from Aurral's: Yours on Discover goes by Aurral's user, Yours on Playlists by
    /// the music server's.
    @Test func differentUsernames() async throws {
        let servers = OneVersionServers()
        servers.aurralUser = #"{"id":1,"username":"jo","role":"admin","permissions":{"accessFlow":true}}"#
        servers.statusBody = OwnersServerJSON.status.replacingOccurrences(of: #""ownerUsername":"jordan""#, with: #""ownerUsername":"jo""#)
        servers.bootstrapBody = OwnersServerJSON.bootstrap(version: "3.0.1", api: 2, role: "admin", username: "jo")
        let model = try await model(servers)
        #expect(pairs(model.discover.items(for: .yours)) == ["f1=p1", "f2=p3", "f3=p5", "f4=p7", "f5=p9"])
        #expect(TVPlaylistShow.yours.filter(model.discover.playlistsShown(allLists), username: "jordan").map(\.id) == ["p10"])
    }

    /// A failed bootstrap or native read is no evidence: no step 0, Discover still loads (one per name under All), and
    /// nothing of Aurral's is in Playlists.
    @Test func aFailedEvidenceReadNeverFailsDiscover() async throws {
        let servers = OneVersionServers()
        servers.bootstrapCode = 500
        let model = try await model(servers)
        #expect(model.discover.phase == .loaded)
        #expect(servers.nativeReads == 0, "the contract isn't known: no native read")
        #expect(model.discover.items(for: .all).count == 6)
        #expect(model.discover.playlistsShown(allLists).map(\.id) == ["p10"])

        let other = OneVersionServers()
        other.nativeCode = 500
        let second = try await self.model(other)
        #expect(second.discover.phase == .loaded)
        #expect(second.discover.items(for: .yours).map(\.id) == ["f5"], "only a name nobody else uses is surely jordan's")
    }

    /// D204: the claims a read proved are used by the next launch before any evidence is read, and are forgotten with the
    /// Aurral sign-in and the music server's.
    @Test func savedClaimsAreReusedThenForgotten() async throws {
        let servers = OneVersionServers()
        let d = defaults()
        let first = try await model(servers, defaults: d)
        #expect(d.dictionary(forKey: TVDiscoverModel.savedClaimsKey) != nil)
        // Next read: the bootstrap fails, so the saved claims stand in.
        servers.bootstrapCode = 500
        first.discover.sessionChanged(keepSaved: true)
        await first.discover.refresh()
        #expect(pairs(first.discover.items(for: .yours)) == ["f1=p1", "f2=p3", "f3=p5", "f4=p7", "f5=p9"])
        first.aurral.signOut()
        first.discover.sessionChanged()
        #expect(d.dictionary(forKey: TVDiscoverModel.savedClaimsKey) == nil)
        #expect(d.dictionary(forKey: TVDiscoverModel.savedLeftoversKey) == nil)
        #expect(d.stringArray(forKey: TVDiscoverModel.savedIdsKey) == nil)
    }
}
