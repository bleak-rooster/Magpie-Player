import Foundation
import HubKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 1, §6; D658, D662): signing in to a Magpie server from "Where's your
/// music?".
@MainActor @Suite(.serialized) struct HubSignInTests {
    @Test func firstRunOffersMagpieServer() {
        #expect(FirstRunSource.allCases.contains(.hub))
        #expect(FirstRunSource.hub.title == "Magpie server")
        #expect(FirstRunSource.hub.detail == "Sign in once and your music is ready.")
        #expect([HubCopy.symbol, HubCopy.fallbackSymbol].contains(FirstRunSource.hub.symbol))
        #expect(HubCopy.heading == "Sign in to your Magpie server")
        #expect(HubCopy.footer == "Your Magpie server keeps the sign-ins for your music, so you don't enter them here.")
        #expect(HubCopy.addressPlaceholder == "https://music.example")
    }

    /// `info()` proves the address before the password goes; a web player without accounts gets no password.
    @Test func passwordSentOnlyAfterInfo() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        rig.hub.setState("off")
        let model = rig.makeModel()
        await #expect(throws: HubError.hubOff) {
            try await model.signInToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
        }
        #expect(rig.hub.requests.map { $0.url?.path() } == ["/hub/api/info"])
        #expect(rig.hub.requests.allSatisfy { $0.httpBody == nil })
        #expect(HubCopy.message(for: HubError.hubOff) == "This Magpie doesn't have accounts turned on. Whoever runs it can turn them on.")
        // Ready: info first, then the device sign-in.
        rig.hub.setState("ready")
        try await model.signInToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
        let paths = rig.hub.requests.map { $0.url?.path() ?? "" }
        let firstSignIn = try #require(paths.firstIndex(of: "/hub/api/devices"))
        #expect(paths[..<firstSignIn].contains("/hub/api/info"))
        #expect(model.hubMode != nil)
    }

    @Test func plainHttpPublicAsksFirst() async throws {
        let hub = StubHub(base: URL(string: "http://music.example")!)
        let rig = HubRig(hub: hub)
        rig.setNavidrome()
        let model = rig.makeModel()
        model.atsAllowsArbitraryLoads = true
        do {
            try await model.signInToHub(address: hub.base, username: "jordan", password: StubHub.defaultPassword)
            Issue.record("signed in over plain http without the owner's yes")
        } catch let consent as PlainHTTPConsentRequired {
            #expect(consent.urls == [hub.base])
        }
        #expect(hub.requests.isEmpty)   // nothing sent
        model.allowHubPassword(hub.base)
        #expect(model.hubPasswordConsent.allows(hub.base))
        // Another secret's yes is not this one's (D74).
        #expect(!PlainHTTPConsent(defaults: rig.defaults, key: "magpie.plainHTTPConsent.aurralPassword").allows(hub.base))
        try await model.signInToHub(address: hub.base, username: "jordan", password: StubHub.defaultPassword)
        #expect(model.hubMode != nil)
    }

    @Test func wrongSignInSaysSo() async throws {
        let rig = HubRig()
        let model = rig.makeModel()
        await #expect(throws: HubError.wrongSignIn) {
            try await model.signInToHub(address: HubRig.hubBase, username: "jordan", password: "not-the-password")
        }
        #expect(HubCopy.message(for: HubError.wrongSignIn) == "That username and password didn't work.")
        #expect(HubCopy.message(for: HubError.busy(retryAfter: 60)) == "Too many tries. Wait a minute, then try again.")
        #expect(rig.hubStore.load() == .none)
        #expect(model.hubMode == nil)
    }

    @Test func setupNeededSaysSo() async throws {
        let rig = HubRig()
        rig.hub.setState("setup")
        let model = rig.makeModel()
        await #expect(throws: HubError.setupNeeded) {
            try await model.signInToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
        }
        #expect(HubCopy.message(for: HubError.setupNeeded)
                == "This Magpie server has no accounts yet. Open it in a browser to create the first one.")
        #expect(HubCopy.message(for: HubError.newerServer) == "This Magpie server is newer than this app. Update Magpie, then sign in.")
        #expect(HubCopy.message(for: HubError.unavailable)
                == "Magpie's server can't open its accounts right now. Whoever runs it can check its data folder.")
        #expect(HubCopy.message(for: HubError.notMagpie) == "That address isn't a Magpie server. Check it and try again.")
    }

    @Test func temporaryPasswordOpensTheServerPage() async throws {
        let rig = HubRig()
        rig.hub.setMustChangePassword(true)
        let model = rig.makeModel()
        do {
            try await model.signInToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
            Issue.record("signed in with a temporary password")
        } catch {
            #expect(HubCopy.offersOpenServer(for: error))
            #expect(HubCopy.message(for: error) == "Choose a new password on your Magpie server first, then sign in here.")
        }
        #expect(HubCopy.openServer == "Open Magpie server")
    }

    @Test func misdirectedSaysSo() async throws {
        let misdirected = MockTransport()
        misdirected.stub(pathSuffix: "/hub/api/info", status: 421, headers: ["X-Magpie-Refusal": "1"])
        let rig = HubRig()
        let model = AppModel(store: rig.sessionStore, lidarrStore: rig.lidarrStore, tokenStore: rig.tokenStore,
                             aurralStore: rig.aurralStore, matchIndexDirectory: nil, dataDirectory: rig.data,
                             transport: misdirected, probeTransport: misdirected, engine: FakeEngine(), previewTransport: misdirected,
                             defaults: rig.defaults, systemNowPlaying: false, notifications: false, hubStore: rig.hubStore)
        await #expect(throws: HubError.misdirected) {
            try await model.signInToHub(address: HubRig.hubBase, username: "jordan", password: StubHub.defaultPassword)
        }
        #expect(misdirected.requests.allSatisfy { $0.httpBody == nil })
        #expect(HubCopy.message(for: HubError.misdirected)
                == "This Magpie server doesn't answer to that address. Whoever runs it can add it.")
    }
}

