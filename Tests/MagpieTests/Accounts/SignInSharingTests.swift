import AurralKit
import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Security
import Testing
@testable import Magpie

/// Round 32 K1 (owner, 2026-12-06, Q3): sign-ins kept on each device (default) or shared through iCloud Keychain by the
/// iPhones and iPads that choose it. In-memory keychains only (D436–D442).
@MainActor
@Suite(.serialized) struct SignInSharingTests {
    static let everySignIn = ["aurral.connection", "lidarr.connection", "listenbrainz.token", "navidrome.credentials",
                              "navidrome.endpoint", "slskd.connection"]

    private func text(_ cloud: InMemoryKeychain.Cloud) -> String {
        cloud.contents.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
    }

    @Test func separateIsTheDefault() {
        let device = SharingDevice()
        defer { device.clean() }
        #expect(!device.sharing.isOn)
        #expect(device.keychain.mode == .local)
        #expect(device.makeModel().sharesSignIns == false)
    }

    /// The Aurral session token stays on the device that logged in (D72/D74); only the address, user and password are
    /// shared, so each device signs in for its own session.
    @Test func aurralTokenNeverShared() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        try phone.aurral.save(SharingDevice.aurralConnection(token: "phone-session-token"))
        #expect(cloud.accounts == ["aurral.connection"])
        #expect(!text(cloud).contains("phone-session-token"))
        #expect(text(cloud).contains("aurral-pw"), "the password is shared, so another device can log in itself")
        let kept = try #require(phone.backend.item(service: SharingDevice.service, account: "aurral.login",
                                                   synchronizable: false))
        #expect(kept.accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        #expect(phone.aurral.load()?.login?.token == "phone-session-token", "this device still has its session")
        let onPad = try #require(pad.aurral.load())
        #expect(onPad.password == "aurral-pw")
        #expect(onPad.login == nil, "the iPad logs in for its own session")

        // The iPad's own session stays on the iPad, and never replaces the phone's.
        try pad.aurral.save(SharingDevice.aurralConnection(token: "pad-session-token"))
        #expect(!text(cloud).contains("pad-session-token"))
        #expect(phone.aurral.load()?.login?.token == "phone-session-token")

        // Another account in iCloud never picks up this device's session.
        try pad.aurral.save(SharingDevice.aurralConnection(username: "sam", token: "sam-token"))
        #expect(phone.aurral.load()?.username == "sam")
        #expect(phone.aurral.load()?.login == nil)

        // Turning sharing on moves the sign-in without its token.
        let solo = SharingDevice(cloud: InMemoryKeychain.Cloud())
        defer { solo.clean() }
        try solo.aurral.save(SharingDevice.aurralConnection(token: "solo-token"))
        try solo.sharing.turnOn()
        #expect(solo.cloud.accounts == ["aurral.connection"])
        #expect(!text(solo.cloud).contains("solo-token"))
        #expect(solo.aurral.load()?.login?.token == "solo-token")
        #expect(solo.backend.localAccounts == ["aurral.login"])
    }

    /// A refused password forgets the session too, on every side: nothing comes back from the kept token (Z1 fix I1).
    @Test func aRefusedAurralPasswordLeavesNoSessionBehind() throws {
        for shared in [false, true] {
            let device = SharingDevice(sharing: shared)
            defer { device.clean() }
            try device.aurral.save(SharingDevice.aurralConnection(token: "old-token"))
            var refused = SharingDevice.aurralConnection()
            refused.password = nil
            refused.login = nil
            try device.aurral.save(refused)
            #expect(device.aurral.load()?.login == nil, "shared: \(shared)")
            #expect(device.aurral.load()?.password == nil)
        }
    }

    /// Plain-http consent, Allow changes, the Lidarr and Finds set-up and the ledger never travel: only the sign-ins do,
    /// and another device still asks its own questions.
    @Test func consentAndAllowChangesStayPerDevice() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        let away = URL(string: "http://music.example:4533")!   // plain http outside home: asks first
        try phone.saveEverySignIn()
        try phone.session.save(endpoint: ServerEndpoint(bases: [away]),
                               credentials: NavidromeCredentials(username: "jordan", password: "navidrome-pw"))
        PlainHTTPConsent(defaults: phone.defaults).grant([away])
        let lidarrScope = LidarrClient(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key-lidarr",
                                       transport: phone.transport).instanceScope
        let gate = try #require(UserDefaults(suiteName: phone.gateSuite))
        gate.set(true, forKey: LidarrWriteGate.enabledKey(scope: lidarrScope))
        let before = phone.defaults.dictionaryRepresentation().filter { $0.key != SignInSharing.defaultsKey }

        try phone.sharing.turnOn()
        #expect(cloud.accounts == Self.everySignIn, "the sign-ins and nothing else")
        #expect(!text(cloud).contains("magpie.plainHTTPConsent"))
        let after = phone.defaults.dictionaryRepresentation().filter { $0.key != SignInSharing.defaultsKey }
        #expect(NSDictionary(dictionary: after).isEqual(to: before), "nothing per device moved or changed")
        #expect(gate.bool(forKey: LidarrWriteGate.enabledKey(scope: lidarrScope)))

        // The iPad reads the shared sign-in, but asks its own consent before sending the password, and starts with
        // Allow changes off for the shared Lidarr.
        let model = pad.makeModel()
        model.resumeSavedSession()
        #expect(model.session == nil)
        #expect(model.savedSessionAwaitingConsent?.unencrypted == [away])
        let navidromeAsked = pad.transport.requests.filter { $0.url?.port == 4533 }
        #expect(navidromeAsked.isEmpty, "nothing sent before this device's own yes")
        #expect(model.lidarr?.apiKey == "test-key-lidarr")
        #expect(model.changesAllowed == false)
        #expect(UserDefaults(suiteName: pad.gateSuite)?.object(forKey: LidarrWriteGate.enabledKey(scope: lidarrScope)) == nil)
    }

    /// Sign Out Everywhere removes the shared sign-ins (every sharing device is signed out at its next launch); Only
    /// This iPad turns sharing off here and signs out here, leaving the others signed in.
    @Test func signOutEverywhereVersusOnlyThisDevice() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }

        let first = pad.makeModel()
        try await first.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        #expect(cloud.accounts == ["navidrome.credentials", "navidrome.endpoint"])
        #expect(phone.session.load().saved?.credentials.username == "jordan", "the phone sees the iPad's sign-in")
        first.signOutEverywhere()
        #expect(first.session == nil)
        #expect(cloud.accounts.isEmpty)
        #expect(phone.session.load().saved == nil, "signed out everywhere")
        #expect(first.sharesSignIns, "sharing stays on here")

        let second = pad.makeModel()
        try await second.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        second.signOutOnlyHere()
        #expect(second.session == nil)
        #expect(!second.sharesSignIns)
        #expect(!pad.sharing.isOn)
        #expect(pad.session.load().saved == nil, "signed out here")
        #expect(pad.backend.localAccounts.isEmpty)
        #expect(cloud.accounts == ["navidrome.credentials", "navidrome.endpoint"], "left for the other devices")
        #expect(phone.session.load().saved?.credentials.username == "jordan")
    }

    /// On: every sign-in moves to iCloud Keychain (persist, then the local copies go). Off: copied back, and the shared
    /// ones are left for the other devices. A move that fails part-way changes nothing.
    @Test func turningOnMovesEverySignInAndOffCopiesBack() throws {
        let device = SharingDevice()
        defer { device.clean() }
        try device.saveEverySignIn()

        device.backend.failsWrites(synchronizable: true, after: 2)
        #expect(throws: KeychainError.self) { try device.sharing.turnOn() }
        #expect(!device.sharing.isOn)
        #expect(device.backend.localAccounts.contains("navidrome.credentials"))
        #expect(device.session.load().saved?.credentials.password == "navidrome-pw")
        device.backend.failsWrites(synchronizable: true, after: .max)

        try device.sharing.turnOn()
        #expect(device.sharing.isOn)
        #expect(device.cloud.accounts == Self.everySignIn)
        #expect(device.backend.localAccounts == ["aurral.login"], "only the Aurral session stays local")
        #expect(device.session.load().saved?.credentials.password == "navidrome-pw")
        #expect(device.lidarr.load()?.apiKey == "test-key-lidarr")
        #expect(device.token.load() == "test-key-listenbrainz")
        #expect(device.slskd.load()?.apiKey == "test-key-slskd")
        #expect(device.aurral.load()?.login?.token == "aurral-session-token")

        try device.sharing.turnOff()
        #expect(!device.sharing.isOn)
        #expect(device.cloud.accounts == Self.everySignIn, "left for the other devices")
        #expect(device.backend.localAccounts == (Self.everySignIn + ["aurral.login"]).sorted())
        #expect(device.session.load().saved?.credentials.password == "navidrome-pw")
        #expect(device.aurral.load()?.login?.token == "aurral-session-token")
    }

    /// A kill after the switch was recorded but before the local copies went: the next launch removes only the local
    /// copies iCloud holds unchanged.
    @Test func anUnfinishedMoveIsTidiedOnlyWhereTheCopyIsSafe() throws {
        let device = SharingDevice()
        defer { device.clean() }
        try device.saveEverySignIn()
        try device.keychain.move(SignInSharing.signInKeys, from: .local, to: .shared, removingSource: false,
                                 transform: SignInSharing.shareable)
        try device.keychain.pinned(to: .shared).set(Data("changed elsewhere".utf8), for: "slskd.connection")
        device.defaults.set(true, forKey: SignInSharing.defaultsKey)
        device.sharing.finishUnfinishedMove()
        #expect(device.backend.localAccounts == ["aurral.login", "slskd.connection"])
        #expect(device.session.load().saved?.credentials.password == "navidrome-pw")
        #expect(device.aurral.load()?.login?.token == "aurral-session-token")
    }

    /// The switch on the account page turns sharing on and off for this device only, and says so.
    @Test func theSwitchMovesAndTheModelFollows() throws {
        let device = SharingDevice()
        defer { device.clean() }
        try device.saveEverySignIn()
        let model = device.makeModel()
        #expect(model.setSharesSignIns(true) == nil)
        #expect(model.sharesSignIns)
        #expect(device.cloud.accounts == Self.everySignIn)
        device.backend.isLocked = true
        #expect(model.setSharesSignIns(false) == SignInSharingCopy.couldNotChange)
        #expect(model.sharesSignIns, "unchanged when the move failed")
        device.backend.isLocked = false
        #expect(model.setSharesSignIns(false) == nil)
        #expect(!model.sharesSignIns)
    }

    @Test func copyIsAsPlanned() {
        #expect(SignInSharingCopy.toggle == "Share sign-ins with your other devices")
        #expect(SignInSharingCopy.footer == "Your sign-ins for your music server, Lidarr, Aurral, ListenBrainz and slskd "
                + "are kept in your iCloud Keychain, so your iPhone and iPad can use the same ones. Each device still asks "
                + "before sending a password unencrypted, and still needs its own OK to change your library.")
        #expect(SignInSharingCopy.signOutTitle == "Sign out everywhere?")
        #expect(SignInSharingCopy.signOutMessage(on: .phone)
                == "Your iPhone and iPad share these sign-ins. Songs downloaded to this phone will be removed.")
        #expect(SignInSharingCopy.signOutMessage(on: .pad)
                == "Your iPhone and iPad share these sign-ins. Songs downloaded to this iPad will be removed.")
        #expect(SignInSharingCopy.willShare(on: .pad) == "This iPad will then share its sign-ins with your iPhone too.")
        #expect(SignInSharingCopy.willShare(on: .phone) == "This iPhone will then share its sign-ins with your iPad too.")
        #expect(SignInSharingCopy.signOutEverywhere == "Sign Out Everywhere")
        #expect(SignInSharingCopy.onlyThisDevice(on: .pad) == "Only This iPad")
        #expect(SignInSharingCopy.onlyThisDevice(on: .phone) == "Only This iPhone")
        #expect(SignInSharingCopy.useSignIns(on: .pad) == "Use sign-ins from your iPhone")
        #expect(SignInSharingCopy.useSignIns(on: .phone) == "Use sign-ins from your iPad")
        #expect(SignInSharingCopy.signedInAs("jordan") == "Signed in as jordan")
    }
}
