import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 29 E1 (D381): offline follows the library: the probe, the bare ping and the reconnect go to Aurral's address in
/// Aurral only, there is no separate login, and Offline mode sends nothing at all.
@MainActor @Suite(.serialized) final class LibrarySourceOfflineAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    @Test func offline_probeFollowsSource() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        defer { model.signOut() }
        let navidrome = f.navidromeAsked, before = f.library.methods.count
        model.offlineGate.setMode(.automatic)
        model.offlineGate.beginReconnect()
        let ok = await model.reconnect(rebuildAlways: true)
        model.offlineGate.endReconnect()
        #expect(ok, "Aurral's connect got out in automatic offline")
        #expect(Array(f.library.methods.dropFirst(before)) == ["ping", "ping", "ping", "getUser"],
                "the app's bare ping, then D's connect (its bare ping, then ping and getUser): no login")
        #expect(f.navidromeAsked == navidrome, "nothing to Navidrome, no login anywhere")
        // The gate names Aurral's address: another server's ping isn't let out.
        model.offlineGate.setMode(.automatic)
        #expect(!model.offlineGate.admit(URLRequest(url: AurralOnlyFixture.home.appending(path: "rest/ping")), role: .probe))
        #expect(model.offlineGate.admit(URLRequest(url: f.aurral.base.appending(path: "rest/ping")), role: .probe))
    }

    @Test func offline_manualSendsNothingInAurralOnly() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        defer { model.signOut() }
        model.setOfflineMode(on: true)
        let asked = f.navidromeAsked + f.aurral.requests.count + f.library.requests.count
        await #expect(throws: (any Error).self) { _ = try await model.request { try await $0.extensions() } }
        await model.reconnectNow()
        _ = await model.probe(f.aurral.base)
        #expect(f.navidromeAsked + f.aurral.requests.count + f.library.requests.count == asked)
        model.setOfflineMode(on: false)
    }
}
