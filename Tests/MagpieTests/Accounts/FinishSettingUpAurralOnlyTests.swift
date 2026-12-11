import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import Magpie

/// Round 36 F1 review M2 (D562): the checklist and Home's card step aside on the same rule, `lidarrStepsAside`, so "All
/// set" and "no card" stay equal. The edge: a launch before the session is back with Aurral only saved (the Lidarr steps
/// aside, `isAurralOnly` not yet known). Before the fix the card still asked for Lidarr's steps there.
@MainActor @Suite(.serialized) final class FinishSettingUpAurralOnlyTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    @Test func signedOutAurralOnlyHasNeitherCardNorChecklist() async throws {
        try f.lidarrStore.save(AurralRequestsAppTests.lidarr)
        let first = try await f.aurralOnly()
        #expect(first.setUpChecklist == nil && !first.showsFinishSettingUp, "Aurral only: both step aside")
        defer { first.signOut() }
        let cold = f.makeModel()
        #expect(cold.session == nil && cold.lidarr != nil && cold.lidarrStepsAside)
        #expect(cold.setUpChecklist == nil, "the Lidarr steps aside: no checklist")
        #expect(!cold.showsFinishSettingUp, "nor the card")
        #expect(!cold.homeShowsFinishSettingUp)
    }
}
