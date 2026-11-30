import Foundation
import Testing
@testable import MagpieCore

/// Round 30 D (owner, 2026-11-30): "for the Flows section, make sure that it presents these in the order of last played,
/// alphabetical order, or random order, based on a setting that can be changed" (D414).
@Suite struct HomeFlowsOrderTests {
    private func flows(_ count: Int) -> [Playlist] {
        (0..<count).map { Playlist(id: "p\($0)", name: "Mix \($0)", songCount: 1, duration: 1) }
    }

    /// Random is one order per seed: the same seed gives the same order whatever order the list came in, and a flow
    /// added or gone leaves the rest in their places relative to each other; another seed gives another order.
    @Test func randomIsSeededAndStable() {
        let list = flows(20)
        #expect(HomeFlowsOrder.allCases == [.lastPlayed, .alphabetical, .random])
        let first = HomeFlowsOrder.random.sorted(list, lastPlayed: [:], seed: 42).map(\.id)
        #expect(Set(first) == Set(list.map(\.id)) && first.count == list.count, "every flow once")
        #expect(HomeFlowsOrder.random.sorted(list.reversed(), lastPlayed: [:], seed: 42).map(\.id) == first,
                "the order the server gave doesn't matter")
        #expect(HomeFlowsOrder.random.sorted(list, lastPlayed: ["p3": Date()], seed: 42).map(\.id) == first,
                "plays don't move a random order")
        #expect(first != list.map(\.id) && first != HomeFlowsOrder.alphabetical.sorted(list, lastPlayed: [:]).map(\.id),
                "shuffled, not as listed or A to Z")
        let others = (1...5).map { HomeFlowsOrder.random.sorted(list, lastPlayed: [:], seed: UInt64($0)).map(\.id) }
        #expect(others.allSatisfy { $0 != first }, "another seed, another order")
        let fewer = HomeFlowsOrder.random.sorted(Array(list.dropFirst(3)), lastPlayed: [:], seed: 42).map(\.id)
        #expect(fewer == first.filter { !["p0", "p1", "p2"].contains($0) }, "the rest keep their places")
        // The other orders ignore the seed.
        #expect(HomeFlowsOrder.alphabetical.sorted(list, lastPlayed: [:], seed: 7)
                == HomeFlowsOrder.alphabetical.sorted(list, lastPlayed: [:]))
        #expect(HomeFlowsOrder.lastPlayed.sorted(list, lastPlayed: ["p5": Date()], seed: 7).first?.id == "p5")
    }

    /// A saved choice this build doesn't know reads as Last played, and Random round-trips; the rest of the layout is
    /// kept either way.
    @Test func unknownReadsLastPlayed() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(HomeFlowsOrder.self, from: Data(#""shuffled""#.utf8)) == .lastPlayed)
        #expect(try decoder.decode(HomeFlowsOrder.self, from: Data(#""random""#.utf8)) == .random)
        #expect(try decoder.decode([HomeFlowsOrder].self, from: Data(#"["alphabetical","x"]"#.utf8))
                == [.alphabetical, .lastPlayed])
        let odd = Data(#"{"version":1,"homeFlowsOrder":"byMood","showsRecentlyAdded":false}"#.utf8)
        #expect(LayoutPreferences.decode(odd).homeFlowsOrder == .lastPlayed)
        #expect(LayoutPreferences.decode(odd).showsRecentlyAdded == false)
        var layout = LayoutPreferences.defaultValue
        layout.homeFlowsOrder = .random
        #expect(LayoutPreferences.decode(layout.encoded()).homeFlowsOrder == .random)
    }
}
