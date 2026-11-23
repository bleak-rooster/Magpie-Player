import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Aurral 3 (app contract 2) in front of the stub Aurral: the bootstrap says `appVersion` 3.0.1 and `api.version` 2, the
/// status names the static playlists `staticPlaylists` (with `createdAt`), as Aurral 3.0.1 serves them. Everything else
/// is the stub's (round 29 B's tests build the v3 shapes here; A's stub v2 mode is A's).
final class Aurral3Routing: HTTPTransport, @unchecked Sendable {
    let inner = AurralRouting()
    private let lock = NSLock()
    private var _contract2 = true
    /// The contract served: 2 (Aurral 3) or 2.13's 1.
    var contract2: Bool {
        get { lock.withLock { _contract2 } }
        set { lock.withLock { _contract2 = newValue } }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await inner.send(request)
        guard contract2, request.url?.host == inner.aurral.host, response.statusCode == 200,
              var body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return (data, response) }
        switch request.url?.path {
        case "/api/health/bootstrap":
            body["appVersion"] = "3.0.1"
            var api = body["api"] as? [String: Any] ?? [:]
            api["version"] = 2
            api["features"] = [String]()
            body["api"] = api
            body["downloadSources"] = nil
        case "/api/playlists/status":
            body["staticPlaylists"] = body["sharedPlaylists"]
            body["sharedPlaylists"] = nil
            // Fix round 1 (I1): Aurral 3 dates every flow (ms since 1970); the stub's all share one moment.
            body["flows"] = (body["flows"] as? [[String: Any]])?.map { flow in
                var flow = flow
                if flow["createdAt"] == nil { flow["createdAt"] = 1_763_000_000_000 }
                return flow
            }
        default:
            return (data, response)
        }
        return ((try? JSONSerialization.data(withJSONObject: body)) ?? data, response)
    }
}

