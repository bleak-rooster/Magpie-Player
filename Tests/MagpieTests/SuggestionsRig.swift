import AudioMuseKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
@testable import Magpie

/// One transport for the two fakes a suggestion test needs: AudioMuse-AI's (music.example) and the library's. It counts
/// the most requests in flight at once, to AudioMuse-AI and to the library's song lookups together.
final class RoutingTransport: HTTPTransport, @unchecked Sendable {
    let am: StubAudioMuse
    let library: HostSwitchTransport
    private let counts = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))
    /// Held for every request to either, so overlapping ones show.
    private let slow: OSAllocatedUnfairLock<Bool> = .init(initialState: true)

    /// A native read of songs by id.
    nonisolated static func isSongRead(_ request: URLRequest) -> Bool {
        request.url?.path.hasSuffix("/api/song") == true && (request.url?.query ?? "").contains("id=")
    }

    init(am: StubAudioMuse, library: HostSwitchTransport) { self.am = am; self.library = library }

    var mostAtOnce: Int { counts.withLock { $0.most } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let counted = request.url?.host == "music.example" || Self.isSongRead(request)
        if counted {
            counts.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            for _ in 0..<3 { await Task.yield() }
        }
        defer { if counted { counts.withLock { $0.now -= 1 } } }
        if request.url?.host == "music.example" { return try await am.send(request) }
        return try await library.send(request)
    }
}