/// Round 43 I2 (D659, D-P11): the Magpie server sign-in, one Keychain item on this device only.
@MainActor @Suite(.serialized) struct HubConnectionStoreTests {
    static let credential = HubDeviceCredential(deviceId: "d_0f3a9c1e7b2d4a60",
                                                deviceToken: "mgpd_" + String(repeating: "a", count: 43),
                                                libraryKey: "mgpl_" + String(repeating: "b", count: 43))

    @Test func thisDeviceOnly() throws {
        #expect(HubConnectionStore.standard.keychain.mode == .local)
        #expect(!SignInSharing.signInKeys.contains(HubConnectionStore.key))
        // Even where this device shares its sign-ins, the item stays here.
        let sharing = KeychainStore(service: "com.bleak-rooster.magpie.tests.hub.\(UUID().uuidString)", mode: .shared)
        #expect(HubConnectionStore(keychain: sharing.pinned(to: .local)).keychain.mode == .local)
        #expect(HubCopy.sharingLine == "Each device signs in to your Magpie server itself.")
    }

    @Test func boundedDecode() throws {
        let good = HubConnection(base: HubRig.hubBase, username: "jordan", credential: Self.credential)
        let data = try JSONEncoder().encode(good)
        #expect(HubConnection.decode(data) == good)
        #expect(String(describing: good).contains("mgpd_") == false)
        // Too big, a token out of shape, half a credential, a base with user info: never used.
        #expect(HubConnection.decode(Data(count: HubConnection.maxBytes + 1)) == nil)
        var odd = good
        odd.deviceToken = "mgpd_short"
        #expect(HubConnection.decode(try JSONEncoder().encode(odd)) == nil)
        odd = good
        odd.libraryKey = nil
        #expect(HubConnection.decode(try JSONEncoder().encode(odd)) == nil)
        odd = good
        odd.base = URL(string: "https://jordan:pw@music.example")!
        #expect(HubConnection.decode(try JSONEncoder().encode(odd)) == nil)
        odd = good
        odd.username = String(repeating: "j", count: 300)
        #expect(HubConnection.decode(try JSONEncoder().encode(odd)) == nil)
        #expect(HubConnection.decode(Data("not json".utf8)) == nil)
        // Signed out: address and username, no credential.
        #expect(HubConnection.decode(try JSONEncoder().encode(good.signedOut))?.credential == nil)
    }

    @Test func clearedBySignOut() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        let model = try await rig.signedInToHub()
        #expect(rig.hubStore.load().connection != nil)
        await model.signOutOfHub()
        #expect(rig.hubStore.load() == .none)
        #expect(model.hubMode == nil)
        #expect(model.session == nil)
        // The device signed out at the server too.
        #expect(rig.hub.requests.contains { $0.httpMethod == "DELETE" && $0.url?.path() == "/hub/api/devices/current" })
    }
}
