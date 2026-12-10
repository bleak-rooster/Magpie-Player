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

    /// Fix round 2 (N1): Aurral publishes through one Navidrome account, here the signed-in user's for some copies (the
    /// owner's real set-up): jordan's "Weekly Flow", sam's "sam - Weekly Flow" and sam's bare-named "Late Night".
    static func owner(_ id: String) -> String { ["p1", "p2", "p11"].contains(id) ? "jordan" : "admin" }

    static let playlists = "[" + (names.map { id, name in
        #"{"id":"\#(id)","name":"\#(name)","songCount":3,"duration":600,"owner":"\#(owner(id))"}"#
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

    private let allLists = OwnersServerJSON.names.map { Playlist(id: $0.0, name: $0.1, songCount: 3, duration: 600, owner: OwnersServerJSON.owner($0.0)) }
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

    /// Which playlist each name's tile is, and whose (nil: the user's own, no caption).
    private func winners(_ items: [TVDiscoverItem]) -> [String: String] {
        Dictionary(items.map { ($0.playlist?.id ?? $0.id, $0.owner ?? "mine") }, uniquingKeysWith: { a, _ in a })
    }

    private let ownersWinners = ["p1": "mine", "p3": "mine", "p5": "mine", "p7": "mine", "p9": "mine", "p11": "sam"]

    /// Aurral 2.13 (contract 1): no step 0 and no native read; the name rules alone. Fix round 1 (F1): jordan's own
    /// flows still win their names (the bare-named copy no item could claim carries jordan's item's name), never sam's or
    /// alex's "<owner> - <name>" copy; jordan's are under Yours too; none of Aurral's in Playlists.
    @Test func aurral213NameRulesOnly() async throws {
        let servers = OneVersionServers()
        servers.bootstrapBody = OwnersServerJSON.bootstrap(version: "2.13.0", api: 1, role: "admin")
        let model = try await model(servers)
        #expect(servers.nativeReads == 0)
        #expect(winners(model.discover.items(for: .all)) == ownersWinners)
        #expect(Set(model.discover.items(for: .yours).compactMap { $0.playlist?.id }) == ["p1", "p3", "p5", "p7", "p9"])
        #expect(model.discover.playlistsShown(allLists).map(\.id) == ["p10"])
        #expect(model.defaults.dictionary(forKey: TVDiscoverModel.savedLeftoversKey) == nil, "2.13 has no old copies")
    }

    /// Fix round 1 (F2): jordan's own Navidrome playlist "Road Trip" (no file, owned by jordan) shares its name with sam's
    /// Aurral flow: it stays in Playlists (All and Yours), is never an old copy or sam's, and sam's own copy is sam's tile.
    @Test func theUsersOwnPlainPlaylistStaysInPlaylists() async throws {
        let servers = OneVersionServers()
        servers.statusBody = OwnersServerJSON.status.replacingOccurrences(
            of: #"],"sharedPlaylists""#, with: "," + OwnersServerJSON.flow("o6", "Road Trip", 2, "sam", 15) + #"],"sharedPlaylists""#)
        servers.playlistsBody = OwnersServerJSON.playlists.replacingOccurrences(
            of: "]", with: #",{"id":"p12","name":"sam - Road Trip","songCount":3,"duration":600,"owner":"admin"}]"#)
        servers.nativeBody = OwnersServerJSON.native.replacingOccurrences(
            of: "]", with: #",{"id":"p12","name":"sam - Road Trip","path":"/music/_playlists/sam - Road Trip.m3u"}]"#)
        let model = try await model(servers)
        let lists = allLists + [Playlist(id: "p12", name: "sam - Road Trip", songCount: 3, duration: 600, owner: "admin")]
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p10"])
        #expect(TVPlaylistShow.yours.filter(model.discover.playlistsShown(lists), username: "jordan").map(\.id) == ["p10"])
        #expect((model.defaults.dictionary(forKey: TVDiscoverModel.savedLeftoversKey) as? [String: String])?["p10"] == nil)
        #expect(model.discover.items(for: .all).first { $0.id == "o6" }?.playlist?.id == "p12")
    }

    /// Fix round 1 (F5): a bootstrap kept from an earlier read gives only the contract. An admin's read first; then the
    /// bootstrap fails and Aurral lists jordan as a user who isn't an admin (only jordan's own item): the bare-named file
    /// (an older user's) is never claimed for jordan, and no claim on it is saved.
    @Test func aKeptBootstrapNeverGivesExactNames() async throws {
        let servers = OneVersionServers()
        let model = try await model(servers)
        model.defaults.removeObject(forKey: TVDiscoverModel.savedClaimsKey)
        servers.bootstrapCode = 500
        servers.statusBody = #"{"flows":["# + OwnersServerJSON.flow("f1", "Weekly Flow", 1, "jordan", 20) + #"],"sharedPlaylists":[],"flowStats":{}}"#
        servers.playlistsBody = #"[{"id":"p1","name":"Weekly Flow","songCount":3,"duration":600,"owner":"admin"},{"id":"p2","name":"jordan - Weekly Flow","songCount":3,"duration":600,"owner":"admin"}]"#
        servers.nativeBody = #"[{"id":"p1","name":"Weekly Flow","path":"/music/_playlists/Weekly Flow.m3u"},{"id":"p2","name":"jordan - Weekly Flow","path":"/music/_playlists/jordan - Weekly Flow.m3u"}]"#
        await model.discover.refresh(force: true)
        let claims = model.defaults.dictionary(forKey: TVDiscoverModel.savedClaimsKey) as? [String: String]
        #expect(claims?["f1"] == "p2", "jordan's own \u{201C}jordan - Weekly Flow\u{201D}, never the bare file")
    }

    /// Fix round 2 (N1): jordan's own plain "Late Night" (empty path, owned by jordan) stays in Playlists; after a failed
    /// native read the saved set keeps it there, and sam's bare-named copy (owned by jordan's account too) stays sam's.
    @Test func theSavedOwnPlainSetIsReusedAfterAFailedNativeRead() async throws {
        let servers = OneVersionServers()
        servers.nativeBody = OwnersServerJSON.native.replacingOccurrences(
            of: "]", with: #",{"id":"q2","name":"Late Night","path":""}]"#)
        servers.playlistsBody = OwnersServerJSON.playlists.replacingOccurrences(
            of: "]", with: #",{"id":"q2","name":"Late Night","songCount":3,"duration":600,"owner":"jordan"}]"#)
        let model = try await model(servers)
        let lists = allLists + [Playlist(id: "q2", name: "Late Night", songCount: 3, duration: 600, owner: "jordan")]
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p10", "q2"])
        servers.nativeCode = 500
        await model.discover.refresh(force: true)
        #expect(model.discover.playlistsShown(lists).map(\.id) == ["p10", "q2"], "the saved set, no path this time")
        #expect(model.discover.items(for: .all).first { $0.id == "o5" }?.playlist?.id == "p11", "sam's tile keeps p11")
    }

    /// Fix round 1 (F12): the music server's sign-out, and a typed sign-in as another account, forget every saved key.
    @Test func signOutAndAnotherAccountForgetEverySavedKey() async throws {
        let keys = [TVDiscoverModel.savedIdsKey, TVDiscoverModel.savedClaimsKey, TVDiscoverModel.savedLeftoversKey,
                    TVDiscoverModel.savedUsersOwnPlainKey]   // fix round 2 (N1)
        let servers = OneVersionServers()
        servers.nativeBody = OwnersServerJSON.native.replacingOccurrences(
            of: "]", with: #",{"id":"q1","name":"Weekly Flow","path":""},{"id":"q2","name":"Late Night","path":""}]"#)
        servers.playlistsBody = OwnersServerJSON.playlists.replacingOccurrences(
            of: "]", with: #",{"id":"q1","name":"Weekly Flow","songCount":3,"duration":600,"owner":"admin"},{"id":"q2","name":"Late Night","songCount":3,"duration":600,"owner":"jordan"}]"#)
        let model = try await model(servers)
        #expect(keys.allSatisfy { model.defaults.object(forKey: $0) != nil },
                "ids, claims, an old copy and jordan's own plain \u{201C}Late Night\u{201D} saved")
        #expect(model.defaults.stringArray(forKey: TVDiscoverModel.savedUsersOwnPlainKey) == ["q2"])
        model.signOut()
        #expect(keys.allSatisfy { model.defaults.object(forKey: $0) == nil }, "the music server's sign-out")

        let other = try await self.model(servers)
        #expect(keys.allSatisfy { other.defaults.object(forKey: $0) != nil })
        try await other.signIn(TVSignInForm(source: .navidrome, address: "https://music.example", username: "sam",
                                            password: "test-password-not-real"))
        #expect(keys.allSatisfy { other.defaults.object(forKey: $0) == nil }, "a typed sign-in as another account")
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

    /// A failed bootstrap or native read is no evidence: no step 0, Discover still loads, and nothing of Aurral's is in
    /// Playlists. Fix round 1 (F1): jordan's own flows still win their names under All and Yours.
    @Test func aFailedEvidenceReadNeverFailsDiscover() async throws {
        let servers = OneVersionServers()
        servers.bootstrapCode = 500
        let model = try await model(servers)
        #expect(model.discover.phase == .loaded)
        #expect(servers.nativeReads == 0, "the contract isn't known: no native read")
        #expect(winners(model.discover.items(for: .all)) == ownersWinners)
        #expect(model.discover.playlistsShown(allLists).map(\.id) == ["p10"])

        let other = OneVersionServers()
        other.nativeCode = 500
        let second = try await self.model(other)
        #expect(second.discover.phase == .loaded)
        #expect(winners(second.discover.items(for: .all)) == ownersWinners)
        #expect(Set(second.discover.items(for: .yours).compactMap { $0.playlist?.id }) == ["p1", "p3", "p5", "p7", "p9"])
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
