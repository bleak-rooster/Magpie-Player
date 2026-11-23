import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Synchronization
import Testing
@testable import Magpie

/// Round 29 E1: Aurral's JSON API (StubAurral) and its `/rest` library (StubAurralSubsonic) on one host, a mock Navidrome
/// everywhere else, every Navidrome request recorded. Never the owner's servers.
final class AurralOnlyRouting: HTTPTransport, @unchecked Sendable {
    let aurral: StubAurral
    let library: StubAurralSubsonic
    let navidrome = MockTransport()

    init(aurralHost: String = "aurral-stub") {
        aurral = StubAurral(host: aurralHost)
        library = StubAurralSubsonic(base: aurral.base)
        library.setUsers([.init(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword, admin: true)])
        library.setSongs([.init(id: "song:1", title: "Lullaby"), .init(id: "song:2", title: "Sunday")])
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if request.url?.host == aurral.host {
            if request.url?.path.contains("/rest/") == true { return try await library.send(request) }
            return try await aurral.send(request)
        }
        return try await navidrome.send(request)
    }
}

/// A journal store a test controls: fails the save, or reads as "not ready" (before first unlock).
final class TestJournalStore: LibrarySwitchJournalStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _saved: LibrarySwitchJournal?
    private var _failsSave = false
    private var _notReady = false
    private var _writeThenFail = false
    func writeThenFail(_ on: Bool) { lock.withLock { _writeThenFail = on } }
    var saved: LibrarySwitchJournal? { lock.withLock { _saved } }
    func failSaves(_ on: Bool) { lock.withLock { _failsSave = on } }
    func setNotReady(_ on: Bool) { lock.withLock { _notReady = on } }
    func put(_ journal: LibrarySwitchJournal?) { lock.withLock { _saved = journal } }
    func save(_ journal: LibrarySwitchJournal) throws {
        try lock.withLock {
            if _failsSave { throw CocoaError(.fileWriteNoPermission) }
            _saved = journal
            if _writeThenFail { throw CocoaError(.fileWriteUnknown) }   // the file was written, then the save failed
        }
    }
    func load() -> LibrarySwitchJournalLoad {
        lock.withLock { _notReady ? .notReady : _saved.map { .journal($0) } ?? .none }
    }
    private var _failsClear = false
    func failClears(_ on: Bool) { lock.withLock { _failsClear = on } }
    func clear() throws {
        try lock.withLock {
            if _failsClear { throw CocoaError(.fileWriteNoPermission) }
            _saved = nil
        }
    }
}

