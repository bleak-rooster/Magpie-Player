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
        AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                 aurralStore: aurralStore, matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                 probeTransport: transport, engine: FakeEngine(), defaults: defaults, systemNowPlaying: false,
                 notifications: false, network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
    }

    // MARK: - The Q6 fixture

    /// One Navidrome playlist as Navidrome's native `/api/playlist` lists it (owner: the first admin, as for every
    /// imported playlist file).
    struct NativeRow: Sendable { var id: String; var name: String; var path: String; var sync: Bool }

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
    func q6Fixture() {
        func song(_ id: String, _ title: String, library: Int = 2) -> DiscoverNavidrome.Entry {
            DiscoverNavidrome.Entry(id: id, title: title, artist: "Low", duration: 200, mbid: nil, library: library)
        }
        let songs = [song("c1", "Chill One"), song("c2", "Chill Two"), song("f1", "Focus One"), song("f2", "Focus Two"),
                     song("g1", "Gym One"), song("g2", "Gym Two"), song("r1", "Road One"), song("r2", "Road Two"),
                     song("i1", "Indie One"), song("i2", "Indie Two"), song("m1", "Mine One", library: 1),
                     song("m2", "Mine Two", library: 1)]
        nav.songs = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        nav.lists = [
            "pl-chill": ("Chill", ["c1", "c2"]), "pl-chill-old": ("Chill", ["c1", "c2"]),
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
        ])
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
                ["id": row.id, "name": row.name, "ownerId": "u1", "ownerName": "admin", "path": row.path, "sync": row.sync,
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
}