/// A signed-in model against a fake library (songs `s1…`, playlists in `FakePlaylistServer`) and a fake AudioMuse-AI.
@MainActor final class SuggestionsRig {
    static let home = URL(string: "http://192.168.1.2:4533")!
    static let muse = URL(string: "https://music.example/muse")!
    let am = StubAudioMuse()
    let library = HostSwitchTransport()
    let server = FakePlaylistServer()
    let route: RoutingTransport
    let store = InMemoryAudioMuseStore()
    let tmp = FileManager.default.temporaryDirectory.appending(path: "SuggestionsRig-\(UUID().uuidString)")
    let keychain = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "SuggestionsRig.\(UUID().uuidString)")!
    /// Songs the library has by id; the rest answer "not found" (code 70).
    let goneIds = OSAllocatedUnfairLock<Set<String>>(initialState: [])
    var gone: Set<String> {
        get { goneIds.withLock { $0 } }
        set { goneIds.withLock { $0 = newValue } }
    }
    /// Lookups that fail as an outage does.
    let broken = OSAllocatedUnfairLock(initialState: false)
    struct Place { var library = 1; var root: String? = "/music/main"; var path = "" }
    /// Where songs lie, when not in library 1 under the main folder.
    let places = OSAllocatedUnfairLock<[String: Place]>(initialState: [:])
    /// The native playlist list fails as an outage does.
    let nativeBroken = OSAllocatedUnfairLock(initialState: false)
    /// Native reads of songs by id so far.
    var songReads: Int { library.inner.requests.filter { RoutingTransport.isSongRead($0) }.count }
    /// How many reads of the playlist list may still answer; nil: all. After that they fail as an outage does.
    let readsAllowed = OSAllocatedUnfairLock<Int?>(initialState: nil)
    /// Native playlist rows: id → file path ("" none; nil unknown).
    let paths = OSAllocatedUnfairLock<[String: String?]>(initialState: [:])
    var model: AppModel!

    init() { route = RoutingTransport(am: am, library: library) }

    deinit {
        keychain.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    nonisolated static func ok(_ body: String = "") -> Data {
        Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"\#(body.isEmpty ? "" : "," + body)}}"#.utf8)
    }
    nonisolated static let notFound = Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":70,"message":"not found"}}}"#.utf8)

    nonisolated private static func query(_ request: URLRequest, _ name: String) -> String? {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == name }?.value
    }

    /// `connected`: AudioMuse-AI saved and ready. Songs are `s1…s80`, each "Title sN" by "Artist sN".
    func signedIn(connected: Bool = true, lidarr: Bool = false) async throws -> AppModel {
        let t = library.inner
        t.stub(pathSuffix: "/rest/ping", body: Self.ok())
        t.stub(method: "POST", pathSuffix: "/auth/login", body: Data(#"{"id":"u1","isAdmin":true,"name":"Admin","subsonicSalt":"s","subsonicToken":"t","token":"jwt","username":"admin"}"#.utf8))
        // Navidrome's native song list: several ids in one read, each with its library and path; unknown ones are left out.
        t.stub(pathSuffix: "/api/song") { [self] r in
            let ids = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "id" }.compactMap(\.value) ?? []
            if ids.isEmpty { return .init(status: 200, body: Data("[]".utf8), headers: ["X-Total-Count": "0"]) }
            if broken.withLock({ $0 }) { throw URLError(.timedOut) }
            let rows = ids.compactMap { id -> [String: Any]? in
                if goneIds.withLock({ $0.contains(id) }) { return nil }
                let place = places.withLock { $0[id] } ?? Place()
                return ["id": id, "title": "Title \(id)", "artist": "Artist \(id)", "album": "An Album", "duration": 200,
                        "libraryId": place.library, "path": place.path.isEmpty ? "Artist/\(id).flac" : place.path,
                        "missing": false].merging(place.root.map { ["libraryPath": $0 as Any] } ?? [:]) { first, _ in first }
            }
            return .init(status: 200, body: (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8),
                         headers: ["X-Total-Count": "\(rows.count)"])
        }
        t.stub(pathSuffix: "/rest/getPlaylists") { [self] _ in
            let allowed = readsAllowed.withLock { left -> Bool in
                guard let have = left else { return true }
                left = max(0, have - 1)
                return have > 0
            }
            if !allowed { throw URLError(.timedOut) }
            let rows = server.ids.compactMap { id in server.list(id).map { l in
                #"{"id":"\#(id)","name":"\#(l.name)",\#(FakePlaylistServer.ownerField(l))"readonly":\#(l.readonly),"songCount":\#(l.songs.count)}"#
            } }
            return .init(status: 200, body: Self.ok(#""playlists":{"playlist":[\#(rows.joined(separator: ","))]}"#))
        }
        server.install(on: t)
        t.stub(pathSuffix: "/api/playlist") { [self] _ in
            if nativeBroken.withLock({ $0 }) { throw URLError(.timedOut) }
            let rows = paths.withLock { $0 }.sorted { $0.key < $1.key }.map { id, path -> [String: Any] in
                var row: [String: Any] = ["id": id, "name": id, "ownerId": "u1", "ownerName": "admin", "songCount": 2]
                if let path { row["path"] = path }
                return row
            }
            return .init(status: 200, body: (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8),
                         headers: ["X-Total-Count": "\(rows.count)"])
        }
        let lidarrStore = MemoryLidarrStore()
        if lidarr { try lidarrStore.save(LidarrConnection(base: URL(string: "http://127.0.0.1:8686")!, apiKey: "k")) }
        let model = AppModel(store: keychain, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: route, probeTransport: route,
                             engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false,
                             network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
        try await model.signIn(urls: [Self.home], username: "admin", password: "pw")
        model.audioMuseState.store = store
        if connected {
            try store.save(AudioMuseConnection(base: Self.muse, username: "jordan", password: "test-key"))
        }
        model.readAudioMuseConnection()
        model.suggestionsState.seed = { 7 }
        self.model = model
        return model
    }

    /// A playlist of `songs` that `admin` owns, proven not Aurral's (it has no file).
    @discardableResult
    func playlist(_ id: String = "pl1", songs: [String], owner: String = "admin", readonly: Bool = false,
                  path: String? = "") -> Playlist {
        server.put(id, .init(name: "Road \(id)", owner: owner, readonly: readonly, songs: songs))
        paths.withLock { $0[id] = path }
        return Playlist(id: id, name: "Road \(id)", songCount: songs.count, duration: 0, owner: owner, readOnly: readonly)
    }

    /// AudioMuse-AI knows `ids` like each of `of`, best first.
    func similar(_ ids: [String], of seeds: [String]) { for seed in seeds { am.setSimilar(ids, to: seed) } }

    /// Requests to the library whose path ends `suffix`.
    func sent(_ suffix: String) -> Int {
        library.inner.requests.filter { $0.url?.path.hasSuffix(suffix) == true }.count
    }

    static func ids(_ range: ClosedRange<Int>, prefix: String = "s") -> [String] { range.map { "\(prefix)\($0)" } }

    func songs(_ ids: [String]) -> [Song] {
        ids.map { Song(id: $0, title: "Title \($0)", artist: "Artist \($0)", album: "An Album", duration: 200) }
    }
}
