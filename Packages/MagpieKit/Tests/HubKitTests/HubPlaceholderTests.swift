import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
@testable import HubKit
@testable import LidarrKit
@testable import SlskdKit

/// Round 43 I1 (owner, 2026-12-18; D654, plan D-P15): the placeholders both apps use, and the per-instance Lidarr and
/// slskd keys that make a new Lidarr behind the same Magpie server a new ledger scope.
@Suite struct HubPlaceholderTests {
    static let hub = URL(string: "https://music.example")!

    @Test func constantsAreTheContracts() throws {
        #expect(HubPlaceholders.session == "magpie.hub.session")
        #expect(HubPlaceholders.listenBrainzToken == "magpie-hub")
        #expect(HubPlaceholders.aurralPassword == "magpie-hub")
        #expect(HubPlaceholders.audioMusePassword == "magpie-hub")
        #expect(HubPlaceholders.lidarrKey(instance: "c07e2b9a51d4f368") == "magpie-hub-c07e2b9a51d4f368")
        #expect(HubPlaceholders.slskdKey(instance: "0a1b2c3d4e5f6071") == "magpie-hub-0a1b2c3d4e5f6071")
        // The session placeholder passes AudioMuse-AI's token check (three base64url parts) and Aurral's (non-empty).
        #expect(HubPlaceholders.session.split(separator: ".").count == 3)
        for kind in [HubServiceKind.navidrome, .aurral, .audiomuse, .lidarr, .slskd] {
            #expect(HubPlaceholders.base(kind, hub: Self.hub)?.absoluteString == "https://music.example/hub/\(kind.rawValue)")
        }
        #expect(HubPlaceholders.base(.listenbrainz, hub: Self.hub) == nil)
        let onPath = try #require(HubPlaceholders.base(.lidarr, hub: URL(string: "http://nas.local:8080/magpie/")!))
        #expect(onPath.absoluteString == "http://nas.local:8080/magpie/hub/lidarr")
    }

    @Test func lidarrScopeChangesWithItsInstance() throws {
        let base = try #require(HubPlaceholders.base(.lidarr, hub: Self.hub))
        let transport = MockTransport()
        let a = LidarrClient(base: base, apiKey: HubPlaceholders.lidarrKey(instance: "c07e2b9a51d4f368"), transport: transport)
        let again = LidarrClient(base: base, apiKey: HubPlaceholders.lidarrKey(instance: "c07e2b9a51d4f368"), transport: transport)
        let b = LidarrClient(base: base, apiKey: HubPlaceholders.lidarrKey(instance: "77aa07c3d9e2b816"), transport: transport)
        #expect(a.instanceScope == again.instanceScope)
        #expect(a.instanceScope != b.instanceScope)
    }

    @Test func slskdScopeChangesWithItsInstance() throws {
        let base = try #require(HubPlaceholders.base(.slskd, hub: Self.hub))
        let transport = MockTransport()
        let a = SlskdClient(base: base, apiKey: HubPlaceholders.slskdKey(instance: "0a1b2c3d4e5f6071"), transport: transport)
        let again = SlskdClient(base: base, apiKey: HubPlaceholders.slskdKey(instance: "0a1b2c3d4e5f6071"), transport: transport)
        let b = SlskdClient(base: base, apiKey: HubPlaceholders.slskdKey(instance: "1b2c3d4e5f607182"), transport: transport)
        #expect(a.instanceScope == again.instanceScope)
        #expect(a.instanceScope != b.instanceScope)
    }
}
