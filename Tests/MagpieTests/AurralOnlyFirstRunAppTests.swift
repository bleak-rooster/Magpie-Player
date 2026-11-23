import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 29 E1 (owner, 2026-11-23, Q1 "aurral only … with lidarr plugin connection or no connection"; D377): a first
/// run with no Navidrome. "Where's your music?" › Aurral signs in to Aurral 3 and makes the library session; an older
/// Aurral is refused with section 8's line and Navidrome offered; a relaunch opens Aurral only again.
@MainActor @Suite(.serialized) final class AurralOnlyFirstRunAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    @Test func firstRun_aurralWithoutNavidrome() async throws {
        let model = try await f.aurralOnly()
        #expect(model.session?.source == .aurralOnly && model.discover.connection != nil)
        #expect(model.sessionStore.load().saved == nil)
        #expect(f.navidromeAsked == 0)
        #expect(!f.library.requests.contains { r in
            let names = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
            return names.contains("p") || names.contains("apiKey")
        }, "token auth only")
        #expect(FirstRunCopy.title == "Where\u{2019}s your music?")
        #expect(FirstRunCopy.aurralDetail == "Sign in to Aurral 3 or later. Navidrome isn\u{2019}t needed.")
        let again = await f.relaunch()
        #expect(again.isAurralOnly && again.session != nil, "no Navidrome: Aurral only at every launch")
        again.signOut()
        model.signOut()
    }

    @Test func firstRun_olderAurralOffersNavidrome() async throws {
        f.aurral.useAurral213()
        let model = f.makeModel()
        await #expect(throws: AurralOnlyNeedsAurral3.self) {
            try await model.signInWithAurral(base: self.f.aurral.base, username: StubAurral.defaultUsername,
                                             password: StubAurral.defaultPassword)
        }
        #expect(model.session == nil && model.discover.connection == nil, "nothing kept; Navidrome is offered")
        #expect(FirstRunCopy.olderAurral
                == "Playing your library from Aurral needs Aurral 3 or later. Sign in with Navidrome instead, or update Aurral.")
        #expect(f.library.requests.isEmpty, "no /rest call to an older Aurral")
    }

    @Test func firstRun_wrongPasswordKeepsNothing() async throws {
        let model = f.makeModel()
        await #expect(throws: (any Error).self) {
            try await model.signInWithAurral(base: self.f.aurral.base, username: StubAurral.defaultUsername, password: "nope")
        }
        #expect(model.session == nil && model.discover.connection == nil)
    }
}
