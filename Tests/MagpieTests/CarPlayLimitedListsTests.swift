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

/// Round 47 (owner, 2026-12-29): "On some CarPlay setups you can't scroll more than 10 items." A page holds at most ten
/// rows whatever the car reports and whether or not it says it limits lists (D732, fix round 1 I1); a list on screen is
/// laid out again the moment the ceiling drops so its "More…" is still there (D733); Home too; and Search ends with
/// "More results…" (D734).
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
        // Eight albums for every list but the A–Z read, so each Home shelf has tiles to share.
        t.stub(pathSuffix: "/rest/getAlbumList2") { request in
            let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
            let type = items.first { $0.name == "type" }?.value ?? ""
            let albums = type == "alphabeticalByName" ? [] : (1...8).map {
                #"{"id":"\#(type)\#($0)","name":"\#(type) \#($0)","artist":"A","songCount":1}"#
            }
            return MockTransport.Response(status: 200, body: subsonic(#""albumList2":{"album":[\#(albums.joined(separator: ","))]}"#))
        }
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

    /// A car whose reported maximum is `reported()` (the tests move it, then tell the controller the limits changed).
    /// `limited`: the car says it limits lists (`.lists`), so pages hold ten rows at most (D744); most tests drive that case.
    func car(_ model: AppModel, limited: Bool = true, reported: @escaping () -> (items: Int, sections: Int))
        -> (FakeCarInterface, CarPlayController) {
        let car = FakeCarInterface()
        let controller = CarPlayController(interfaceController: car, library: CarPlayLibraryAdapter(model: model),
                                           player: model.player)
        controller.reportedListLimits = reported
        controller.listsLimited = limited
        controller.setAvailability(.ready(account: "one"))
        return (car, controller)
    }

    func changed(_ controller: CarPlayController, _ limited: CPLimitableUserInterface = [.lists]) {
        controller.sessionConfiguration(CPSessionConfiguration(delegate: controller), limitedUserInterfacesChanged: limited)
    }

    func group(_ n: Int) -> [CPSectionModel] { CarPlayPagingTests.group(n) }

    func rows(_ list: CPListTemplate?) -> [String] { FakeCarInterface.texts(list) }

    // MARK: D744 (supersedes D732)

    /// Owner, 2026-12-30: "For the risk, make the limit at 10, but in your calculations, include the next and previous
    /// buttons." Ten only while the car says it limits lists; otherwise exactly what it reports.
    @Test func theCeilingIsTenOnlyWhileTheCarLimitsLists() async throws {
        let model = try await signedInModel()
        var reported = (items: 24, sections: 12)
        let (_, controller) = car(model, limited: false) { reported }
        defer { controller.disconnect() }
        #expect(controller.listLimits() == (items: 24, sections: 12), "no flag: exactly what the car reports")
        reported = (items: 500, sections: 12)
        #expect(controller.listLimits().items == 500)
        changed(controller, [.lists])
        #expect(await eventually { controller.listsLimited })
        #expect(controller.listLimits() == (items: 10, sections: 12), "limited and 500: ten; sections as reported")
        reported = (items: 6, sections: 3)
        #expect(controller.listLimits() == (items: 6, sections: 3), "limited and 6: six")
        changed(controller, [])
        #expect(await eventually { !controller.listsLimited })
        #expect(controller.listLimits() == (items: 6, sections: 3))
    }

    /// The flag turning on re-pages a list on screen to ten with More… last, though the reported numbers don't move; and
    /// turning it off lays the list out for the long page again (a list on screen keeps its shape, D733's rule, so the
    /// longer page shows when it is laid out again, here by the next change).
    @Test func theFlagTurningOnRepagesTheListOnScreenAndOffRestoresIt() async throws {
        let model = try await signedInModel()
        let (car, controller) = car(model, limited: false) { (items: 24, sections: 12) }
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Mix", sections: group(30))))
        #expect(await eventually { rows(car.topList).count == 24 && rows(car.topList).last == "More\u{2026}" })
        let depth = car.templates.count

        changed(controller, [.lists])
        #expect(await eventually { rows(car.topList).count == 10 }, "re-paged at once: \(rows(car.topList).count)")
        #expect(rows(car.topList).last == "More\u{2026}")
        #expect(car.templates.count == depth)
        await reachEveryRow(car, count: 30, within: 10)

        changed(controller, [])
        #expect(await eventually { controller.listLimits().items == 24 }, "off: the long page by the existing rules")
        let list = try #require(car.topList)
        let binding = try #require(controller.bindings[ObjectIdentifier(list)])
        #expect(await eventually { binding.limits?.items == 24 || binding.pending != nil || rows(list).count > 10 })
    }

    // MARK: D733

    /// A list opened under a larger report keeps its long page when the ceiling drops: the car cuts it and "More…" with
    /// it. Now it is laid out again at once, and every row is still reachable.
    @Test func aListOnScreenIsRepagedWhenTheCeilingDrops_moreStaysReachable() async throws {
        let model = try await signedInModel()
        var reported = (items: 24, sections: 12)
        let (car, controller) = car(model) { reported }
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Mix", sections: group(30))))
        #expect(await eventually { rows(car.topList).count == 10 }, "ten while limited, though the car reports 24")
        reported = (items: 8, sections: 12)
        let depth = car.templates.count

        changed(controller)
        #expect(await eventually { rows(car.topList).count <= 8 }, "re-laid out while on screen")
        #expect(rows(car.topList).last == "More\u{2026}")
        #expect(car.templates.count == depth)
        await reachEveryRow(car, count: 30, within: 8)
    }

    /// Follows More… from the list on top to its end; every `A..` row is seen and no page is over `within`.
    func reachEveryRow(_ car: FakeCarInterface, count: Int, within: Int) async {
        var seen = Set(rows(car.topList).filter { $0.hasPrefix("A") })
        for _ in 0..<(count + 2) where rows(car.topList).last == "More\u{2026}" {
            let before = rows(car.topList)
            car.tap("More\u{2026}", in: car.topList)
            #expect(await eventually { rows(car.topList) != before })
            #expect(await eventually { rows(car.topList).first == "Previous\u{2026}" })
            #expect(rows(car.topList).count <= within)
            seen.formUnion(rows(car.topList).filter { $0.hasPrefix("A") })
        }
        #expect(seen.count == count, "every row reachable through More…")
    }

    /// M2: the ceiling drops after More… replaced the page: the second page is laid out again and the list still ends.
    @Test func reshapeAfterMoreReplacedThePage() async throws {
        let model = try await signedInModel()
        var reported = (items: 24, sections: 12)
        let (car, controller) = car(model) { reported }
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Mix", sections: group(30))))
        #expect(await eventually { rows(car.topList).last == "More\u{2026}" })
        car.tap("More\u{2026}", in: car.topList)
        #expect(await eventually { rows(car.topList).first == "Previous\u{2026}" })
        let depth = car.templates.count

        reported = (items: 8, sections: 12)
        changed(controller)
        #expect(await eventually { rows(car.topList).count <= 8 && rows(car.topList).contains("A11") })
        #expect(car.templates.count == depth)
        #expect(!rows(car.topList).isEmpty)
        await reachEveryRow(car, count: 23, within: 8)   // this page (A08–A13) to the end; the rows before are behind Previous…
    }

    /// M2: the ceiling drops while a More… replacement is on its way (the pop not answered yet).
    @Test func reshapeWhileAMoreReplacementIsPending() async throws {
        let model = try await signedInModel()
        var reported = (items: 24, sections: 12)
        let (car, controller) = car(model) { reported }
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Other", sections: group(2))))
        controller.perform(.open(.letterGroup(title: "Mix", sections: group(30))))
        #expect(await eventually { rows(car.topList).last == "More\u{2026}" })
        car.defersPopCompletions = true
        car.tap("More\u{2026}", in: car.topList)
        #expect(car.pendingPops == 1)

        reported = (items: 8, sections: 12)
        changed(controller)
        // The page is shown, then opened again under its new title (a second replacement): the car answers each pop.
        let settled = await eventually {
            car.finishPops()
            return car.pendingPops == 0 && rows(car.topList).first == "Previous\u{2026}" && car.templates.count == 3
        }
        #expect(settled, "top \(car.topList?.title ?? "nil") \(rows(car.topList)), depth \(car.templates.count)")
        #expect(rows(car.topList).count <= 8)
        #expect(rows(car.topList).last == "More\u{2026}" || rows(car.topList).last == "A30")
    }

    /// A list that already fits the new ceiling keeps its shape (a list being browsed never jumps).
    @Test func aListThatStillFitsKeepsItsShape() async throws {
        let model = try await signedInModel()
        var reported = (items: 24, sections: 12)
        let (car, controller) = car(model) { reported }
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Few", sections: group(8))))
        #expect(await eventually { rows(car.topList).count == 8 })
        let list = try #require(car.topList)
        let binding = try #require(controller.bindings[ObjectIdentifier(list)])
        let before = rows(list)

        reported = (items: 8, sections: 12)
        changed(controller)
        #expect(await eventually { binding.limits?.items == 8 }, "laid out again for eight, and it still fits")
        #expect(rows(list) == before)
        #expect(car.topList === list)
        #expect(binding.pending == nil && !binding.reshapeAtOnce)
    }

    /// M1: a flag left on a list that fits again, or whose rebuild changed nothing, must not let a later change reshape
    /// the list being browsed: that one is held back as before.
    @Test func aStaleReshapeFlagNeverReshapesALaterChange() async throws {
        let model = try await signedInModel()
        let (car, controller) = car(model) { (items: 24, sections: 12) }
        defer { controller.disconnect() }
        controller.perform(.open(.letterGroup(title: "Few", sections: group(8))))
        #expect(await eventually { rows(car.topList).count == 8 })
        let list = try #require(car.topList)
        let binding = try #require(controller.bindings[ObjectIdentifier(list)])

        binding.reshapeAtOnce = true
        controller.apply(binding.shown, to: binding, placeholder: false)   // the same shape: nothing to rebuild
        #expect(!binding.reshapeAtOnce, "consumed even though nothing changed")

        controller.apply(group(5), to: binding, placeholder: false)   // a new shape while on screen
        #expect(binding.pending != nil, "held back, not shown")
        #expect(rows(list).count == 8)

        // And when the ceiling is no longer cut by the list, the flag goes with it.
        binding.pending = nil
        binding.reshapeAtOnce = true
        changed(controller)
        #expect(await eventually { !binding.reshapeAtOnce })
    }

    /// Home is laid out again with the new ceiling, not refreshed from the rows it captured at load.
    @Test func homeIsLaidOutAgainForTheNewCeiling() async throws {
        let model = try await signedInModel()
        var reported = (items: 24, sections: 12)
        let (_, controller) = car(model) { reported }
        defer { controller.disconnect() }
        func homeReads() -> Int {
            transport.inner.requests.filter { $0.url?.path.hasSuffix("getAlbumList2") == true }.count
        }
        #expect(await eventually { controller.home?.limits?.items == 10 }, "Home is laid out for ten at load (limited)")
        let before = homeReads()

        reported = (items: 6, sections: 12)
        changed(controller)
        #expect(await eventually { homeReads() > before }, "Home's shelves are read again")
        #expect(await eventually { controller.home?.limits?.items == 6 }, "and laid out for six rows")
    }

    /// N1 (fix round 2): the car's Home never drops a shelf. With the ceiling at 8 rows Jump back in keeps its 6 and one
    /// more shelf; the last row is "More…", and it opens the shelves that didn't fit.
    @Test func homeMoreOpensTheShelvesThatDidNotFit() async throws {
        let model = try await signedInModel()
        model.updatePreferences { for s in HomeSection.allCases { $0.layout.home.set(s, visible: true, keepingOneOf: []) } }
        let (car, controller) = car(model) { (items: 8, sections: 12) }
        defer { controller.disconnect() }
        func home() -> CPListTemplate? {
            guard let list = car.tab(0) else { return nil }
            controller.templateWillAppear(list, animated: false)
            return list
        }
        #expect(await eventually { rows(home()).last == "More\u{2026}" }, "\(rows(home()))")
        let onHome = FakeCarInterface.headers(home()).compactMap { $0 }
        #expect(onHome.first == "Jump back in" && rows(home()).count == 8)
        let more = try #require(home()?.sections.last?.items.first as? CPListItem)
        #expect(more.detailText?.hasSuffix("more shelves") == true)

        car.tap("More\u{2026}", in: home())
        #expect(car.topList?.title == "More on Home")
        #expect(await eventually { !rows(car.topList).isEmpty })
        let rest = FakeCarInterface.headers(car.topList).compactMap { $0 }
        #expect(!rest.isEmpty && Set(rest).isDisjoint(with: onHome), "the shelves that didn't fit, none twice")
        #expect(Set(onHome + rest).isSuperset(of: ["Jump back in", "Recently added", "Most played"]))
        #expect(car.templates.count == 2, "one level down from Home")
    }

    // MARK: D734

    func searchAnswer(_ controller: CarPlayController) async -> [CPListItem] {
        var answered: [CPListItem] = []
        var done = false
        controller.searchTemplate(CPSearchTemplate(), updatedSearchText: "drive") { items in
            answered = items
            done = true
        }
        _ = await eventually { done }
        return answered
    }

    @Test func searchOverTheCeilingEndsWithMoreResults() async throws {
        let model = try await signedInModel()
        let (_, controller) = car(model) { (items: 12, sections: 12) }
        defer { controller.disconnect() }
        let answered = await searchAnswer(controller)
        #expect(answered.count == 10)
        let last = try #require(answered.last)
        #expect(last.text == "More results\u{2026}")
        #expect(last.detailText == "21 more")
        #expect(last.userInfo as? RowAction == .open(.searchResults(query: "drive")))
    }

    /// M5: a tap on More results… opens the full results as a list, which pages on to its end.
    @Test func moreResultsOpensTheFullResultsAndPagesToTheEnd() async throws {
        let model = try await signedInModel()
        let (car, controller) = car(model) { (items: 12, sections: 12) }
        defer { controller.disconnect() }
        let answered = await searchAnswer(controller)
        let last = try #require(answered.last)
        let depth = car.templates.count
        var finished = false
        controller.searchTemplate(CPSearchTemplate(), selectedResult: last) { finished = true }
        #expect(finished)
        #expect(car.templates.count == depth + 1)
        #expect(car.topList?.title == "drive")
        #expect(await eventually { rows(car.topList).contains("Drive 0") })
        #expect(rows(car.topList).count <= 10)
        var seen = Set(rows(car.topList).filter { $0.hasPrefix("Drive") })
        for _ in 0..<40 where rows(car.topList).last == "More\u{2026}" {
            let before = rows(car.topList)
            car.tap("More\u{2026}", in: car.topList)
            #expect(await eventually { rows(car.topList).first == "Previous\u{2026}" }, "page after \(before)")
            seen.formUnion(rows(car.topList).filter { $0.hasPrefix("Drive") })
        }
        #expect(seen.count == 30, "every result reachable")
    }
}
