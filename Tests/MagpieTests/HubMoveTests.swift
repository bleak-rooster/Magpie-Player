import AurralKit
import Foundation
import HubKit
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

/// Round 43 I2 (owner answer 7, 2026-12-18, verbatim: "I should be able to transition from a traditional login to a
/// Magpie webapp login without losing my settings and my downloaded content."; plan §4.9, D-P23–D-P28; D690–D694).
@MainActor @Suite(.serialized) struct HubMoveTests {
    static let song = Song(id: "s1", title: "Harbour Lights", artist: "Corin Hale", album: "Saltwater Hymns", albumId: "al1",
                           duration: 200, suffix: "flac")

    /// A download of `song` on the phone, under the current library account.
    static func download(_ model: AppModel, _ song: Song = song) async throws {
        let store = try #require(model.downloads?.store)
        await store.load()
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data(count: 100).write(to: temp)
        try await store.add(temp, metadata: AudioMetadata(song), quality: .original, kind: .download, reason: .song,
                            fileExtension: "flac", downloadsLimit: nil)
    }

    /// The per-account keys the phone keeps for `scope` (a sample of each kind).
    static func seedKeys(_ model: AppModel, _ defaults: UserDefaults, scope: String) {
        defaults.set(["f1"], forKey: AppModel.playedFindsKey(scope))
        defaults.set(7, forKey: AppModel.findsLibraryKey(scope))
        defaults.set([1], forKey: AppModel.musicFoldersKey(scope))
        // The Finds library's song ids as last read (kept per account and library, so a move carries them). Without them
        // the player's guard fails closed (D29) and the drain right after the move drops every queued play as a possible
        // find, or not, depending on timing: that was this test's order-dependent failure (a harness seed, not the move).
        defaults.set(["f1"], forKey: AppModel.findSongIdsKey(scope, libraryId: 7))
        defaults.set(["p1"], forKey: AppModel.discoverPlaylistsKey(scope))
    }

    static func keysKept(_ defaults: UserDefaults, scope: String) -> Bool {
        defaults.stringArray(forKey: AppModel.playedFindsKey(scope)) == ["f1"]
            && defaults.integer(forKey: AppModel.findsLibraryKey(scope)) == 7
            && defaults.stringArray(forKey: AppModel.discoverPlaylistsKey(scope)) == ["p1"]
    }

    func move(_ model: AppModel) async -> HubMoveResult {
        await model.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
    }

    @Test func keepsDownloadsCatalogueHomeFindsAndQueue() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        let scope = try #require(model.navidromeScope)
        let artwork = model.artworkScope
        let folder = try #require(model.downloads?.store.directory)
        try await Self.download(model)
        Self.seedKeys(model, rig.defaults, scope: scope)
        await model.scrobbles.queue.enqueue(QueuedScrobble(destination: .navidrome, song: AudioMetadata(Self.song), listenedAt: Date()))

