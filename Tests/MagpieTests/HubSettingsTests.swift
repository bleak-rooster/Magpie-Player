import Foundation
import HubKit
import MagpieTestSupport
import Testing
@testable import Magpie

/// Round 43 I3 (owner, 2026-12-18; plan §5 I3, §6; D668–D671): Settings in Magpie server mode. The decisions are plain
/// functions (`HubSettings`), pinned here with §6's words verbatim; the hosted ones run the real model.
@MainActor @Suite(.serialized) struct HubSettingsTests {
    static let address = URL(string: "https://music.example")!

    static func hub(_ services: [HubServiceKind: HubServiceState]) -> HubMode {
        HubMode(address: address, username: "jordan", isAdmin: false, services: services)
    }

    static let allReady = hub(Dictionary(uniqueKeysWithValues: HubServiceKind.allCases.map { ($0, HubServiceState.ready) }))

    /// §6: every state has its words and its symbol (text plus symbol, never colour alone), on the page and in the row.
    @Test func everyStateHasWordsAndASymbol() {
        let words: [HubServiceState: (String, String)] = [
            .ready: ("Through your Magpie server", "checkmark.circle"),
            .needsSignIn: ("Add your sign-in on your Magpie server", "person.crop.circle.badge.exclamationmark"),
            .signInRefused: ("Your Magpie server couldn't sign in. Update it there.", "exclamationmark.triangle"),
            .notPermitted: ("Not turned on for you. Ask whoever runs your Magpie server.", "lock"),
        ]
        for (state, expected) in words {
            let line = HubSettings.line(state, kind: .lidarr)
            #expect(line.text == expected.0 && line.symbol == expected.1)
            let summary = HubSettings.summary(state)
            #expect(!summary.text.isEmpty && summary.symbol != nil)
        }
        // A service that isn't set up says so by name (a page reached from an old link).
        #expect(HubSettings.line(.notSetUp, kind: .slskd).text == "Not set up on your Magpie server: Soulseek (slskd).")
        #expect(!HubSettings.line(.notSetUp, kind: .slskd).symbol.isEmpty)
        // Open Magpie server only where the owner can fix it there.
        #expect(HubSettings.offersOpenServer(.needsSignIn) && HubSettings.offersOpenServer(.signInRefused))
        #expect(![HubServiceState.ready, .notPermitted, .notSetUp].contains(where: HubSettings.offersOpenServer))
    }

    @Test func formsHiddenInHubMode() {
        #expect(HubSettings.showsSignInForm(hub: nil))
        #expect(!HubSettings.showsSignInForm(hub: Self.allReady))
    }

    @Test func notSetUpRowsHiddenAndListed() {
        var services = Self.allReady.services
        services[.audiomuse] = .notSetUp
        services[.slskd] = nil   // the server says nothing: not set up
        services[.lidarr] = .needsSignIn
        let hub = Self.hub(services)
        #expect(HubSettings.rows(hub: hub) == [.magpieServer, .account, .lidarr, .aurral, .listenBrainz])
        #expect(HubSettings.notSetUpLine(hub) == "Not set up on your Magpie server: AudioMuse-AI, Soulseek (slskd).")
        #expect(HubSettings.notSetUpLine(Self.allReady) == nil)
        // Navidrome not set up (Aurral is the library): its row goes too.
        services[.navidrome] = .notSetUp
        #expect(!HubSettings.rows(hub: Self.hub(services)).contains(.account))
    }

    @Test func magpieServerRowFirst() {
        #expect(HubSettings.rows(hub: Self.allReady).first == .magpieServer)
        #expect(HubSettings.rows(hub: Self.allReady).count == 7, "seven rows at most (D216, D607)")
        #expect(HubSettings.rows(hub: nil) == SettingsPage.accountsAndServers, "direct mode is as it was")
        #expect(!SettingsPage.accountsAndServers.contains(.magpieServer))
        #expect(SettingsView.identifier(.magpieServer) == "settings-magpie-server")
        #expect(HubCopy.signedInAs("jordan") == "Signed in as jordan")
        #expect(HubSettings.kind(of: .magpieServer) == nil)
    }

    @Test func signInSharingReplacedByItsLine() async throws {
        #expect(HubCopy.sharingLine == "Each device signs in to your Magpie server itself.")
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInToHub()
        #expect(model.hubMode != nil)   // the section reads exactly this: a line in place of the iCloud switch
        let direct = try await HubRig().signedInDirectly()
        #expect(direct.hubMode == nil)
    }

    @Test func finishSettingUpAsksNothingTheHubHolds() {
        #expect(HubSettings.finishSettingUpAsksForSignIn(hub: nil))
        #expect(!HubSettings.finishSettingUpAsksForSignIn(hub: Self.allReady))
    }

    /// Through the real model: the services a stub server has set up are the rows, in the page order.
    @Test func rowsFollowWhatTheServerHasSetUp() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        rig.hub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8686")!, transport: MockTransport(), signIn: nil)
        let model = try await rig.signedInToHub()
        let hub = try #require(model.hubMode)
        #expect(HubSettings.rows(hub: hub) == [.magpieServer, .account, .lidarr])
        #expect(hub.services[.lidarr] == .needsSignIn)
        #expect(model.hubAccountPage == URL(string: "https://music.example/settings/magpie-account"))
    }
}
