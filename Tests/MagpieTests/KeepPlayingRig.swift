import AudioMuseKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
import Playback
@testable import Magpie

/// AudioMuse-AI's fake at music.example, and the library's for everything else.
final class KeepPlayingRoute: HTTPTransport, Sendable {
    let am: StubAudioMuse
    let library: HostSwitchTransport
    init(am: StubAudioMuse, library: HostSwitchTransport) { self.am = am; self.library = library }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        request.url?.host == "music.example" ? try await am.send(request) : try await library.send(request)
    }
}

/// Holds answers until it is opened.
final class AnswerGate: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (open: false, waiting: [CheckedContinuation<Void, Never>]()))
    func pass() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let goes = state.withLock { s in
                if !s.open { s.waiting.append(c) }
                return s.open
            }
            if goes { c.resume() }
        }
    }
    func open() {
        let all = state.withLock { s in
            defer { s.waiting = [] }
            s.open = true
            return s.waiting
        }
        all.forEach { $0.resume() }
    }
    var held: Int { state.withLock { $0.waiting.count } }
}

/// Round 41 A4: a signed-in model with a fake library and a fake AudioMuse-AI, Keep playing on, and a clock. Songs are by
/// an artist each ("Artist s1"); AudioMuse-AI knows `x1…x60` for every song the tests play unless told otherwise.
@MainActor final class KeepPlayingRig {
    static let home = URL(string: "http://192.168.1.2:4533")!
    static let muse = AudioMuseConnection(base: URL(string: "https://music.example/muse")!, username: "jordan", password: "test-key")
    /// nil: the server doesn't say.
    struct Place: Sendable { var library: Int? = 1; var root: String? = "/music/main"; var path: String? = "Artist/song.flac" }

    let am = StubAudioMuse()
    let library = HostSwitchTransport()
    let playlists = FakePlaylistServer()
    let muses = InMemoryAudioMuseStore()
    let aurralStore = MemoryAurralStore()
    let engine = FakeEngine()
    let tmp = FileManager.default.temporaryDirectory.appending(path: "KeepPlayingRig-\(UUID().uuidString)")
    let keychain = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "KeepPlayingRig.\(UUID().uuidString)"
    let defaults: UserDefaults
    /// Songs the library hasn't got, songs that lie elsewhere, playlists' files, and an outage of the song reads.
    let gone = OSAllocatedUnfairLock<Set<String>>(initialState: [])
    let places = OSAllocatedUnfairLock<[String: Place]>(initialState: [:])
    let files = OSAllocatedUnfairLock<[String: String?]>(initialState: [:])
    let broken = OSAllocatedUnfairLock(initialState: false)
    /// The libraries the server lists; nil: it doesn't answer.
    let folders = OSAllocatedUnfairLock<[Int]?>(initialState: [1])
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var model: AppModel!
    var keeper: KeepPlaying { model.keepPlaying }
    var player: Player { model.player }

    init() { defaults = UserDefaults(suiteName: suite)! }

