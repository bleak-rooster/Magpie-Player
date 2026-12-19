import Foundation
import HubKit
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import SlskdKit
import Testing
@testable import Magpie

/// Round 43 I2 (owner answer 7; plan D-P25, D-P26; D692, D694): Lidarr's ledger is carried only on proof of the same
/// Lidarr, and stays bound to the instance it was proven against; slskd's records never are.
@MainActor @Suite(.serialized) struct HubMoveLidarrTests {
    static let directLidarr = LidarrConnection(base: URL(string: "http://nas.local:8686")!, apiKey: "test-key")
    static let findMBID = "42424242-4242-4242-8242-424242424242"
    static let rgMBID = "00000000-0000-0000-0000-000000000050"

    /// The direct Lidarr's scope, as its ledger records it.
    static var directScope: String {
        LidarrClient(base: directLidarr.base, apiKey: directLidarr.apiKey, transport: MockTransport()).instanceScope
    }

    /// A Lidarr behind the server that has (or hasn't) Magpie's find: artist 42, album 50.
    static func lidarr(albumMBID: String = rgMBID, roots: [String] = ["/music/library", "/music/samples"]) -> MockTransport {
        let t = MockTransport()
        func reply(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }
        t.stub(pathSuffix: "/api/v1/album/50", body: reply(["id": 50, "title": "Find", "artistId": 42, "foreignAlbumId": albumMBID,
                                                            "monitored": true]))
        t.stub(pathSuffix: "/api/v1/artist/42", body: reply(["id": 42, "artistName": "Find", "foreignArtistId": findMBID,
                                                             "path": "/music/samples/Find", "rootFolderPath": "/music/samples",
                                                             "monitored": true, "tags": [2]]))
        t.stub(pathSuffix: "/api/v1/rootfolder", body: reply(roots.enumerated().map { ["id": $0.offset + 1, "path": $0.element] }))
        t.stub(pathSuffix: "/api/v1/system/status", body: reply(["version": "2.0.0"]))
        return t
    }

    /// The direct Lidarr's ledger, with Magpie's find in it (or nothing).
    static func seedLedger(_ rig: HubRig, entries: Bool = true) async throws {
        let ledger = Ledger(fileURL: Ledger.defaultURL(in: rig.data), instance: directScope)
        guard entries else { return }
        try await ledger.record(LedgerEntry(lidarrArtistId: 42, albumId: 50, rgMbid: MBID(rgMBID)!, createdArtist: true,
                                            wasMonitoredBefore: false, root: "/music/samples", mode: .finds, send: .applied,
                                            artistMbid: MBID(findMBID)))
    }

    /// Signed in directly with the direct Lidarr connected; the server's Lidarr is `behind`.
    func moved(_ rig: HubRig, behind: MockTransport) async throws -> (AppModel, HubMoveResult) {
        rig.setNavidrome()
        rig.hub.setUpstream(.lidarr, base: Self.directLidarr.base, transport: behind, signIn: .apiKey("test-key"))
        try rig.lidarrStore.save(Self.directLidarr)
        let model = try await rig.signedInDirectly()
        #expect(model.lidarrScope == Self.directScope)
        let result = await model.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
        return (model, result)
    }

    @Test func ledgerCarriedOnlyWhenEveryEntryMatches() async throws {
        let rig = HubRig()
        try await Self.seedLedger(rig)
        let (model, result) = try await moved(rig, behind: Self.lidarr())
        #expect(result == .moved(carriedLidarr: true))
        #expect(model.lidarrScope == Self.directScope)   // the carried ledger confines here
        #expect(model.lidarrClient?.instanceScope == Self.directScope)
        let carried = try #require(rig.hubStore.load().connection?.carried?.lidarr)
        #expect(carried.instanceScope == Self.directScope)
        #expect(carried.instance == rig.hub.instance(of: .lidarr))
        #expect(model.hubMoveNotes?.lines == [HubCopy.moved])
    }

