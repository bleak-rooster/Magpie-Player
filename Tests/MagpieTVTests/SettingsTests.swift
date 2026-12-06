import Foundation
import MagpieCore
import NavidromeKit
import Playback
import Testing
import TVCore
@testable import Magpie

/// Round 32 T4 (owner, 2026-12-06): the TV's Settings and counting plays wired into the app (D478–D482). An in-process
/// transport answers like Navidrome; nothing leaves the process.

/// Answers ping, login, getMusicFolders (two libraries) and Finds' songs like Navidrome; records every request.
private final class FakeLibraryServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { seen } }
    var scrobbles: [URLComponents] {
        requests.compactMap { $0.url }.filter { $0.path.hasSuffix("/rest/scrobble") }
            .compactMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        let url = try #require(request.url)
        let ok = #""status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true"#
        let body: String
        var headers: [String: String] = [:]
        if url.path.hasSuffix("/auth/login") {
            body = #"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"s","subsonicToken":"t","token":"jwt","username":"jordan"}"#
        } else if url.path.hasSuffix("/rest/getMusicFolders") {
            body = #"{"subsonic-response":{"# + ok + #","musicFolders":{"musicFolder":[{"id":1,"name":"Music"},{"id":7,"name":"Finds"}]}}}"#
        } else if url.path.hasSuffix("/api/song") {
            body = #"[{"id":"find-1","title":"A find","libraryId":7,"duration":200}]"#
            headers["X-Total-Count"] = "1"
        } else {
            body = #"{"subsonic-response":{"# + ok + "}}"
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
        return (Data(body.utf8), response)
    }
}

/// A snapshot source answering what the test says.
private struct FixedSnapshots: TVSnapshotSource {
    let lookup: TVSnapshotLookup
    func newest() async -> TVSnapshotLookup { lookup }
}

/// A snapshot source whose answer changes, telling its watcher (as iCloud's external-change notice does).
private final class ChangingSnapshots: TVSnapshotSource, @unchecked Sendable {
    private final class Token {
        let onDeinit: () -> Void
        init(_ onDeinit: @escaping () -> Void) { self.onDeinit = onDeinit }
        deinit { onDeinit() }
    }
    private let lock = NSLock()
    private var lookup: TVSnapshotLookup = .none
    private var handler: (@Sendable () -> Void)?
    private var watched = false
    private var everWatched = false
    var isWatched: Bool { lock.withLock { watched } }
    var watchedOnce: Bool { lock.withLock { everWatched } }

    func newest() async -> TVSnapshotLookup { lock.withLock { lookup } }

    func observeChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject? {
        lock.withLock { self.handler = handler; watched = true; everWatched = true }
        return Token { [weak self] in self?.lock.withLock { self?.watched = false; self?.handler = nil } }
    }

    func arrive(_ new: TVSnapshotLookup) {
        let handler = lock.withLock { lookup = new; return watched ? self.handler : nil }
        handler?()
    }
}

@MainActor
@Suite struct SettingsTests {
    private func defaults() -> UserDefaults {
        let name = "tv-settings-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(true, forKey: TVModel.installedKey)   // TV security H2: this TV was installed before (no reinstall clear)
        return d
    }