    deinit {
        keychain.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    nonisolated static func ok(_ body: String = "") -> Data {
        Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"\#(body.isEmpty ? "" : "," + body)}}"#.utf8)
    }

    private func install() {
        let t = library.inner
        t.stub(pathSuffix: "/rest/ping", body: Self.ok())
        t.stub(pathSuffix: "/rest/scrobble", body: Self.ok())
        t.stub(method: "POST", pathSuffix: "/auth/login") { r in
            let name = (r.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["username"] as? String ?? "admin"
            return .init(status: 200, body: Data(#"{"id":"u-\#(name)","isAdmin":true,"name":"\#(name)","subsonicSalt":"s","subsonicToken":"t","token":"jwt","username":"\#(name)"}"#.utf8))
        }
        t.stub(pathSuffix: "/api/song") { [gone, places, broken] r in
            let ids = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "id" }.compactMap(\.value) ?? []
            if ids.isEmpty { return .init(status: 200, body: Data("[]".utf8), headers: ["X-Total-Count": "0"]) }
            if broken.withLock({ $0 }) { throw URLError(.timedOut) }
            let rows = ids.compactMap { id -> [String: Any]? in
                if gone.withLock({ $0.contains(id) }) { return nil }
                let place = places.withLock { $0[id] } ?? Place()
                let row: [String: Any?] = ["id": id, "title": "Title \(id)", "artist": "Artist \(id)", "album": "An Album", "duration": 200,
                                           "libraryId": place.library, "libraryPath": place.root, "path": place.path, "missing": false]
                return row.compactMapValues { $0 }
            }
            return .init(status: 200, body: (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8),
                         headers: ["X-Total-Count": "\(rows.count)"])
        }
        t.stub(pathSuffix: "/rest/getMusicFolders") { [folders] _ in
            guard let ids = folders.withLock({ $0 }) else { throw URLError(.timedOut) }
            let rows = ids.map { #"{"id":\#($0),"name":"Library \#($0)"}"# }.joined(separator: ",")
            return .init(status: 200, body: Self.ok(#""musicFolders":{"musicFolder":[\#(rows)]}"#))
        }
        playlists.install(on: t)
        t.stub(pathSuffix: "/api/playlist") { [files] _ in
            let rows = files.withLock { $0 }.sorted { $0.key < $1.key }.map { id, path -> [String: Any] in
                var row: [String: Any] = ["id": id, "name": id, "ownerId": "u1", "ownerName": "admin", "songCount": 2]
                if let path { row["path"] = path }
                return row
            }
            return .init(status: 200, body: (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8),
                         headers: ["X-Total-Count": "\(rows.count)"])
        }
    }

    /// The app as it starts on this phone (again, when called twice).
    func launch() -> AppModel {
        let route = KeepPlayingRoute(am: am, library: library)
        let model = AppModel(store: keychain, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             aurralStore: aurralStore, matchIndexDirectory: nil, dataDirectory: tmp, transport: route,
                             probeTransport: route, engine: engine, defaults: defaults, systemNowPlaying: false,
                             notifications: false, network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
        model.audioMuseState.store = muses
        model.readAudioMuseConnection()   // this rig's, not what the simulator's Keychain holds
        model.keepPlaying.now = { [unowned self] in self.clock }
        self.model = model
        return model
    }

    @discardableResult
    func signedIn(connected: Bool = true, on: Bool = true, as username: String = "admin") async throws -> AppModel {
        install()
        let model = launch()
        try await model.signIn(urls: [Self.home], username: username, password: "pw")
        if connected { connect() }
        model.keepPlaying.isOn = on
        for n in 1...60 { know(Self.ids("x", 1...60), of: "s\(n)") }
        return model
    }

    func connect() {
        try? muses.save(Self.muse)
        model.readAudioMuseConnection()
    }

    /// AudioMuse-AI's answer for songs like `id`.
    func know(_ ids: [String], of id: String) { am.setSimilar(ids, to: id) }

    nonisolated static func ids(_ prefix: String, _ range: ClosedRange<Int>) -> [String] { range.map { "\(prefix)\($0)" } }

    static func songs(_ ids: [String]) -> [Song] {
        ids.map { Song(id: $0, title: "Title \($0)", artist: "Artist \($0)", album: "An Album", duration: 200) }
    }
    static func songs(_ range: ClosedRange<Int>) -> [Song] { songs(ids("s", range)) }

    /// The queue's songs, played and to come.
    var queue: [String] { player.queue.main.map(\.song.id) }
    var upcoming: [String] { player.queue.upcoming.map(\.song.id) }
    /// The songs AudioMuse-AI was asked about.
    var asked: [String] {
        am.requests.compactMap { r in
            r.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "item_id" }?.value
        }
    }

    /// Sound comes: the song playing really plays.
    func sounds() {
        if let id = player.queue.current?.id { player.handle(.time(id, 1, duration: nil)) }
    }

    /// The song playing ends and the next one starts, as the engine says.
    func songEnds() {
        if let next = player.queue.upcoming.first { player.handle(.itemChanged(next.id)) } else if let id = player.queue.current?.id {
            player.handle(.ended(id))
        }
    }
}