        #expect(await move(model) == .moved(carriedLidarr: false))
        #expect(model.hubMode?.username == "jordan")
        #expect(model.session?.endpoint.bases == [URL(string: "https://music.example/hub/navidrome")!])
        // Every per-account key and folder is read where it was.
        #expect(model.navidromeScope == scope)
        #expect(model.artworkScope == artwork)
        #expect(model.downloads?.store.directory == folder)
        #expect(await rig.until { await model.downloads?.store.entries().map(\.songId) == ["s1"] })   // once the store has read its index
        #expect(Self.keysKept(rig.defaults, scope: scope))
        // Never dropped: the play is still queued (the server answers it "try later"), or it went to the library through
        // the server. Read in this order, the request is recorded before the queue lets go of it.
        let waiting = await model.scrobbles.queue.pending(.navidrome).count
        let sentThroughTheServer = rig.hub.requests.contains { $0.url?.path().hasSuffix("/hub/navidrome/rest/scrobble") == true }
        #expect(waiting == 1 || sentThroughTheServer)
        #expect(rig.defaults.string(forKey: AppModel.scrobbleQueueAccountKey) == scope)
        // A stream now comes through the server.
        let stream = try #require(model.session?.client.streamURL(songId: "s1", maxBitRate: nil, format: nil))
        #expect(stream.host() == "music.example")
        #expect(model.hubMoveNotes?.lines == [HubCopy.moved])
    }

    @Test func neverRunsSignOut() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        try await Self.download(model)
        RecentSearches(defaults: rig.defaults).add("harbour")
        #expect(await move(model) == .moved(carriedLidarr: false))
        // What `signOut()` erases is all still here.
        #expect(rig.sessionStore.load().saved != nil)   // the direct sign-in kept (D-P27)
        #expect(RecentSearches(defaults: rig.defaults).items.contains("harbour"))
        #expect(await rig.until { await model.downloads?.store.entries().count == 1 })
    }

    @Test func usernameAloneIsNotProof() async throws {
        // The same username behind the server, but another library (its songs aren't the phone's).
        let other = MockTransport()
        HubLibrary.serve(other, songs: ["s9": HubLibrary.song("s9", title: "Someone Else's Song")])
        let rig = HubRig()
        rig.setNavidrome(transport: other)
        let model = try await rig.signedInDirectly()
        try await Self.download(model)
        #expect(await move(model) == .notTheSame)
        #expect(rig.hubStore.load() == .none)
        #expect(model.hubMode == nil)
        #expect(model.session?.endpoint.bases == [HubRig.libraryBase])
    }

    @Test func sampleMismatchCarriesNothing() async throws {
        let other = MockTransport()
        HubLibrary.serve(other, songs: ["s1": HubLibrary.song("s1", title: "Harbour Lights", duration: 321)])
        let rig = HubRig()
        rig.setNavidrome(transport: other)
        let model = try await rig.signedInDirectly()
        try await Self.download(model)
        #expect(await move(model) == .notTheSame)
        #expect(rig.hubStore.load() == .none)
        #expect(HubCopy.notTheSame(.phone) == "This Magpie server's music doesn't look like the music on this iPhone, so nothing was moved.")
        // Stay as I am: the device credential is signed out at the server; nothing written.
        await model.stayAsIAm()
        #expect(rig.hub.activeDevices == 0)
        #expect(rig.hubStore.load() == .none)
    }

    @Test func couldntCheckChangesNothing() async throws {
        let down = MockTransport()
        HubLibrary.serve(down, songs: [:])
        let failing = MockTransport()
        failing.stub(pathSuffix: "/rest/getSong", status: 503)
        let rig = HubRig()
        rig.setNavidrome(transport: RoutedFirst(first: failing, then: down))
        let model = try await rig.signedInDirectly()
        try await Self.download(model)
        let scope = model.navidromeScope
        #expect(await move(model) == .couldntCheck)
        #expect(rig.hubStore.load() == .none)
        #expect(model.hubMode == nil)
        #expect(model.navidromeScope == scope)
        #expect(rig.hub.activeDevices == 0)   // the credential signed out at the server
        #expect(HubCopy.couldntCheck == "Magpie couldn't check your music just now. Nothing has changed. Try again in a moment.")
    }

    @Test func startFreshLeavesOldDataUntouched() async throws {
        let other = MockTransport()
        HubLibrary.serve(other, songs: ["s9": HubLibrary.song("s9", title: "Someone Else's Song")])
        let rig = HubRig()
        rig.setNavidrome(transport: other)
        let model = try await rig.signedInDirectly()
        let scope = try #require(model.navidromeScope)
        try await Self.download(model)
        Self.seedKeys(model, rig.defaults, scope: scope)
        await model.scrobbles.queue.enqueue(QueuedScrobble(destination: .navidrome, song: AudioMetadata(Self.song), listenedAt: Date()))
        #expect(await move(model) == .notTheSame)
        await model.startFreshWithHub()
        #expect(model.hubMode != nil)
        #expect(model.navidromeScope != scope)   // the server's library is its own account here
        #expect(rig.hubStore.load().connection?.carried == nil)
        // The old account's things stay under their keys, on the phone.
        #expect(Self.keysKept(rig.defaults, scope: scope))
        let old = AudioStore(root: rig.data, scope: scope)
        await old.load()
        #expect(await old.entries().map(\.songId) == ["s1"])
        #expect(await model.scrobbles.queue.pending(.navidrome).isEmpty)   // set aside, not sent to the other library
        #expect(FileManager.default.fileExists(atPath: AppModel.stashedScrobblesURL(in: rig.data, scope: scope).path))
    }

    @Test func waitsWhileAWriteIsInFlight() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        model.hub.writeInFlightForTesting = true
        #expect(await move(model) == .busy)
        #expect(rig.hub.requests.isEmpty)   // nothing sent, not even info
        #expect(HubCopy.moveBusy == "Magpie is bringing in music right now. Try again when it's finished.")
    }

    @Test func aurralCarriedOnlyForTheSameUserId() async throws {
        for sameUser in [true, false] {
            let aurral = StubAurral()
            aurral.addUser(id: 7, username: "jordan", password: "pw-not-real")
            let rig = HubRig()
            rig.setNavidrome()
            rig.hub.setUpstream(.aurral, base: aurral.base, transport: aurral,
                                signIn: .password(username: sameUser ? "jordan" : StubAurral.defaultUsername,
                                                  password: sameUser ? "pw-not-real" : StubAurral.defaultPassword))
            // The direct Aurral sign-in this phone has: user 7.
            try rig.aurralStore.save(AurralConnection(base: URL(string: "http://nas.local:3001")!, username: "jordan",
                                                      password: "pw-not-real",
                                                      login: AurralLogin(token: "t", expiresAt: nil,
                                                                         user: AurralUser(id: 7, username: "jordan", role: "user"))))
            let model = try await rig.signedInDirectly()
            #expect(await move(model) == .moved(carriedLidarr: false))
            let carried = try #require(rig.hubStore.load().connection?.carried)
            #expect((carried.aurralAccountKey != nil) == sameUser, "same user: \(sameUser)")
            #expect((carried.aurralFeedScope != nil) == sameUser)
        }
    }

    @Test func signInDirectlyInsteadFindsEverything() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        let scope = try #require(model.navidromeScope)
        try await Self.download(model)
        Self.seedKeys(model, rig.defaults, scope: scope)
        #expect(await move(model) == .moved(carriedLidarr: false))
        #expect(model.hasEarlierSignIns)
        await model.signInDirectlyInstead()
        await model.reconnect(rebuildAlways: false)
        #expect(model.hubMode == nil)
        #expect(rig.hubStore.load() == .none)
        #expect(model.session?.endpoint.bases == [HubRig.libraryBase])
        #expect(model.navidromeScope == scope)
        #expect(await rig.until { await model.downloads?.store.entries().map(\.songId) == ["s1"] })   // once the store has read its index
        #expect(Self.keysKept(rig.defaults, scope: scope))
        #expect(rig.hub.activeDevices == 0)   // signed out at the server
    }

    @Test func directSignInsKeptUntilForgotten() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        try rig.lidarrStore.save(LidarrConnection(base: URL(string: "http://nas.local:8686")!, apiKey: "test-key"))
        let model = try await rig.signedInDirectly()
        #expect(await move(model) == .moved(carriedLidarr: false))
        #expect(rig.sessionStore.load().saved != nil)
        #expect(rig.lidarrStore.load() != nil)
        #expect(model.hasEarlierSignIns)
        model.forgetEarlierSignIns()
        #expect(rig.sessionStore.load().saved == nil)
        #expect(rig.lidarrStore.load() == nil)
        #expect(!model.hasEarlierSignIns)
        #expect(model.hubMode != nil)   // still running through the server
    }

    @Test func hubSignOutClearsAsToday() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        try await Self.download(model)
        #expect(await move(model) == .moved(carriedLidarr: false))
        await model.signOutOfHub()
        #expect(model.hubMode == nil)
        #expect(model.session == nil)
        #expect(rig.hubStore.load() == .none)
        #expect(rig.sessionStore.load().saved == nil)   // the earlier sign-ins too (D-P27)
        #expect(model.downloads == nil)
        #expect(HubCopy.signOutAfterMoveConfirm(.phone).contains("your earlier sign-ins and the downloads on this iPhone"))
    }

    @Test func listenBrainzQueueOnlyToTheSameUser() async throws {
        for sameUser in [true, false] {
            let rig = HubRig()
            rig.setNavidrome()
            rig.hub.setListenBrainz(token: "lb-token-not-real", username: sameUser ? "jordan" : "sam")
            try rig.tokenStore.save("direct-token-not-real")
            rig.routing.other.stub(pathSuffix: "/1/validate-token", body: Data(#"{"valid":true,"user_name":"jordan","code":200}"#.utf8))
            let model = try await rig.signedInDirectly()
            await model.scrobbles.queue.enqueue(QueuedScrobble(destination: .listenBrainz, song: AudioMetadata(Self.song),
                                                               listenedAt: Date()))
            #expect(await move(model) == .moved(carriedLidarr: false))
            let carried = try #require(rig.hubStore.load().connection?.carried)
            #expect(carried.listenBrainzHeld == !sameUser, "same user: \(sameUser)")
            #expect(model.hasListenBrainzToken == sameUser)   // held: nothing goes to ListenBrainz through the server
            #expect((model.hubMoveNotes?.lines.contains(HubCopy.listenBrainzHeld) ?? false) == !sameUser)
            if !sameUser { #expect(await model.scrobbles.queue.pending(.listenBrainz).count == 1) }   // waits for its own account
        }
    }

    @Test func deviceSettingsUntouched() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        model.updatePreferences { $0.layout = .defaultValue }
        let before = model.preferences
        rig.defaults.set(true, forKey: "playback.shuffle")
        #expect(await move(model) == .moved(carriedLidarr: false))
        #expect(model.preferences == before)
        #expect(rig.defaults.bool(forKey: "playback.shuffle"))
    }
}

/// A transport that answers from `first` when it has a route (anything but its 404), else from `then`.
final class RoutedFirst: HTTPTransport, @unchecked Sendable {
    let first: MockTransport
    let then: MockTransport
    init(first: MockTransport, then: MockTransport) { self.first = first; self.then = then }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = try await first.send(request)
        if answer.1.statusCode != 404 { return answer }
        return try await then.send(request)
    }
}
