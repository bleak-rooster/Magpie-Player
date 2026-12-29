import CarPlay
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
import UIKit
@testable import CarPlayUI
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
"""#.utf8)
private let home = URL(string: "http://nas.local:4533")!

private func subsonic(_ body: String) -> Data {
    Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(body)}}"#.utf8)
}

/// Round 47 (owner, 2026-12-29): "On some CarPlay setups you can't scroll more than 10 items." While the car limits
/// lists (`.lists`) a page holds at most ten rows (D732); a list on screen is laid out again the moment driving starts so
/// its "More…" is still there (D733); Home too; and Search ends with "More results…" (D734).
@MainActor @Suite(.serialized) final class CarPlayLimitedListsTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "CarPlayLimitedListsTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "CarPlayLimitedListsTests.\(UUID().uuidString)")!
    let transport = HostSwitchTransport()
    let engine = FakeEngine()

    init() {
        let t = transport.inner
        t.stub(pathSuffix: "/rest/ping", body: ok)
        t.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        t.stub(pathSuffix: "/rest/getAlbumList2", body: subsonic(#""albumList2":{"album":[]}"#))
        t.stub(pathSuffix: "/rest/getPlaylists", body: subsonic(#""playlists":{"playlist":[]}"#))
        let songs = (0..<30).map { #"{"id":"s\#($0)","title":"Drive \#($0)","artist":"A","album":"B","duration":60}"# }
        t.stub(pathSuffix: "/rest/search3", body: subsonic(#""searchResult3":{"song":[\#(songs.joined(separator: ","))]}"#))
    }

    deinit {
        store.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    func signedInModel() async throws -> AppModel {
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport, probeTransport: transport,
                             engine: engine, defaults: defaults, systemNowPlaying: false, notifications: false,
                             network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
        try await model.signIn(urls: [home], username: "jordan", password: "pw")
        await model.downloads!.settled()
        model.updatePreferences {
            $0.downloads.preDownload = 0
            $0.layout.home = .build13
        }
        return model
    }

    /// A car that reports `reported` and limits lists when told to (`drive`), as the session configuration would.
    func car(_ model: AppModel, reported: (items: Int, sections: Int) = (items: 12, sections: 12))
        -> (FakeCarInterface, CarPlayController) {
        let car = FakeCarInterface()
        let controller = CarPlayController(interfaceController: car, library: CarPlayLibraryAdapter(model: model),
                                           player: model.player)
        controller.reportedListLimits = { reported }
        controller.setAvailability(.ready(account: "one"))
        return (car, controller)
    }

    func drive(_ controller: CarPlayController, _ limited: CPLimitableUserInterface) {
        controller.sessionConfiguration(CPSessionConfiguration(delegate: controller), limitedUserInterfacesChanged: limited)
    }

    func group(_ n: Int) -> [CPSectionModel] { CarPlayPagingTests.group(n) }

    // MARK: D732, D733

    /// A list opened while parked keeps its long page when driving starts: the car cuts it and "More…" with it. Now it is
    /// laid out again at once for ten rows, and every row is still reachable.
    @Test func aListOnScreenIsRepagedWhenDrivingStarts_moreStaysReachable() async throws {
        let model = try await signedInModel()
        let (car, controller) = car(model)
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Mix", sections: group(30))))
        #expect(await eventually { FakeCarInterface.texts(car.topList).count == 12 })
        let depth = car.templates.count

        drive(controller, [.lists])
        #expect(await eventually { FakeCarInterface.texts(car.topList).count <= 10 }, "re-laid out while on screen")
        #expect(FakeCarInterface.texts(car.topList).last == "More\u{2026}")
        #expect(car.templates.count == depth)

        var seen = Set(FakeCarInterface.texts(car.topList).filter { $0.hasPrefix("A") })
        for _ in 0..<6 where FakeCarInterface.texts(car.topList).last == "More\u{2026}" {
            let before = car.topList?.title
            car.tap("More\u{2026}", in: car.topList)
            #expect(await eventually { car.topList?.title != before })
            #expect(await eventually { FakeCarInterface.texts(car.topList).first == "Previous\u{2026}" })
            #expect(FakeCarInterface.texts(car.topList).count <= 10)
            seen.formUnion(FakeCarInterface.texts(car.topList).filter { $0.hasPrefix("A") })
        }
        #expect(seen.count == 30, "every row reachable through More…")
    }

    /// A list that already fits the new ceiling keeps its shape (a list being browsed never jumps).
    @Test func aListThatStillFitsKeepsItsShape() async throws {
        let model = try await signedInModel()
        let (car, controller) = car(model)
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Few", sections: group(8))))
        #expect(await eventually { FakeCarInterface.texts(car.topList).count == 8 })
        let list = try #require(car.topList)
        let before = FakeCarInterface.texts(list)

        drive(controller, [.lists])
        await Task { @MainActor in }.value
        await Task { @MainActor in }.value
        #expect(FakeCarInterface.texts(list) == before)
        #expect(car.topList === list)
    }

    /// Home is laid out again with the new ceiling, not refreshed from the rows it captured at load.
    @Test func homeIsLaidOutAgainForTheNewCeiling() async throws {
        let model = try await signedInModel()
        let (car, controller) = car(model)
        defer { controller.disconnect() }
        func homeReads() -> Int {
            transport.inner.requests.filter { $0.url?.path.hasSuffix("getAlbumList2") == true }.count
        }
        #expect(await eventually { controller.home?.limits?.items == 12 }, "Home is laid out for what it was told at load")
        _ = car
        let before = homeReads()

        drive(controller, [.lists])
        #expect(await eventually { homeReads() > before }, "Home's shelves are read again")
        #expect(await eventually { controller.home?.limits?.items == 10 }, "and laid out for ten rows")
    }

    /// D735: the limits reported and the ceiling used are logged once at connect and on each change (the line itself
    /// is read in the field; here its numbers are the ones the pages use).
    @Test func theCeilingUsedFollowsTheLimitFlag() async throws {
        let model = try await signedInModel()
        let (_, controller) = car(model, reported: (items: 12, sections: 12))
        defer { controller.disconnect() }
        #expect(controller.listLimits().items == 12)
        drive(controller, [.lists])
        #expect(await eventually { controller.listLimits().items == 10 })
        drive(controller, [])
        #expect(await eventually { controller.listLimits().items == 12 })
    }

    // MARK: D734

    @Test func searchOverTheCeilingEndsWithMoreResults() async throws {
        let model = try await signedInModel()
        let (_, controller) = car(model, reported: (items: 12, sections: 12))
        defer { controller.disconnect() }
        drive(controller, [.lists])
        #expect(await eventually { controller.listLimits().items == 10 })

        var answered: [CPListItem] = []
        var done = false
        controller.searchTemplate(CPSearchTemplate(), updatedSearchText: "drive") { items in
            answered = items
            done = true
        }
        #expect(await eventually { done })
        #expect(answered.count == 10)
        let last = try #require(answered.last)
        #expect(last.text == "More results\u{2026}")
        #expect(last.detailText == "21 more")
        #expect(last.userInfo as? RowAction == .open(.searchResults(query: "drive")))
    }
}