/// Round 29 B (owner, 2026-11-23, item 3): "The ability to split playlists and flows based on the user is lost. Right
/// now every flow comes up twice since I can see everyone's flows and playlists when I want to only see it once based on
/// whoever the flow/playlist belongs to." Q6: "When off, I don't see any flows in Discover but I see all playlists
/// within Playlists." (D359–D364; plan §7.1.) Against the stub Aurral and a mock Navidrome, never the owner's.
@MainActor @Suite(.serialized) final class OneRowPerFlowAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "OneRowPerFlowAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "OneRowPerFlowAppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = Aurral3Routing()
    let nav = DiscoverNavidrome()
    let aurralStore = MemoryAurralStore()
    let lidarrStore = MemoryLidarrStore()
    var aurral: StubAurral { transport.inner.aurral }
    var navidrome: MockTransport { transport.inner.navidrome }

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    static let server = URL(string: "http://192.168.1.2:4533")!
    static let jordanPassword = "jordan-pw"

    func makeModel() -> AppModel {
        AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(),
                 aurralStore: aurralStore, matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                 probeTransport: transport, engine: FakeEngine(), defaults: defaults, systemNowPlaying: false,
                 notifications: false, network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
    }

    // MARK: - The Q6 fixture

    /// One Navidrome playlist as Navidrome's native `/api/playlist` lists it (owner: the first admin, as for every
    /// imported playlist file).
    struct NativeRow: Sendable { var id: String; var name: String; var path: String; var sync: Bool; var owner = "admin" }

    /// Navidrome's native playlists (`/api/playlist`): what Q6 fixes. Nil: the route answers 404 (an old Navidrome, or
    /// one that refuses the native API).
    final class NativeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _rows: [NativeRow]? = []
        var rows: [NativeRow]? {
            get { lock.withLock { _rows } }
            set { lock.withLock { _rows = newValue } }
        }
    }
    let nativeBox = NativeBox()
    var natives: [NativeRow]? {
        get { nativeBox.rows }
        set { nativeBox.rows = newValue }
    }
    /// Every native request seen (v1 must never ask).
    var nativeAsks: Int { navidrome.requests.filter { $0.url?.path.hasSuffix("/api/playlist") == true }.count }

    /// Q6 (plan §7.1): jordan (admin, signed in) owns the flows "Chill" and "Focus" and the playlist "Road Trip"; sam
    /// owns the flow "Gym" and the playlist "Indie Picks". Navidrome (owner: its admin, for every imported copy) holds
    /// each flow twice with the same songs, at `/music/_playlists/<name>.m3u` and at 2.13's old
    /// `/music/aurral-weekly-flow/_playlists/<name>.m3u`, and each playlist once at `/music/_playlists/<name>.m3u`; plus
    /// the owner's own "Mixtape" (made in Navidrome: no file).
    /// `chillOld`: the old copy's songs (H5: last week's, "c0" is "Chill Zero", a song of the flow's last run).
    func q6Fixture(chillOld: [String] = ["c1", "c2"]) {
        func song(_ id: String, _ title: String, library: Int = 2) -> DiscoverNavidrome.Entry {
            DiscoverNavidrome.Entry(id: id, title: title, artist: "Low", duration: 200, mbid: nil, library: library)
        }
        let songs = [song("c0", "Chill Zero"), song("c1", "Chill One"), song("c2", "Chill Two"), song("f1", "Focus One"), song("f2", "Focus Two"),
                     song("g1", "Gym One"), song("g2", "Gym Two"), song("r1", "Road One"), song("r2", "Road Two"),
                     song("i1", "Indie One"), song("i2", "Indie Two"), song("m1", "Mine One", library: 1),
                     song("m2", "Mine Two", library: 1)]
        nav.songs = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        nav.lists = [
            "pl-chill": ("Chill", ["c1", "c2"]), "pl-chill-old": ("Chill", chillOld),
            "pl-focus": ("Focus", ["f1", "f2"]), "pl-focus-old": ("Focus", ["f1", "f2"]),
            "pl-gym": ("Gym", ["g1", "g2"]), "pl-gym-old": ("Gym", ["g1", "g2"]),
            "pl-road": ("Road Trip", ["r1", "r2"]), "pl-indie": ("Indie Picks", ["i1", "i2"]),
            "pl-own": ("Mixtape", ["m1", "m2"]),
        ]
        natives = [
            NativeRow(id: "pl-chill", name: "Chill", path: "/music/_playlists/Chill.m3u", sync: true),
            NativeRow(id: "pl-chill-old", name: "Chill", path: "/music/aurral-weekly-flow/_playlists/Chill.m3u", sync: true),
            NativeRow(id: "pl-focus", name: "Focus", path: "/music/_playlists/Focus.m3u", sync: true),
            NativeRow(id: "pl-focus-old", name: "Focus", path: "/music/aurral-weekly-flow/_playlists/Focus.m3u", sync: true),
            NativeRow(id: "pl-gym", name: "Gym", path: "/music/_playlists/Gym.m3u", sync: true),
            NativeRow(id: "pl-gym-old", name: "Gym", path: "/music/aurral-weekly-flow/_playlists/Gym.m3u", sync: true),
            NativeRow(id: "pl-road", name: "Road Trip", path: "/music/_playlists/Road Trip.m3u", sync: true),
            NativeRow(id: "pl-indie", name: "Indie Picks", path: "/music/_playlists/Indie Picks.m3u", sync: true),
            NativeRow(id: "pl-own", name: "Mixtape", path: "", sync: false),
        ]
        aurral.useAurral213()
        aurral.addUser(id: 3, username: "jordan", password: Self.jordanPassword, role: "admin")
        aurral.addUser(id: 2, username: "sam", password: "sam-pw")
        aurral.setFlows([.init(id: "flow-chill", name: "Chill", ownerUserId: 3), .init(id: "flow-focus", name: "Focus", ownerUserId: 3),
                         .init(id: "flow-gym", name: "Gym", ownerUserId: 2)])
        aurral.setJobs([
            .init(flowId: "flow-chill", artistName: "Low", trackName: "Chill One", durationMs: 200_000),
            .init(flowId: "flow-chill", artistName: "Low", trackName: "Chill Two", durationMs: 200_000),
            .init(flowId: "flow-focus", artistName: "Low", trackName: "Focus One", durationMs: 200_000),
            .init(flowId: "flow-focus", artistName: "Low", trackName: "Focus Two", durationMs: 200_000),
            .init(flowId: "flow-gym", artistName: "Low", trackName: "Gym One", durationMs: 200_000),
            .init(flowId: "flow-gym", artistName: "Low", trackName: "Gym Two", durationMs: 200_000),
        ] + (chillOld.contains("c0")
            ? [StubAurral.Job(flowId: "flow-chill", artistName: "Low", trackName: "Chill Zero", durationMs: 200_000)] : []))
        aurral.addSharedPlaylist(id: "sp-road", name: "Road Trip", provider: nil, owner: 3,
                                 songs: [("Road One", "Low", 200_000), ("Road Two", "Low", 200_000)])
        aurral.addSharedPlaylist(id: "sp-indie", name: "Indie Picks", provider: "spotify-playlist", owner: 2,
                                 songs: [("Indie One", "Low", 200_000), ("Indie Two", "Low", 200_000)])
    }

    /// Navidrome's native playlist list, as v0.64.2 answers `/api/playlist` (paged, `X-Total-Count`).
    func installNatives() {
        let box = nativeBox
        navidrome.stub(pathSuffix: "/api/playlist") { request in
            guard let rows = box.rows else { return .init(status: 404) }
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let start = query.first { $0.name == "_start" }?.value.flatMap(Int.init) ?? 0
            let end = query.first { $0.name == "_end" }?.value.flatMap(Int.init) ?? rows.count
            let page = rows.dropFirst(start).prefix(max(0, end - start))
            let json = page.map { row -> [String: Any] in
                ["id": row.id, "name": row.name, "ownerId": "u1", "ownerName": row.owner, "path": row.path, "sync": row.sync,
                 "songCount": 2, "public": false, "createdAt": "2026-11-20T00:00:00.000000000Z"]
            }
            return .init(status: 200, body: (try? JSONSerialization.data(withJSONObject: json)) ?? Data("[]".utf8),
                         headers: ["X-Total-Count": "\(rows.count)"])
        }
    }

    func signedIn() async throws -> AppModel {
        nav.install(on: navidrome)
        installNatives()
        let model = makeModel()
        try await model.signIn(urls: [Self.server], username: "admin", password: "pw")
        await model.refreshMusicFolders()
        _ = try await model.connectAurral(base: aurral.base, username: "jordan", password: Self.jordanPassword)
        await model.refreshDiscover(force: true)
        await model.scopeIndexRefresh?.value
        return model
    }

    // MARK: - What each surface lists

    struct Row: Equatable, CustomStringConvertible {
        var name: String
        var caption: String?
        var key: String
        var description: String { "\(name)[\(caption ?? "-")](\(key))" }
    }

    /// Library › Discover's rows as (name, caption, Navidrome or Aurral id), sorted by key.
    func rows(_ model: AppModel) async throws -> [Row] {
        try await model.discoverRows().map { row in
            let key: String = switch row.link {
            case .item(let item, _): "item:" + item.id
            case .playlist(let playlist): playlist.id
            }
            return Row(name: row.name, caption: model.discoverOwnerCaption(row: row), key: key)
        }.sorted { $0.key < $1.key }
    }

    struct Lists: Equatable {
        var discover: Set<String>, carDiscover: Set<String>, homeFlows: Set<String>
        var all: Set<String>, yours: Set<String>, home: Set<String>, car: Set<String>
    }

    func lists(_ model: AppModel) async throws -> Lists {
        let library = try await model.libraryPlaylists()
        let car = CarPlayLibraryAdapter(model: model)
        let shelves = try await model.homeShelves(for: [.playlists, .discover])
        func shelf(_ section: HomeSection) -> Set<String> {
            Set((shelves.first { $0.section == section }?.items ?? []).compactMap { item in
                if case .playlist(let p) = item { return p.id }
                return nil
            })
        }
        return Lists(discover: Set(try await model.discoverPlaylists().map(\.id)),
                     carDiscover: Set(try await car.discoverPlaylists().map(\.id)),
                     homeFlows: shelf(.discover),
                     all: Set(model.shownPlaylists(library, .all).map(\.id)),
                     yours: Set(model.shownPlaylists(library, .yours).map(\.id)),
                     home: shelf(.playlists),
                     car: Set(try await car.playlists().map(\.id)))
    }

    static let aurralCopies: Set<String> = ["pl-chill", "pl-chill-old", "pl-focus", "pl-focus-old", "pl-gym", "pl-gym-old",
                                            "pl-road", "pl-indie"]
    static let oldCopies: Set<String> = ["pl-chill-old", "pl-focus-old", "pl-gym-old"]

    // MARK: - Q6 (plan §7.1): the owner's picture, then one row per item

    /// Switch off: Chill, Focus and Road Trip once each (In Discover, the default), jordan's; nothing of sam's.
    /// Before the fix: no flow at all (each flow's two copies tie, so neither is claimed and both wait under everyone's).
    @Test func q6_switchOffShowsEachOwnItemOnce() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(!model.showEveryonesFlows)
        let shown = try await rows(model)
        #expect(shown == [Row(name: "Chill", caption: nil, key: "pl-chill"), Row(name: "Focus", caption: nil, key: "pl-focus"),
                          Row(name: "Road Trip", caption: nil, key: "pl-road")], "switch off: \(shown)")
        let flows = shown.filter { ["Chill", "Focus", "Gym"].contains($0.name) }
        #expect(flows.count == 2, "switch off: \(flows.count) flow rows")
        let l = try await lists(model)
        #expect(l.discover == ["pl-chill", "pl-focus", "pl-road"] && l.carDiscover == l.discover && l.homeFlows == l.discover,
                "\(l)")
    }

    /// Library › Playlists (All and Yours), Home's Playlists shelf and the car's Playlists hold none of the Aurral copies:
    /// only the owner's own Mixtape. Before the fix (the contract-2 rename unread): every Aurral copy.
    @Test func q6_playlistsHoldNoAurralCopies() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        let l = try await lists(model)
        for (name, list) in [("All", l.all), ("Yours", l.yours), ("Home", l.home), ("car", l.car)] {
            #expect(list.intersection(Self.aurralCopies).isEmpty, "\(name) lists Aurral copies: \(list.sorted())")
            #expect(list == ["pl-own"], "\(name): \(list.sorted())")
        }
        model.showEveryonesFlows = true
        let everyone = try await lists(model)
        #expect(everyone.all == ["pl-own"] && everyone.car == ["pl-own"], "everyone's never reaches Playlists: \(everyone)")
    }

    /// Switch on: each of the five once; sam's with "sam". Before the fix: two rows per flow, no caption.
    @Test func q6_switchOnEveryItemOnceWithCaption() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        model.showEveryonesFlows = true
        let shown = try await rows(model)
        let wanted = [Row(name: "Chill", caption: nil, key: "pl-chill"), Row(name: "Focus", caption: nil, key: "pl-focus"),
                      Row(name: "Gym", caption: "sam", key: "pl-gym"), Row(name: "Indie Picks", caption: "sam", key: "pl-indie"),
                      Row(name: "Road Trip", caption: nil, key: "pl-road")]
        #expect(shown == wanted, "switch on: \(shown)")
        for flow in ["Chill", "Focus", "Gym"] {
            #expect(shown.filter { $0.name == flow }.count == 1, "\(flow): \(shown.filter { $0.name == flow }.count) rows")
        }
    }

    /// The two older flow copies of jordan's and sam's one are hidden everywhere and counted: 3 (Settings' line).
    @Test func q6_leftoversCounted() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(model.placementOldCopiesCount == 3)
        for placement in AurralPlaylistPlacement.allCases {
            model.aurralPlaylistPlacement = placement
            for everyone in [false, true] {
                model.showEveryonesFlows = everyone
                let l = try await lists(model)
                let shown = try await rows(model)
                for list in [l.discover, l.carDiscover, l.homeFlows, l.all, l.yours, l.home, l.car] {
                    #expect(list.intersection(Self.oldCopies).isEmpty, "\(placement), everyone \(everyone): \(l)")
                }
                #expect(Set(shown.map(\.key)).intersection(Self.oldCopies).isEmpty, "\(placement): \(shown)")
                #expect(model.isDiscoverPlaylist(id: "pl-chill-old"), "an old copy is still Aurral's")
            }
        }
    }

    // MARK: - D362: old copies

    /// An old copy is never in Playlists, whatever the choice (In Discover and Playlists lists flows there: never an old
    /// copy), and never the user's own Aurral playlist.
    @Test func leftover_neverInPlaylists() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        model.aurralPlaylistPlacement = .inBoth
        let l = try await lists(model)
        #expect(l.all.isSuperset(of: ["pl-chill", "pl-focus"]), "In both lists the user's flows in All: \(l)")
        #expect(l.all.intersection(Self.oldCopies).isEmpty && l.car.intersection(Self.oldCopies).isEmpty, "\(l)")
        #expect(model.ownAurralPlaylistIds.intersection(Self.oldCopies).isEmpty)
        #expect(model.placementPass().leavesOutOfPlaylists(Playlist(id: "pl-chill-old", name: "Chill", songCount: 2, duration: 0)))
    }

    /// The old copies are saved per account (a relaunch hides and counts them before any read), never read for songs
    /// again, and forgotten at sign-out.
    @Test func leftover_countSavedAndForgotten() async throws {
        q6Fixture()
        let model = try await signedIn()
        let scope = try #require(model.navidromeScope)
        #expect(model.discoverLeftovers == ["pl-chill-old": "flow-chill", "pl-focus-old": "flow-focus", "pl-gym-old": "flow-gym"])
        func songReads(_ id: String) -> Int {
            navidrome.requests.filter { $0.url?.path.hasSuffix("/rest/getPlaylist") == true
                && URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value == id }.count
        }
        let readsBefore = songReads("pl-chill-old")
        await model.refreshDiscover(force: true)
        #expect(songReads("pl-chill-old") == readsBefore, "an old copy is never read for songs again")
        #expect(model.discoverLeftoverCount == 3)
        aurral.setStatusFailure(500)   // a cold start with Aurral not answering: as saved
        let relaunched = makeModel()
        relaunched.resumeSavedSession()
        #expect(relaunched.aurralSetUp && relaunched.navidromeScope == scope)
        await relaunched.refreshDiscover(force: true)
        #expect(relaunched.discoverLeftoverCount == 3 && relaunched.hiddenDiscoverPlaylistIds.isSuperset(of: Self.oldCopies))
        relaunched.showEveryonesFlows = true
        let phone = Set(try await relaunched.discoverPlaylists().map(\.id))
        #expect(phone.intersection(Self.oldCopies).isEmpty, "\(phone)")
        aurral.setStatusFailure(nil)
        model.signOut()
        #expect(defaults.object(forKey: AppModel.discoverLeftoversKey(scope)) == nil)
    }

    /// Nothing is ever sent about an old copy: every request to Navidrome stays a read (no playlist edit or delete).
    @Test func leftover_nothingSent() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        let writes = navidrome.requests.filter { request in
            let path = request.url?.path ?? ""
            return ["updatePlaylist", "deletePlaylist", "createPlaylist"].contains { path.hasSuffix("/rest/" + $0) }
                || (request.httpMethod ?? "GET") != "GET" && !path.hasSuffix("/auth/login")
        }
        #expect(writes.isEmpty, "\(writes.compactMap(\.url))")
        #expect(nativeAsks >= 1)
    }

    // MARK: - D363: offline

    /// H5: last week's old copy of Chill (downloaded on Aurral 2.13) beside Aurral 3's new one: one offline row, the new
    /// copy's, with the songs of both once each; it opens with all of them.
    @Test func h5_offlineOneRowPerFlow() async throws {
        q6Fixture(chillOld: ["c0", "c1"])
        transport.contract2 = false   // before the upgrade: 2.13, and no Aurral 3 file yet
        nav.lists["pl-chill"] = nil
        let model = try await signedIn()
        defer { model.signOut() }
        model.updatePreferences { $0.downloads.preDownload = 0 }
        _ = try await model.discoverPlaylists()
        _ = try await model.openDiscoverPage(playlistId: "pl-chill-old", fresh: false, waitForRead: false) { _ in }
        model.download([Self.song("c0", "Chill Zero")], reason: .song)
        await model.downloads!.settled()
        // The upgrade: Aurral 3 writes `_playlists/Chill.m3u` and Navidrome imports it.
        transport.contract2 = true
        nav.lists["pl-chill"] = ("Chill", ["c1", "c2"])
        await model.refreshAurralCapabilities(force: true)
        await model.refreshDiscover(force: true)
        #expect(model.isDiscoverLeftover("pl-chill-old"))
        _ = try await model.discoverPlaylists()
        _ = try await model.openDiscoverPage(playlistId: "pl-chill", fresh: false, waitForRead: false) { _ in }
        model.download([Self.song("c1", "Chill One"), Self.song("c2", "Chill Two")], reason: .song)
        await model.downloads!.settled()
        model.updatePreferences { $0.downloads.offlineMode = .on }
        #expect(model.isOffline)
        let flows = await model.offlineFlows()
        let chills = flows.filter { $0.name == "Chill" }
        #expect(chills.map(\.id) == ["pl-chill"], "one row: \(flows.map(\.id))")
        #expect(chills.first?.songCount == 3)
        #expect(!(await model.offlineDiscoverFlows()).map(\.id).contains("pl-chill-old"))
        let page = try #require(await model.offlineFlowPage(id: "pl-chill"))
        #expect(page.songs.map(\.id) == ["c1", "c2", "c0"])
        #expect(await model.offlineFlowPage(id: "pl-chill-old") == nil, "the old copy is never a row of its own")
    }

    // MARK: - D361: only on Aurral 3; 2.13 unchanged

    /// 2.13 (contract 1): no native read, no step 0, no old copies: Discover as it was (the tie stands, D202–D205).
    @Test func v213_identityUnchanged() async throws {
        q6Fixture()
        transport.contract2 = false
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(nativeAsks == 0, "nothing is asked of Navidrome's native playlist list on 2.13")
        #expect(model.discoverLeftoverCount == 0 && model.discoverOnAurral3 == false)
        model.showEveryonesFlows = true
        let shown = try await rows(model)
        #expect(shown.filter { $0.name == "Chill" }.count == 2, "2.13's rules as before: \(shown)")
    }

    /// No file evidence (Navidrome refuses its native list): D203 decides as before, and nothing is hidden as old.
    @Test func step0_nativeFailureMeansNoEvidence() async throws {
        q6Fixture()
        natives = nil
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(nativeAsks >= 1)
        #expect(model.discoverLeftoverCount == 0)
        model.showEveryonesFlows = true
        #expect(try await rows(model).filter { $0.name == "Chill" }.count == 2)
    }

    /// Step 0's claims are saved like proven ones (D204): before the next read's native answer (here: never again), the
    /// file copy stays the flow's and the old copy stays hidden.
    @Test func step0_claimSavedAsProven() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        let scope = try #require(model.navidromeScope)
        let claims = try #require(model.savedDiscoverClaims(scope: scope))
        #expect(claims["flow-chill"] == "pl-chill" && claims["flow-focus"] == "pl-focus" && claims["flow-gym"] == "pl-gym")
        natives = nil
        await model.refreshDiscover(force: true)
        #expect(try await rows(model).map(\.key) == ["pl-chill", "pl-focus", "pl-road"])
    }

    // MARK: - D364: others' playlists, the non-admin hint

    /// A user who isn't Navidrome's admin sees none of Aurral 3's private copies: their own items keep D271's rows ("Not
    /// ready yet"). Round 29 E1 (carry-in 4, D364, D376): Aurral only can be chosen on Aurral 3, so their own rows carry
    /// the hint; it stays hidden for others' rows and once Aurral only is on.
    @Test func nonAdmin_itemRowsWithHint() async throws {
        q6Fixture()
        nav.lists = ["pl-own": ("Mixtape", ["m1", "m2"])]
        natives = [NativeRow(id: "pl-own", name: "Mixtape", path: "", sync: false)]
        aurral.setRole("user", for: "jordan")
        aurral.setPermissions(AurralPermissions(accessFlow: true, addArtist: true, addAlbum: true), for: "jordan")
        let model = try await signedIn()
        defer { model.signOut() }
        let shown = try await rows(model)
        // Fix round 3: with A's contract 2 capabilities, the user's own flows with no copy are Your flows' rows (round
        // 16, never a second one here); the playlist is a row of its own (D271).
        #expect(Set(shown.map(\.key)) == ["item:sp-road"], "\(shown)")
        #expect(Set(model.unpublishedRecipeFlows.map(\.id)) == ["flow-chill", "flow-focus"])
        for row in model.discover.itemRows {
            #expect(model.discoverItemState(row.item, mine: row.mine).text == DiscoverPagesCopy.notReady)
            #expect(model.discoverItemHint(row.item, mine: row.mine) == (row.mine ? DiscoverLeftoversCopy.aurralOnlyHint : nil))
        }
        #expect(model.aurralOnlyCanBeChosen)
        #expect(DiscoverLeftoversCopy.aurralOnlyHint
                == "Plays when your library plays from Aurral only. You can switch in Settings \u{203A} Aurral.")
    }

    // MARK: - Setups

    /// Without Aurral the copies are ordinary playlists and nothing of this runs (no native read, nothing hidden); with
    /// Aurral 3, the Q6 fix. Fix round 1 (M4): each with and without Lidarr (Navidrome alone; + Lidarr; + Aurral; all).
    @Test(arguments: [false, true]) func fourSetups_identity(_ lidarr: Bool) async throws {
        if lidarr { try lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")) }
        q6Fixture()
        nav.install(on: navidrome)
        installNatives()
        let alone = makeModel()
        try await alone.signIn(urls: [Self.server], username: "admin", password: "pw")
        await alone.refreshMusicFolders()
        let library = try await alone.libraryPlaylists()
        #expect(Set(alone.shownPlaylists(library, .all).map(\.id)) == Self.aurralCopies.union(["pl-own"]))
        #expect(nativeAsks == 0 && alone.discoverLeftoverCount == 0 && alone.discoverOnAurral3 == nil)
        _ = try await alone.connectAurral(base: aurral.base, username: "jordan", password: Self.jordanPassword)
        await alone.refreshDiscover(force: true)
        defer { alone.signOut() }
        #expect(try await rows(alone).map(\.key) == ["pl-chill", "pl-focus", "pl-road"])
        #expect(alone.discoverLeftoverCount == 3)
        #expect((alone.lidarr != nil) == lidarr)
    }

    // MARK: - Fix round 1

    /// I1: jordan's and sam's flows are both "Chill", made at the same moment. Aurral names the files in its own order
    /// (the first listed keeps "Chill.m3u", the other gets "<user> - Chill.m3u"); whatever that order, jordan's row is
    /// jordan's copy and sam's is sam's ("sam" under it), and a file is never claimed or saved as proven for the other.
    @Test(arguments: [true, false]) func crossOwner_sameNameSameTime(_ samListedFirst: Bool) async throws {
        // Fix round 3 (m2a): flow songs carry their MusicBrainz recording ids (Aurral tags what it fetches); another user's
        // flow is matched by recording id only.
        let recordings = ["Jordan One": "11111111-1111-4111-8111-111111111111", "Jordan Two": "22222222-2222-4222-8222-222222222222",
                          "Sam One": "33333333-3333-4333-8333-333333333333", "Sam Two": "44444444-4444-4444-8444-444444444444"]
        func entry(_ id: String, _ title: String) -> DiscoverNavidrome.Entry {
            DiscoverNavidrome.Entry(id: id, title: title, artist: "Low", duration: 200, mbid: recordings[title], library: 2)
        }
        nav.songs = Dictionary(uniqueKeysWithValues: [entry("j1", "Jordan One"), entry("j2", "Jordan Two"),
                                                      entry("s1", "Sam One"), entry("s2", "Sam Two")].map { ($0.id, $0) })
        let jordansFile = samListedFirst ? "jordan - Chill" : "Chill", samsFile = samListedFirst ? "Chill" : "sam - Chill"
        nav.lists = ["pl-j": (jordansFile, ["j1", "j2"]), "pl-s": (samsFile, ["s1", "s2"])]
        natives = [NativeRow(id: "pl-j", name: jordansFile, path: "/music/_playlists/\(jordansFile).m3u", sync: true),
                   NativeRow(id: "pl-s", name: samsFile, path: "/music/_playlists/\(samsFile).m3u", sync: true)]
        aurral.useAurral213()
        aurral.addUser(id: 3, username: "jordan", password: Self.jordanPassword, role: "admin")
        aurral.addUser(id: 2, username: "sam", password: "sam-pw")
        let jordans = StubAurral.Flow(id: "flow-j", name: "Chill", ownerUserId: 3)
        let sams = StubAurral.Flow(id: "flow-s", name: "Chill", ownerUserId: 2)
        aurral.setFlows(samListedFirst ? [sams, jordans] : [jordans, sams])
        aurral.setJobs(["Jordan One", "Jordan Two"].map {
            .init(flowId: "flow-j", artistName: "Low", trackName: $0, trackMbid: recordings[$0], durationMs: 200_000)
        } + ["Sam One", "Sam Two"].map {
            .init(flowId: "flow-s", artistName: "Low", trackName: $0, trackMbid: recordings[$0], durationMs: 200_000)
        })
        let model = try await signedIn()
        defer { model.signOut() }
        let scope = try #require(model.navidromeScope)
        let saved = model.savedDiscoverClaims(scope: scope) ?? [:]
        #expect(saved["flow-j"] != "pl-s" && saved["flow-s"] != "pl-j", "never saved for the other: \(saved)")
        let off = try await rows(model)
        #expect(off == [Row(name: jordansFile, caption: nil, key: "pl-j")], "only mine: \(off)")
        model.showEveryonesFlows = true
        let all = try await rows(model)
        #expect(all.filter { $0.key == "pl-j" } == [Row(name: jordansFile, caption: nil, key: "pl-j")], "\(all)")
        #expect(!all.contains { $0.key == "pl-s" && $0.caption == nil }, "sam's copy is never shown as jordan's: \(all)")
        let wanted = [Row(name: jordansFile, caption: nil, key: "pl-j"), Row(name: samsFile, caption: "sam", key: "pl-s")]
        let note = "everyone's: \(all); saved \(saved); pl-s Aurral's: \(model.isDiscoverPlaylist(id: "pl-s"))"
        // Fix round 2 (F1, D182 amended): sam's bare "Chill" is judged against every same-named flow's songs, sam's
        // included, so it stays Aurral's (never the signed-in user's own) and D203's songs step gives it to sam.
        #expect(all == wanted, "\(note)")
        #expect(model.isDiscoverPlaylist(id: "pl-s"), "sam's copy never leaves Discover as jordan's own")
        #expect(!model.ownPlaylistIds.contains("pl-s"))
        let library = try await model.libraryPlaylists()
        #expect(!model.shownPlaylists(library, .all).map(\.id).contains("pl-s"), "never in jordan's Playlists")
        #expect(model.discoverLeftoverCount == 0)
    }

    /// Fix round 3 (m2a, D182 as amended): jordan's own Navidrome playlist "Chill" (made in Navidrome, from his main
    /// library) shares one song's artist and title with sam's flow "Chill", but no recording id. Another user's flow counts
    /// only by recording id, so it is still proven jordan's own: in his Playlists (All and Yours), never Discover's.
    @Test func m2a_ownSameNamedSharingATitleStaysYours() async throws {
        func entry(_ id: String, _ title: String, library: Int) -> DiscoverNavidrome.Entry {
            DiscoverNavidrome.Entry(id: id, title: title, artist: "Low", duration: 200, mbid: nil, library: library)
        }
        nav.songs = Dictionary(uniqueKeysWithValues: [entry("j1", "Jordan One", library: 2), entry("j2", "Jordan Two", library: 2),
                                                      entry("s1", "Sam One", library: 2), entry("s2", "Sam Two", library: 2),
                                                      entry("m1", "Mine One", library: 1), entry("m2", "Sam One", library: 1)]
            .map { ($0.id, $0) })
        nav.lists = ["pl-j": ("Chill", ["j1", "j2"]), "pl-s": ("sam - Chill", ["s1", "s2"]), "pl-mine": ("Chill", ["m1", "m2"])]
        natives = [NativeRow(id: "pl-j", name: "Chill", path: "/music/_playlists/Chill.m3u", sync: true),
                   NativeRow(id: "pl-s", name: "sam - Chill", path: "/music/_playlists/sam - Chill.m3u", sync: true),
                   NativeRow(id: "pl-mine", name: "Chill", path: "", sync: false)]
        aurral.useAurral213()
        aurral.addUser(id: 3, username: "jordan", password: Self.jordanPassword, role: "admin")
        aurral.addUser(id: 2, username: "sam", password: "sam-pw")
        aurral.setFlows([.init(id: "flow-j", name: "Chill", ownerUserId: 3), .init(id: "flow-s", name: "Chill", ownerUserId: 2)])
        aurral.setJobs(["Jordan One", "Jordan Two"].map { .init(flowId: "flow-j", artistName: "Low", trackName: $0, durationMs: 200_000) }
            + ["Sam One", "Sam Two"].map { .init(flowId: "flow-s", artistName: "Low", trackName: $0, durationMs: 200_000) })
        let model = try await signedIn()
        defer { model.signOut() }
        await model.refreshDiscover(force: true)
        let library = try await model.libraryPlaylists()
        let all = Set(model.shownPlaylists(library, .all).map(\.id)), yours = Set(model.shownPlaylists(library, .yours).map(\.id))
        #expect(all.contains("pl-mine") && yours.contains("pl-mine"), "all \(all), yours \(yours)")
        #expect(!model.isDiscoverPlaylist(id: "pl-mine") && model.ownPlaylistIds.contains("pl-mine"))
        #expect(!model.isDiscoverLeftover("pl-mine"))
        #expect(model.isDiscoverPlaylist(id: "pl-s"), "sam's copy is still Aurral's")
    }

    /// M7: an old copy without a file that the signed-in Navidrome user owns (it may be their own playlist) stays hidden
    /// but isn't counted in Settings' line ("you can delete it in Navidrome" never points at their own); one another
    /// Navidrome user owns (Aurral 2.13's login) is counted.
    @Test func leftover_ownFilelessHiddenNotCounted() async throws {
        q6Fixture()
        nav.lists["pl-chill-api"] = ("jordan - Chill", ["c1", "c2"])
        nav.lists["pl-focus-api"] = ("jordan - Focus", ["f1", "f2"])
        natives = (natives ?? []) + [NativeRow(id: "pl-chill-api", name: "jordan - Chill", path: "", sync: false),
                                     NativeRow(id: "pl-focus-api", name: "jordan - Focus", path: "", sync: false, owner: "aurral")]
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(model.isDiscoverLeftover("pl-chill-api") && model.isDiscoverLeftover("pl-focus-api"))
        #expect(model.discoverLeftoverCount == 4, "3 file copies + the other user's API copy")
        #expect(model.placementOldCopiesCount == 4)
        model.showEveryonesFlows = true
        let l = try await lists(model)
        for list in [l.discover, l.carDiscover, l.homeFlows, l.all, l.yours, l.home, l.car] {
            #expect(list.isDisjoint(with: ["pl-chill-api", "pl-focus-api"]), "\(l)")
        }
    }

    /// M5: the old copies go with another Aurral user (a new sign-in to Aurral as sam).
    @Test func leftover_forgottenOnAurralUserSwitch() async throws {
        q6Fixture()
        let model = try await signedIn()
        defer { model.signOut() }
        let scope = try #require(model.navidromeScope)
        #expect(model.discoverLeftoverCount == 3)
        _ = try await model.connectAurral(base: aurral.base, username: "sam", password: "sam-pw")
        #expect(defaults.object(forKey: AppModel.discoverLeftoversKey(scope)) == nil)
        #expect(model.discoverLeftoverCount == 0)
    }

    /// M5: another Navidrome account never sees this one's old copies (they are this account's); signing out forgets them.
    @Test func leftover_forgottenOnNavidromeAccountSwitch() async throws {
        q6Fixture()
        let model = try await signedIn()
        let scope = try #require(model.navidromeScope)
        #expect(model.discoverLeftoverCount == 3)
        try await model.signIn(urls: [Self.server], username: "alex", password: "pw")
        #expect(model.navidromeScope != scope)
        #expect(model.discoverLeftoverCount == 0 && model.hiddenDiscoverPlaylistIds.isDisjoint(with: Self.oldCopies))
        let alexScope = try #require(model.navidromeScope)
        model.signOut()
        #expect(defaults.object(forKey: AppModel.discoverLeftoversKey(alexScope)) == nil)
    }

    static func song(_ id: String, _ title: String) -> Song {
        Song(id: id, title: title, artist: "Low", album: "A", duration: 200)
    }
}