    @Test func oneMismatchCarriesNothing() async throws {
        let rig = HubRig()
        try await Self.seedLedger(rig)
        let (model, result) = try await moved(rig, behind: Self.lidarr(albumMBID: "00000000-0000-0000-0000-000000000099"))
        #expect(result == .moved(carriedLidarr: false))
        #expect(model.lidarrScope != Self.directScope)
        #expect(rig.hubStore.load().connection?.carried?.lidarr == nil)
        #expect(model.hubMoveNotes?.lines.contains(HubCopy.movedWithoutLidarr) == true)
    }

    @Test func overrideDroppedWhenTheInstanceChanges() async throws {
        let rig = HubRig()
        try await Self.seedLedger(rig)
        let (model, result) = try await moved(rig, behind: Self.lidarr())
        #expect(result == .moved(carriedLidarr: true))
        #expect(model.lidarrScope == Self.directScope)
        // The admin points the server at another Lidarr: a new instance; the old ledger must never match it.
        rig.hub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8687")!, transport: Self.lidarr(), signIn: .apiKey("other-key"))
        await model.refreshHubMe()
        #expect(model.lidarrScope != Self.directScope)
        #expect(model.lidarrClient?.instanceScope != Self.directScope)
    }

    @Test func emptyLedgerCarriesNothingRootOrNot() async throws {
        for rootThere in [true, false] {
            let rig = HubRig()
            try await Self.seedLedger(rig, entries: false)
            rig.setNavidrome()
            rig.hub.setUpstream(.lidarr, base: Self.directLidarr.base,
                                transport: Self.lidarr(roots: rootThere ? ["/music/library", "/music/samples"] : ["/music/library"]),
                                signIn: .apiKey("test-key"))
            try rig.lidarrStore.save(Self.directLidarr)
            let model = try await rig.signedInDirectly()
            let scope = try #require(model.navidromeScope)
            FindsSetupStore(defaults: rig.defaults).save(FindsSetup(lidarrScope: Self.directScope, navidromeScope: scope,
                                                                    useFindsFolder: true, findsRoot: "/music/samples"))
            model.reloadFindsSetup()
            let result = await model.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
            #expect(result == .moved(carriedLidarr: false), "root there: \(rootThere)")   // S43 I2 (D682): an empty ledger proves nothing
        }
    }

    @Test func notCarriedMeansEmptyLedgerAndSwitchOff() async throws {
        let rig = HubRig()
        try await Self.seedLedger(rig)
        rig.gateDefaults.set(true, forKey: LidarrWriteGate.enabledKey(scope: Self.directScope))
        let (model, result) = try await moved(rig, behind: Self.lidarr(albumMBID: "00000000-0000-0000-0000-000000000099"))
        #expect(result == .moved(carriedLidarr: false))
        #expect(!model.changesAllowed)
        let scope = try #require(model.lidarrScope)
        #expect(scope != Self.directScope)
        #expect(try await Ledger(fileURL: Ledger.defaultURL(in: rig.data), instance: scope).entries.isEmpty)
        // The old ledger and switch stay, under the old scope, for a return.
        #expect(try await Ledger(fileURL: Ledger.defaultURL(in: rig.data), instance: Self.directScope).entries.count == 1)
        #expect(rig.gateDefaults.bool(forKey: LidarrWriteGate.enabledKey(scope: Self.directScope)))
    }

    @Test func slskdNeverCarried() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        rig.hub.setUpstream(.slskd, base: URL(string: "http://nas.local:5030")!, transport: MockTransport(), signIn: .apiKey("test-key"))
        let model = try await rig.signedInDirectly()
        let directSlskd = SlskdConnection(base: URL(string: "http://nas.local:5030")!, apiKey: "test-key")
        let directStore = InMemorySlskdStore(directSlskd)
        model.slskdStore = directStore
        model.readSlskdConnection()
        let directScope = try #require(model.slskdScope)
        model.setSlskdChangesAllowed(true)
        #expect(await model.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
                == .moved(carriedLidarr: false))
        #expect(model.slskd?.base == URL(string: "https://music.example/hub/slskd")!)
        #expect(model.slskdScope != directScope)
        #expect(!model.slskdChangesAllowed)
        #expect(model.hubMoveNotes?.lines.contains(HubCopy.slskdOff) == true)
        #expect(directStore.load() == directSlskd)   // the old records stay for a return
        #expect(rig.gateDefaults.bool(forKey: SlskdWriteGate.enabledKey(scope: directScope)))
    }
}