/// Round 29 E1's fixture: Navidrome (with Aurral 3), Aurral only with or without Navidrome, and a relaunch on the same
/// Keychain stores, defaults and files (a kill).
@MainActor final class AurralOnlyFixture {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "AurralOnly-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "AurralOnlyFixture.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport: AurralOnlyRouting
    let aurralStore = MemoryAurralStore()
    let lidarrStore = MemoryLidarrStore()
    let fetcher = FakeFetcher()
    static let home = URL(string: "http://192.168.1.2:4533")!
    static let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
    static let loginJSON = Data(#"""
    {"id":"u1","isAdmin":true,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
    """#.utf8)

    init(aurralHost: String = "aurral-stub") {
        transport = AurralOnlyRouting(aurralHost: aurralHost)
        transport.navidrome.stub(pathSuffix: "/rest/ping", body: Self.ok)
        transport.navidrome.stub(method: "POST", pathSuffix: "/auth/login", body: Self.loginJSON)
        transport.navidrome.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
        transport.aurral.useAurral3()
    }

    nonisolated func clean() {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    var aurral: StubAurral { transport.aurral }
    var library: StubAurralSubsonic { transport.library }
    /// Requests to Navidrome's address (port 4533; Lidarr's 8686 shares the mock).
    var navidromeAsked: Int { transport.navidrome.requests.filter { $0.url?.port == 4533 }.count }

    /// A model on this fixture's stores (a launch); nothing signed in or resumed.
    func makeModel() -> AppModel {
        let model = AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(),
                             aurralStore: aurralStore, matchIndexDirectory: tmp, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: FakeEngine(), previewTransport: transport, defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi), audioFetcher: fetcher)
        model.aurralFeeds.phoneRegion = { nil }
        return model
    }

    /// Navidrome (with Aurral): today's setup.
    func navidromeWithAurral() async throws -> AppModel {
        let model = makeModel()
        try await model.signIn(urls: [Self.home], username: "jordan", password: "pw")
        _ = try await model.connectAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        return model
    }

    /// Aurral only, no Navidrome: the first run's Aurral sign-in.
    func aurralOnly() async throws -> AppModel {
        let model = makeModel()
        try await model.signInWithAurral(base: aurral.base, username: StubAurral.defaultUsername,
                                         password: StubAurral.defaultPassword)
        return model
    }

    /// Aurral only with Navidrome still signed in: Navidrome (with Aurral), then the switch.
    func aurralOnlyBesideNavidrome() async throws -> AppModel {
        let model = try await navidromeWithAurral()
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        _ = await model.reconnect(rebuildAlways: false)
        return model
    }

    /// The app killed and launched again on the same Keychain, defaults and files.
    func relaunch() async -> AppModel {
        let model = makeModel()
        model.resumeSavedSession()
        await model.librarySource.resuming?.value
        _ = await model.reconnect(rebuildAlways: false)
        return model
    }

    /// One song downloaded through `model`, so a switch has something to delete.
    func downloadOne(_ model: AppModel, id: String) async throws -> URL {
        model.download([Song(id: id, title: "Lullaby", artist: "Low", album: "Things", albumId: "album:al1",
                             duration: 200)], reason: .album("album:al1"))
        await model.downloads!.settled()
        return try #require(model.downloads?.storeDirectory)
    }
}

/// Round 29 E1 (owner, 2026-11-23, item 1; Q1, Q8; D376, D377): Settings › Aurral › Your library › Play your library
/// from, the session's source, and the carried-in hooks (placement scope, library answers, the non-admin hint).
@MainActor @Suite(.serialized) final class LibrarySourceAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    @Test func choice_shownOnlyWithAurral() async throws {
        let model = f.makeModel()
        try await model.signIn(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        defer { model.signOut() }
        #expect(model.libraryChoice == nil, "Navidrome alone: no choice")
        _ = try await model.connectAurral(base: f.aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        let choice = try #require(model.libraryChoice)
        #expect(choice == LibraryChoice(current: .navidrome, navidrome: .selectable, aurralOnly: .selectable))
        #expect(LibrarySourceCopy.footer(.navidrome)
                == "Choose Aurral only to browse, play and keep playlists on Aurral. Navidrome can stay signed in.")
        model.disconnectAurral()
        #expect(model.libraryChoice == nil)
    }

    @Test func choice_aurralOnlyNeedsAurral3() async throws {
        f.aurral.useAurral213()
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        let choice = try #require(model.libraryChoice)
        #expect(choice.aurralOnly == .needsAurral3)
        #expect(LibrarySourceCopy.reason(choice.aurralOnly) == "Playing your library from Aurral needs Aurral 3 or later.")
        #expect(await model.switchLibrary(to: .aurralOnly) == .notAllowed, "shown, never selectable")
        #expect(model.librarySourceInUse == .navidrome && model.session != nil)
        #expect(!model.aurralOnlyCanBeChosen, "B's hint stays hidden on 2.13")
    }

    @Test func choice_navidromeNeedsAccount() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let choice = try #require(model.libraryChoice)
        #expect(choice.current == .aurralOnly && choice.aurralOnly == .selectable)
        #expect(choice.navidrome == .needsNavidromeAccount)
        #expect(LibrarySourceCopy.reason(choice.navidrome) == "Connect Navidrome to choose this.")
        #expect(LibrarySourceCopy.connectNavidrome == "Connect Navidrome")
        #expect(await model.switchLibrary(to: .navidrome) == .notAllowed)
    }

    @Test func choice_savedPerAurralAccount() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        let connection = try #require(model.discover.connection)
        let key = AppModel.librarySourceKeyPrefix + AppModel.aurralAccountKey(connection)
        #expect(f.defaults.string(forKey: key) == "aurralOnly")
        var other = connection
        other.username = "sam"
        #expect(AppModel.aurralAccountKey(other) != AppModel.aurralAccountKey(connection), "another Aurral user, another choice")
        let hash = AppModel.aurralAccountKey(connection)
        #expect(!hash.contains("aurral-stub") && !hash.contains(StubAurral.defaultUsername), "a hash, never the address or name")
        let again = await f.relaunch()
        #expect(again.isAurralOnly, "the saved choice opens the next launch")
        #expect(again.librarySource.navidromeBeside != nil, "Navidrome stays signed in beside it")
    }

    /// D377: "signed in" is the session, whatever its source: every check reads `session` (the phone's root, Lyrics'
    /// trigger, CarPlay), and the scope, downloads and match index follow it.
    @Test func signedIn_readsSessionSource() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let session = try #require(model.session)
        #expect(session.source == .aurralOnly && session.client.flavour.isAurral)
        #expect(model.sessionStore.load().saved == nil, "no Navidrome account")
        let scope = try #require(model.navidromeScope)
        #expect(scope == AppModel.libraryScope(base: f.aurral.base, username: StubAurral.defaultUsername, source: .aurralOnly))
        #expect(scope != FindsSetupStore.navidromeScope(base: f.aurral.base, username: StubAurral.defaultUsername))
        #expect(model.downloads != nil && model.matchIndex != nil)
        #expect(f.navidromeAsked == 0, "nothing at all to Navidrome")
        #expect(f.library.methods.contains("ping") && f.library.methods.contains("getUser"))
    }

    @Test func aurralOnly_lidarrOptional() async throws {
        try f.lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key"))
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(model.isAurralOnly && model.lidarr != nil)
        #expect(model.libraryChoice?.current == .aurralOnly, "Lidarr plays no part in the choice")
    }

    /// Carry-in 1 (C's design H3): the Aurral playlists placement keys on the active library account, so in Aurral only
    /// with no Navidrome the picker still saves.
    @Test func placement_keysOnTheLibraryScopeInAurralOnly() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(model.aurralPlaylistPlacement == .inDiscover)
        model.aurralPlaylistPlacement = .inPlaylists
        #expect(model.aurralPlaylistPlacement == .inPlaylists, "the picker is never dead")
        let scope = try #require(model.navidromeScope)
        #expect(f.defaults.string(forKey: AppModel.aurralPlaylistPlacementKeyPrefix + scope) == AurralPlaylistPlacement.inPlaylists.rawValue)
    }

    /// Carry-in 2 (D concern): `.busy` is an answer (wait, never offline); `.notOnThisServer` was never sent, so it is
    /// neither an answer nor a failure to reach the library.
    @Test func libraryAnswers_busyAndNotOnThisServer() {
        #expect(AppModel.isLibraryAnswer(NavidromeError.busy(retryAfter: 30)))
        #expect(!AppModel.isConnectionError(NavidromeError.busy(retryAfter: 30)))
        #expect(!AppModel.isServerPathFailure(NavidromeError.busy(retryAfter: 30)))
        #expect(!AppModel.isLibraryAnswer(NavidromeError.notOnThisServer))
        #expect(!AppModel.isConnectionError(NavidromeError.notOnThisServer))
        #expect(!AppModel.isServerPathFailure(NavidromeError.notOnThisServer))
    }

    /// D382: a 429 is an answer: never offline; nothing more is asked until its `Retry-After`; the busy line.
    @Test func busy_isNotOffline() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var clock = Date(timeIntervalSince1970: 1_000_000)
        model.librarySource.now = { clock }
        f.library.setRateLimited(retryAfter: "30")
        await #expect(throws: NavidromeError.busy(retryAfter: 30)) { _ = try await model.request { try await $0.extensions() } }
        #expect(model.serverReachable && model.offlineState == .online, "busy is never offline")
        #expect(model.isLibraryBusy)
        let asked = f.library.requests.count
        await #expect(throws: NavidromeError.self) { _ = try await model.request { try await $0.extensions() } }
        #expect(f.library.requests.count == asked, "nothing sent while busy")
        f.library.clearRateLimit()
        clock = clock.addingTimeInterval(31)
        _ = try await model.request { try await $0.extensions() }
        #expect(!model.isLibraryBusy)
        #expect(LibrarySourceCopy.busy == "Your library is busy. Try again in a moment.")
    }

    /// Carry-in 4 (B's model): the non-admin hint's gate is wired: Aurral 3 in Navidrome (with Aurral), not in Aurral only.
    @Test func hint_aurralOnlyCanBeChosen() async throws {
        let model = try await f.navidromeWithAurral()
        #expect(model.aurralOnlyCanBeChosen)
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        #expect(!model.aurralOnlyCanBeChosen, "already on")
        model.signOut()
    }

    /// D378: Aurral refusing the session in Aurral only is not a switch: the library says sign in again, the phone's
    /// downloads stay and keep playing, nothing is deleted, and nothing more is sent.
    @Test func aurralRefused_isNotASwitch() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let folder = try await f.downloadOne(model, id: "song:1")
        f.library.setUsers([.init(username: StubAurral.defaultUsername, password: "changed-elsewhere", admin: true)])
        await #expect(throws: LibraryBlocked(block: .signedOut)) { _ = try await model.request { try await $0.extensions() } }
        #expect(model.libraryBlock == .signedOut)
        #expect(LibrarySourceCopy.signedOut == "Aurral signed you out. Sign in again to play your library.")
        #expect(model.session?.source == .aurralOnly && model.boxedClient == nil)
        #expect(model.coverArtURL("art-album:al1", size: 300) == nil && !model.libraryURLsAllowed, "no URL is built")
        #expect(FileManager.default.fileExists(atPath: folder.path) && model.downloads?.localFiles["song:1"] != nil)
        #expect(model.librarySource.journal.load() == .none, "not a switch")
        let asked = f.library.requests.count
        await #expect(throws: LibraryBlocked(block: .signedOut)) { _ = try await model.request { try await $0.extensions() } }
        #expect(f.library.requests.count == asked, "nothing sent while signed out")
    }

    /// D383: no `/rest` URL for a public plain-http Aurral until the Aurral password's consent.
    @Test func consent_plainHttpPublicWaits() async throws {
        let model = f.makeModel()
        let base = URL(string: "http://music.example:3001")!
        let connection = AurralConnection(base: base, username: "jordan", password: "pw", login: nil)
        #expect(model.makeAurralLibraryClient(connection) == nil)
        let blocked = model.aurralOnlySession(connection)
        #expect(blocked.credentials.password == "pw" && blocked.client.flavour == .aurral(username: "jordan", password: ""),
                "the blocked client holds no password")
        #expect(blocked.client.streamURL(songId: "song:1", maxBitRate: nil, format: nil)?.query?.contains("t=") != true,
                "and never connects, so carries no token")
        model.allowAurralPassword(base)
        let allowed = try #require(model.makeAurralLibraryClient(connection))
        #expect(allowed.streamURL(songId: "song:1", maxBitRate: nil, format: nil)?.host == "music.example")
    }
}
