import Foundation
import HubKit
import MagpieTestSupport
import Testing
@testable import Magpie

/// Round 43 I3 (owner answer 7, 2026-12-18; plan §4.9, §6; D672–D674): the Move row, its outcomes in §6's words, and the
/// way back.
@MainActor @Suite(.serialized) struct HubMoveSettingsTests {
    @Test func moveRowOnlyInDirectMode() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        #expect(HubSettings.offersMove(hub: model.hubMode, signedInDirectly: model.session != nil))
        #expect(!HubSettings.offersMove(hub: nil, signedInDirectly: false), "nothing to move when signed in to nothing")
        #expect(await model.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
                == .moved(carriedLidarr: false))
        #expect(!HubSettings.offersMove(hub: model.hubMode, signedInDirectly: model.session != nil))
        #expect(HubCopy.moveRow == "Move to a Magpie server")
        #expect(HubCopy.moveRowDetail == "Keep your settings and downloads, and sign in once for all your music.")
    }

    /// §6, verbatim, and the outcomes the model really returns for them.
    @Test func everyOutcomeHasItsWords() async throws {
        #expect(HubCopy.checking == "Checking it's the same music…")
        #expect(HubCopy.moved == "Moved. Your settings and downloads came with you.")
        #expect(HubCopy.notTheSame(.phone) == "This Magpie server's music doesn't look like the music on this iPhone, so nothing was moved.")
        #expect(HubCopy.notTheSame(.pad) == "This Magpie server's music doesn't look like the music on this iPad, so nothing was moved.")
        #expect(HubCopy.startFresh == "Start fresh with the Magpie server")
        #expect(HubCopy.startFreshDetail == "Your music here stays as it is, for when you sign in directly again.")
        #expect(HubCopy.stayAsIAm == "Stay as I am")
        #expect(HubCopy.couldntCheck == "Magpie couldn't check your music just now. Nothing has changed. Try again in a moment.")
        #expect(HubCopy.moveBusy == "Magpie is bringing in music right now. Try again when it's finished.")
        #expect(HubCopy.moveOffline == "You're offline. Move when you're back online.")
        #expect(HubCopy.signInDirectly == "Sign in directly instead")
        #expect(HubCopy.signInDirectlyDetail == "Magpie uses your earlier sign-ins and keeps your settings and downloads.")
        #expect(HubCopy.forgetEarlier == "Forget earlier sign-ins")
        #expect(HubCopy.forgetEarlierConfirm == "Forget your earlier sign-ins? You'd need to type them again to go back.")
        #expect(HubCopy.earlierSignInsKept(.phone) == "Your earlier sign-ins are still on this iPhone, so you can go back.")
        #expect(HubCopy.signOutAfterMoveConfirm(.phone) == "Sign out of your Magpie server? Magpie forgets this device's sign-in, your earlier sign-ins and the downloads on this iPhone. To keep them, choose Sign in directly instead.")
        #expect(HubMoveNotes(carriedLidarr: false, hadLidarr: true, slskdOff: true, listenBrainzHeld: true).lines
                == [HubCopy.moved, HubCopy.movedWithoutLidarr, HubCopy.slskdOff, HubCopy.listenBrainzHeld])
        // Busy and offline come back from the real move, with nothing sent.
        let rig = HubRig()
        rig.setNavidrome()
        let busy = try await rig.signedInDirectly()
        busy.hub.writeInFlightForTesting = true
        #expect(await busy.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword) == .busy)
        #expect(rig.hub.requests.isEmpty)
        // Plain http to a public address asks first (the form shows its alert).
        let plain = try await HubRig().signedInDirectly()
        let result = await plain.moveToHub(address: URL(string: "http://music.example.org:8080")!, username: "jordan", password: "x")
        #expect(result == .needsConsent(URL(string: "http://music.example.org:8080")!))
    }

    @Test func backRowsOnlyWithEarlierSignIns() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let direct = try await rig.signedInDirectly()
        #expect(!HubSettings.offersBackRows(hub: direct.hubMode, hasEarlierSignIns: direct.hasEarlierSignIns), "not in direct mode")
        #expect(await direct.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
                == .moved(carriedLidarr: false))
        #expect(HubSettings.offersBackRows(hub: direct.hubMode, hasEarlierSignIns: direct.hasEarlierSignIns))
        direct.forgetEarlierSignIns()
        #expect(!HubSettings.offersBackRows(hub: direct.hubMode, hasEarlierSignIns: direct.hasEarlierSignIns), "forgotten: no way back")
        // Signed in to the server from first run: there never were earlier sign-ins.
        let fresh = try await HubRig().signedInToHub()
        #expect(!HubSettings.offersBackRows(hub: fresh.hubMode, hasEarlierSignIns: fresh.hasEarlierSignIns))
    }

    @Test func signInDirectlyInsteadReturnsToDirectRows() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInDirectly()
        #expect(await model.moveToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
                == .moved(carriedLidarr: false))
        #expect(HubSettings.rows(hub: model.hubMode).first == .magpieServer)
        await model.signInDirectlyInstead()
        #expect(model.hubMode == nil)
        #expect(HubSettings.rows(hub: model.hubMode) == SettingsPage.accountsAndServers)
    }
}