    private let session = TVSavedSession(source: .navidrome,
                                         endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                                         credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"))

    private func song(_ id: String, library: Int? = nil) -> Song {
        Song(id: id, title: id, artist: "Artist", album: "Album", duration: 200, libraryId: library)
    }

    /// Polls until `condition` holds or two seconds pass (no sleeps).
    private func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            await Task.yield()
        }
        return true
    }

    /// Counting plays end to end through the player's scrobbler: with two libraries nothing goes until Finds is chosen
    /// under Libraries (which sends nothing); then a play goes to the TV's server through `scrobble`, a find never.
    @Test func countsPlaysOnlyOnceFindsIsKnownAndNeverFinds() async {
        let server = FakeLibraryServer()
        let settings = TVSettingsModel(defaults: defaults(), snapshots: FixedSnapshots(lookup: .none))
        settings.sessionChanged(session, client: session.makeClient(transport: server))
        #expect(await eventually { settings.libraries?.roles.libraryCount == 2 })
        #expect(settings.countPlaysRow.line == TVCopy.countPlaysBlocked)

        try? await settings.scrobbling.scrobble(song("m1", library: 1), submission: true, at: .now)
        #expect(server.scrobbles.isEmpty)

        let before = server.requests.filter { $0.url?.path.hasSuffix("/api/song") != true }.count
        settings.choose(.finds, for: 7)
        #expect(server.requests.filter { $0.url?.path.hasSuffix("/api/song") != true }.count == before)
        #expect(settings.countPlaysRow.line == nil)

        try? await settings.scrobbling.scrobble(song("find-1", library: 7), submission: true, at: .now)
        try? await settings.scrobbling.scrobble(song("m1", library: 1), submission: true, at: .now)
        #expect(server.scrobbles.map { $0.queryItems?.first { $0.name == "id" }?.value } == ["m1"])
    }

    /// The offer appears once after signing in when a snapshot exists, and "Use Settings" brings the phone's Wi-Fi
    /// quality; signing in again later on the same TV doesn't ask again until signed out.
    @Test func offerOnceAfterSignInAndUseSettings() async {
        var playback = PlaybackPreferences.defaultValue
        playback.wifi = .aacHigh
        let found = TVSnapshotOffer(device: "iPhone", at: .now, values: TVSnapshotValues(playback: playback))
        let store = defaults()
        let settings = TVSettingsModel(defaults: store, snapshots: FixedSnapshots(lookup: .offer(found)))
        settings.sessionChanged(session, client: session.makeClient(transport: FakeLibraryServer()))
        #expect(await eventually { settings.offer != nil })
        let offer = settings.offer!
        await settings.use(offer)
        #expect(settings.offer == nil)
        #expect(settings.streamingQuality == .aacHigh)
        #expect(settings.copied)

        settings.sessionChanged(session, client: session.makeClient(transport: FakeLibraryServer()))
        await settings.refreshCopyRow()
        #expect(settings.offer == nil)   // answered: not asked again for this sign-in

        settings.sessionChanged(nil, client: nil)
        settings.sessionChanged(session, client: session.makeClient(transport: FakeLibraryServer()))
        #expect(await eventually { settings.offer != nil })
    }

    /// Fix round 1 (M3): with no snapshot at sign-in nothing is remembered as answered; a snapshot arriving from iCloud
    /// within the wait still brings the offer (once), and one arriving after it doesn't.
    @Test func offerWaitsForASnapshotArrivingFromICloud() async {
        let found = TVSnapshotOffer(device: "iPad", at: .now, values: TVSnapshotValues())
        let source = ChangingSnapshots()
        let store = defaults()
        let settings = TVSettingsModel(defaults: store, snapshots: source, offerWait: .seconds(30))
        settings.sessionChanged(session, client: session.makeClient(transport: FakeLibraryServer()))
        #expect(await eventually { source.isWatched })
        #expect(settings.offer == nil)
        #expect(!store.bool(forKey: TVSettingsKeys.offerAnswered))   // nothing shown, nothing remembered

        source.arrive(.offer(found))
        #expect(await eventually { settings.offer != nil })
        #expect(store.bool(forKey: TVSettingsKeys.offerAnswered))
        #expect(await eventually { !source.isWatched })   // watching stops once offered

        // A short wait that has run out: a late snapshot brings nothing.
        let late = ChangingSnapshots()
        let other = TVSettingsModel(defaults: defaults(), snapshots: late, offerWait: .zero)
        other.sessionChanged(session, client: session.makeClient(transport: FakeLibraryServer()))
        #expect(await eventually { late.watchedOnce && !late.isWatched })
        late.arrive(.offer(found))
        await other.refreshCopyRow()
        #expect(other.offer == nil)
    }

    /// Without a snapshot, nothing is offered and Settings › Your settings says why.
    @Test func noSnapshotNoOfferAndTheRowSaysWhy() async {
        let settings = TVSettingsModel(defaults: defaults(), snapshots: FixedSnapshots(lookup: .none))
        settings.sessionChanged(session, client: session.makeClient(transport: FakeLibraryServer()))
        await settings.refreshCopyRow()
        #expect(settings.offer == nil)
        #expect(settings.copyRow.canCopy == false)
        #expect(settings.copyRow.line == TVCopy.noSnapshot)
    }

    /// Browsing (T2's library model) gets the copied layout and the account's Finds library, at a copy and at a
    /// Libraries choice; nothing copied yet leaves the phone's defaults.
    @Test func browsingGetsTheLayoutAndFindsLibrary() async {
        let scope = TVAccountScope.scope(session)!
        var layout = LayoutPreferences.defaultValue
        layout.home = OrderedVisibility([.init(item: .mostPlayed, visible: true), .init(item: .recentlyAdded, visible: true)])
        let account = TVAccountValues(matches: { $0 == scope }, playlistShow: "yours", mainLibrary: 1, findsLibrary: 7)
        let found = TVSnapshotOffer(device: "iPhone", at: .now, values: TVSnapshotValues(layout: layout, account: account))
        let store = defaults()
        let library = TVLibraryModel(defaults: store)
        let settings = TVSettingsModel(defaults: store, snapshots: FixedSnapshots(lookup: .none))
        settings.sessionChanged(session, client: session.makeClient(transport: FakeLibraryServer()), library: library)
        #expect(library.findsLibraryId == nil)
        #expect(library.layout.home == nil)

        await settings.use(found)
        #expect(library.findsLibraryId == 7)
        #expect(library.layout.home?.visibleItems.prefix(2) == [.mostPlayed, .recentlyAdded])
        #expect(library.layout.playlistShow == .yours)

        settings.choose(.finds, for: 1)
        #expect(library.findsLibraryId == 1)
        settings.sessionChanged(nil, client: nil)
        #expect(library.findsLibraryId == nil)
    }

    /// Signing out through the model forgets the account: nothing is counted after it.
    @Test func signOutStopsCounting() async {
        let server = FakeLibraryServer()
        let model = TVModel(store: MemoryTVStore(saved: session), transport: server, defaults: defaults())
        #expect(await eventually { model.settings.libraries?.roles.libraryCount == 2 })
        model.signOut()
        #expect(model.settings.libraries == nil)
        #expect(model.settings.plays.rule == .none)
    }

    /// The Libraries chooser is the only source of the Finds library: Now Playing is given it (T3's `findsLibraryId`)
    /// when chosen, at launch with a saved sign-in, and loses it on sign-out.
    @Test func nowPlayingGetsTheFindsLibrary() async {
        let store = defaults()
        let first = TVModel(store: MemoryTVStore(saved: session), transport: FakeLibraryServer(), defaults: store)
        #expect(await eventually { first.settings.libraries?.roles.libraryCount == 2 })
        #expect(first.nowPlaying.findsLibraryId == nil)
        first.settings.choose(.finds, for: 7)
        #expect(first.nowPlaying.findsLibraryId == 7)
        #expect(first.settings.plays.rule.findsLibrary == 7)

        let relaunched = TVModel(store: MemoryTVStore(saved: session), transport: FakeLibraryServer(), defaults: store)
        #expect(relaunched.nowPlaying.findsLibraryId == 7)
        relaunched.signOut()
        #expect(relaunched.nowPlaying.findsLibraryId == nil)
    }
}

/// A session store in memory (the app's is the Keychain).
private final class MemoryTVStore: TVSessionStoring, @unchecked Sendable {
    private var saved: TVSavedSession?
    init(saved: TVSavedSession?) { self.saved = saved }
    func save(_ session: TVSavedSession) throws { saved = session }
    func load() -> TVSavedSession? { saved }
    func clear() { saved = nil }
}
