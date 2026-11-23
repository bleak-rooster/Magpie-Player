import AurralKit
import CarPlay
import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import CarPlayUI
@testable import Magpie

/// Round 29 E2 (owner, 2026-11-23, item 1; D388): the car in Aurral only inherits every gate. Its Library has no Finds;
/// its Discover is Aurral's own list (one row per item, the user's own unless everyone's are shown); its Playlists hold
/// the user's own playlists and never a flow or another user's; its Songs read every song through an empty `search3`,
/// put in title order on the phone for the letter groups (no native A–Z list). Nothing reaches Navidrome.
@MainActor @Suite(.serialized) final class AurralModeCarAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    @Test func car_aurralOnlyRows() async throws {
        try f.lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key"))
        f.library.setSongs([.init(id: "song:1", title: "Zebra"), .init(id: "song:2", title: "apple"),
                            .init(id: "song:3", title: "Mango")])
        let model = try await AurralModeItems.model(f, navidrome: true)
        defer { model.signOut() }
        let before = f.navidromeAsked
        let car = CarPlayLibraryAdapter(model: model)
        #expect(!model.libraryRows(carPlay: true).contains(.finds))
        #expect(model.carPlayFinds == nil)
        #expect(car.findsShelf == nil)
        #expect(car.tryOffer == .unavailable, "no Try it next: the row only describes (car copy unchanged)")
        // Discover: the user's flow and import, one row each, by Aurral id.
        #expect(try await car.discoverPlaylists().map(\.id) == ["flow:f1", "shared:p5"])
        // Playlists: the user's own hand-made playlist; never a flow, never sam's.
        let playlists = try await car.playlists()
        #expect(playlists.contains { $0.id == "shared:p1" })
        #expect(!playlists.contains { $0.id.hasPrefix("flow:") || $0.id == "shared:p2" })
        // Songs: every song, in title order on the phone.
        let index = try await car.songIndex()
        #expect(index.total == 3)
        #expect(try await car.songsByTitle(offset: 0, size: 3).map(\.title) == ["apple", "Mango", "Zebra"])
        #expect(f.navidromeAsked == before, "the car asks Navidrome nothing in Aurral only")
        #expect(!f.library.methods.contains("startScan"))
    }

    /// Fix round 1 (I1): more songs than the car reads. The index read reads them once (four pages at most) and says
    /// "Find more songs with Search."; opening groups reads nothing more (the read is kept until the next index read or
    /// another account).
    @Test func car_aurralOnlySongsCappedAndReadOnce() async throws {
        let count = AppModel.aurralOnlyCarSongCap + 1
        f.library.setSongs((0..<count).map { .init(id: "song:\($0)", title: String(format: "Song %05d", $0)) })
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let car = CarPlayLibraryAdapter(model: model)
        func searches() -> Int { f.library.methods.filter { $0 == "search3" }.count }
        let index = try await car.songIndex()
        let afterIndex = searches()
        #expect(afterIndex <= AppModel.aurralOnlyCarSongCap / AppModel.aurralOnlySongPage + 1, "bounded")
        #expect(index.total == AppModel.aurralOnlyCarSongCap)
        #expect(index.note == AurralModeCopy.moreSongsInSearch)
        let screen = CarPlayRows.songBands(index)
        #expect(screen.flatMap(\.rows).contains { $0.title == "Find more songs with Search." })
        _ = try await car.songsByTitle(offset: 0, size: 100)
        _ = try await car.songsByTitle(offset: 1_500, size: 100)
        #expect(searches() == afterIndex, "the groups read from the kept read")
        _ = try await car.songIndex()
        #expect(searches() == 2 * afterIndex, "a new index read reads again")
    }
}
