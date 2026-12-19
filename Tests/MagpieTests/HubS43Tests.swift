import Foundation
import HubKit
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

/// Round 43 S43 (security pass; D682-D689): a saved sign-in never sends to plain http without consent; a ledger carries
/// only on real proof; a carried Lidarr waits for a live `me`; scrobbles are never lost or sent across a failed switch.
@MainActor @Suite(.serialized) struct HubS43Tests {
    static let plain = URL(string: "http://music.example")!

    // MARK: I1

    @Test func savedPlainHttpConnectionWithoutConsentSendsNothingAtLaunch() async throws {
        let rig = HubRig(hub: StubHub(base: Self.plain))
        rig.setNavidrome()
        let first = rig.makeModel()
        rig.hubDefaultsConsent()
        try await first.signInToHub(address: Self.plain, username: "jordan", password: StubHub.defaultPassword)
        #expect(rig.hubStore.load().connection != nil)
        rig.defaults.removeObject(forKey: AppModel.hubPasswordConsentKey)   // a reinstall: the Keychain stayed, the consent did not
        let before = rig.hub.requests.count
        let model = rig.makeModel()
        #expect(model.hubMode == nil)
        #expect(model.hub.box.active == nil)
        #expect(rig.hubStore.load().connection != nil)   // the item stays
        #expect(rig.hub.requests.count == before)
        #expect(rig.hub.requests.dropFirst(before).allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    // MARK: I2 / M3 (the rules)

    static func album(id: Int, artistId: Int, mbid: String) throws -> LidarrAlbum {
        let object: [String: Any] = ["id": id, "title": "T", "artistId": artistId, "foreignAlbumId": mbid, "monitored": true]
        return try JSONDecoder().decode(LidarrAlbum.self, from: JSONSerialization.data(withJSONObject: object))
    }

    static func reads(album: LidarrAlbum? = nil) -> HubMoveProof.LidarrReads {
        .init(album: { _ in if let album { return album }; throw LidarrError.http(status: 404) },
              artist: { _ in throw LidarrError.http(status: 404) },
              rootFolders: { ["/music"] })
    }

    static func entry(artist: Int = 42, album: Int? = 50, artistMbid: String? = nil) -> LedgerEntry {
        LedgerEntry(lidarrArtistId: artist, albumId: album, rgMbid: MBID(HubMoveLidarrTests.rgMBID)!, createdArtist: true,
                    wasMonitoredBefore: false, root: "/music", mode: .finds, send: .applied,
                    artistMbid: artistMbid.flatMap { MBID($0) })
    }

    @Test func emptyLedgerWithMatchingRootCarriesNothing() async {
        let outcome = await HubMoveProof.proveLidarr(entries: [], findsRoot: "/music", reads: Self.reads())
        #expect(outcome == .notTheSame)
    }

    @Test func entryWithOnlyAnArtistIdIsNotTheSame() async {
        let outcome = await HubMoveProof.proveLidarr(entries: [Self.entry(album: nil)], findsRoot: nil, reads: Self.reads())
        #expect(outcome == .notTheSame)
    }

    @Test func sameAlbumIdUnderAnotherArtistIsNotTheSame() async throws {
        let album = try Self.album(id: 50, artistId: 7, mbid: HubMoveLidarrTests.rgMBID)
        let outcome = await HubMoveProof.proveLidarr(entries: [Self.entry()], findsRoot: nil, reads: Self.reads(album: album))
        #expect(outcome == .notTheSame)
        let right = try Self.album(id: 50, artistId: 42, mbid: HubMoveLidarrTests.rgMBID)
        #expect(await HubMoveProof.proveLidarr(entries: [Self.entry()], findsRoot: nil, reads: Self.reads(album: right)) == .same)
    }

    @Test func libraryWithNoVerifiedSongIsNotTheSame() async {
        let outcome = await HubMoveProof.proveLibrary(samples: [], read: { _ in throw HubMoveProof.ReadFailure.unanswered },
                                                      savedFolderIds: [1], readFolders: { [] })
        #expect(outcome == .notTheSame)
    }

    // MARK: M1

    @Test func carriedLidarrWaitsForALiveMe() async throws {
        let rig = HubRig()
        try await HubMoveLidarrTests.seedLedger(rig)
        let (moved, result) = try await HubMoveLidarrTests().moved(rig, behind: HubMoveLidarrTests.lidarr())
        #expect(result == .moved(carriedLidarr: true))
        #expect(moved.lidarrClient != nil)
        let launched = rig.makeModel()   // a launch from the saved copy of `me`
        #expect(launched.hubCarriedLidarrScope != nil)
        #expect(launched.lidarrClient == nil)   // no write before one live answer
        await launched.refreshHubMe()
        #expect(launched.lidarrClient?.instanceScope == HubMoveLidarrTests.directScope)
    }

    // MARK: M2

    static func play() -> QueuedScrobble {
        QueuedScrobble(destination: .navidrome, song: AudioMetadata(HubMoveTests.song), listenedAt: Date())
    }

    @Test func startFreshAbortsWhenThePlaysCannotBeSetAside() async throws {
        let other = MockTransport()
        HubLibrary.serve(other, songs: [:])
        let rig = HubRig()
        rig.setNavidrome(transport: other)
        let model = try await rig.signedInDirectly()
        await model.scrobbles.queue.enqueue(Self.play())
        let result = await model.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
        #expect(result == .notTheSame)
        // The stash folder cannot be made: a file sits where its parent folder goes.
        try FileManager.default.createDirectory(at: rig.data, withIntermediateDirectories: true)
        let blocker = rig.data.appending(path: "Magpie")
        try? FileManager.default.removeItem(at: blocker)
        try Data("x".utf8).write(to: blocker)
        await model.startFreshWithHub()
        #expect(model.hubMode == nil)
        #expect(rig.hubStore.load().connection == nil)
        #expect(await model.scrobbles.queue.pending(.navidrome).count == 1)   // nothing lost, nothing cleared
    }

    @Test func restoreEnqueuesFirstDedupesAndThenDeletesTheStash() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        let scope = try #require(model.navidromeScope)
        let a = Self.play(), b = Self.play()
        await model.scrobbles.queue.enqueue(a)
        let url = AppModel.stashedScrobblesURL(in: rig.data, scope: scope)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([a, b]).write(to: url)
        await model.restoreStashedScrobbles()
        let ids = await model.scrobbles.queue.pending(.navidrome).map(\.id)
        #expect(ids.filter { $0 == a.id }.count <= 1)   // deduped by id
        #expect(ids.contains(b.id) || !rig.routing.navidrome.requests.filter { $0.url?.path().hasSuffix("/rest/scrobble") == true }.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

extension HubRig {
    /// The owner said yes to the plain-http Magpie server address in this rig.
    func hubDefaultsConsent() { PlainHTTPConsent(defaults: defaults, key: AppModel.hubPasswordConsentKey).grant([HubS43Tests.plain]) }
}
