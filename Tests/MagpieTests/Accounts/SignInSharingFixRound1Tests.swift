import AurralKit
import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 32 K1 fix round 1 (task review TR-*, security review KM*/KL*): two devices on one in-memory iCloud Keychain.
@MainActor
@Suite(.serialized) struct SignInSharingFixRound1Tests {
    static let away = URL(string: "http://music.example:4533")!

    private func login(_ token: String, _ username: String = "jordan") -> AurralLogin {
        AurralLogin(token: token, expiresAt: nil, user: AurralUser(id: 1, username: username, role: "user"))
    }

    /// KM3 / TR-I1: a renewed session stays on this device, and a refusal clears the shared password only when it is
    /// still the one refused, so a stale device never undoes a newer password or brings back a signed-out sign-in.
    @Test func renewAndRefusalNeverOverwriteAnotherDevicesPassword() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        try phone.aurral.save(SharingDevice.aurralConnection(token: "phone-token", password: "pw1"))
        let onPad = DiscoverState(store: pad.aurral)
        let account = try #require(onPad.connection?.account)
        #expect(onPad.connection?.password == "pw1")
        try phone.aurral.save(SharingDevice.aurralConnection(token: "phone-token", password: "pw2"))

        onPad.renewed(login("pad-token"), for: account)
        #expect(phone.aurral.load()?.password == "pw2", "a renewal writes only this device's session")
        #expect(pad.aurral.load()?.login?.token == "pad-token")
        onPad.refused(for: account)
        #expect(phone.aurral.load()?.password == "pw2", "pw1 was refused, not pw2")

        // The phone's own refusal of its current password clears it for everyone.
        let onPhone = DiscoverState(store: phone.aurral)
        onPhone.refused(for: account)
        #expect(pad.aurral.load()?.password == nil)

        // Signed out everywhere, then a renewal on the iPad: iCloud stays empty.
        try phone.aurral.save(SharingDevice.aurralConnection(token: "phone-token", password: "pw3"))
        let again = DiscoverState(store: pad.aurral)
        phone.aurral.clear()
        again.renewed(login("pad-token-2"), for: account)
        #expect(!cloud.accounts.contains("aurral.connection"))
    }

    /// KM1: an iCloud item that doesn't decode is never deleted as a round-12 leftover.
    @Test func aJunkSharedAurralItemIsNeverDeleted() throws {
        let pad = SharingDevice(sharing: true)
        defer { pad.clean() }
        try pad.keychain.pinned(to: .shared).set(Data("not json".utf8), for: AurralConnectionStore.key)
        #expect(pad.aurral.removeLegacyKey() == nil)
        #expect(pad.cloud.accounts == [AurralConnectionStore.key])
    }

    /// KM2: an address and credentials written by different sign-ins never pair up: no session, nothing sent.
    @Test func addressAndCredentialsFromDifferentSignInsNeverMix() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        try phone.session.save(endpoint: ServerEndpoint(bases: [SharingDevice.home]),
                               credentials: NavidromeCredentials(username: "jordan", password: "navidrome-pw"))
        #expect(pad.session.load().saved?.credentials.username == "jordan")
        try phone.keychain.pinned(to: .shared).set(JSONEncoder().encode(ServerEndpoint(bases: [Self.away])),
                                                   for: SessionStore.endpointKey)   // half of another sign-in
        #expect(pad.session.load().saved == nil)
        let model = pad.makeModel()
        #expect(model.sharedSignInOffer() == nil)
        model.resumeSavedSession()
        #expect(model.session == nil)
        let asked = pad.transport.requests.filter { $0.url?.port == 4533 }
        #expect(asked.isEmpty)
    }

    /// KM2: a turn-on that fails part-way puts iCloud back as it was.
    @Test func aTurnOnThatFailsPartWayLeavesICloudAsItWas() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        try phone.saveEverySignIn()
        try pad.saveEverySignIn(username: "sam")
        let before = cloud.contents.map { String(decoding: $0, as: UTF8.self) }.sorted()
        pad.backend.failsWrites(synchronizable: true, after: 2)
        #expect(throws: KeychainError.self) { try pad.sharing.turnOn() }
        #expect(!pad.sharing.isOn)
        #expect(cloud.contents.map { String(decoding: $0, as: UTF8.self) }.sorted() == before)
        #expect(phone.session.load().saved?.credentials.username == "jordan")
        #expect(pad.session.load().saved?.credentials.username == "sam")
    }

    /// KM5: "Use sign-ins from your iPhone" signs in first with sharing off; a kill (here: the join failing) after the
    /// sign-in leaves this device signed in on its own, sharing off, iCloud untouched.
    @Test func aKillBetweenSigningInAndJoiningLeavesThisDeviceSeparate() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        try phone.session.save(endpoint: ServerEndpoint(bases: [SharingDevice.home]),
                               credentials: NavidromeCredentials(username: "jordan", password: "navidrome-pw"))
        try pad.token.save("test-key-pad")
        let before = cloud.contents
        pad.backend.failsWrites(synchronizable: true, after: 0)
        let model = pad.makeModel()
        try await model.useSharedSignIns()
        #expect(model.session?.username == "jordan")
        #expect(!pad.sharing.isOn)
        #expect(cloud.contents.count == before.count)
        let relaunch = pad.makeModel()
        relaunch.resumeSavedSession()
        #expect(relaunch.session?.username == "jordan")
        #expect(!relaunch.sharesSignIns)
        #expect(pad.token.load() == "test-key-pad")
    }

    /// KL7: a shared item that doesn't decode isn't "held": the join copies this device's own over it.
    @Test func joinDoesNotTreatJunkAsHeld() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        try phone.session.save(endpoint: ServerEndpoint(bases: [SharingDevice.home]),
                               credentials: NavidromeCredentials(username: "jordan", password: "navidrome-pw"))
        try phone.keychain.pinned(to: .shared).set(Data("junk".utf8), for: LidarrConnectionStore.key)
        try pad.lidarr.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key-pad"))
        try await pad.makeModel().useSharedSignIns()
        #expect(pad.sharing.isOn)
        #expect(phone.lidarr.load()?.apiKey == "test-key-pad")
    }

    /// KM4: a Lidarr disconnected and connected again on another device (same address) starts with Allow changes off
    /// here at the next launch.
    @Test func aLidarrReconnectedElsewhereStartsWithChangesOffHere() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        let connection = LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key-lidarr")
        try phone.lidarr.save(connection)
        let scope = LidarrClient(base: connection.base, apiKey: connection.apiKey, transport: pad.transport).instanceScope
        let gate = try #require(UserDefaults(suiteName: pad.gateSuite))
        _ = pad.makeModel()   // the iPad sees this Lidarr
        gate.set(true, forKey: LidarrWriteGate.enabledKey(scope: scope))   // and allows changes
        #expect(pad.makeModel().changesAllowed, "the same Lidarr: still allowed")
        phone.lidarr.clear()
        try phone.lidarr.save(connection)
        #expect(pad.makeModel().changesAllowed == false)
        #expect(gate.object(forKey: LidarrWriteGate.enabledKey(scope: scope)) == nil)
    }

    /// TR-M2 / KL4: a sharing device whose account was signed out (or replaced) elsewhere cleans up here at launch as a
    /// sign-out here would, and stays sharing.
    @Test func anAccountGoneElsewhereIsCleanedUpHereAtLaunch() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        let first = pad.makeModel()
        try await first.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        try pad.aurral.save(SharingDevice.aurralConnection(token: "pad-token"))
        RecentSearches(defaults: pad.defaults).add("Lullaby")
        #expect(pad.backend.localAccounts.contains(AurralConnectionStore.sessionKey))

        phone.session.clear()   // signed out everywhere on the phone
        phone.aurral.clear()
        let relaunch = pad.makeModel()
        relaunch.resumeSavedSession()
        #expect(relaunch.session == nil)
        #expect(!pad.backend.localAccounts.contains(AurralConnectionStore.sessionKey), "this device's Aurral session went")
        #expect(RecentSearches(defaults: pad.defaults).items.isEmpty)
        #expect(pad.sharing.isOn)

        // Replaced by another account: cleaned up, then the new one opens.
        let second = pad.makeModel()
        try await second.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        RecentSearches(defaults: pad.defaults).add("Sunday")
        try phone.session.save(endpoint: ServerEndpoint(bases: [SharingDevice.home]),
                               credentials: NavidromeCredentials(username: "sam", password: "sam-pw"))
        let third = pad.makeModel()
        third.resumeSavedSession()
        #expect(third.session?.username == "sam")
        #expect(RecentSearches(defaults: pad.defaults).items.isEmpty)
    }

    /// KM6 / TR-M3: Only This iPad keeps the ListenBrainz token here (as a sign-out always has); KL2: then Connect no
    /// longer offers the shared sign-in until sharing is turned on in Settings.
    @Test func onlyThisDeviceKeepsTheTokenAndStopsOffering() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let pad = SharingDevice(cloud: cloud, sharing: true)
        defer { pad.clean() }
        let model = pad.makeModel()
        try await model.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        try pad.token.save("test-key-listenbrainz")
        model.signOutOnlyHere()
        #expect(pad.token.load() == "test-key-listenbrainz")
        #expect(cloud.accounts.contains(ListenBrainzTokenStore.key), "left for the others")
        #expect(model.sharedSignInOffer() == nil, "declined here")
        #expect(model.setSharesSignIns(true) == nil)
        #expect(model.sharedSignInOffer()?.username == "jordan")
    }

    /// KL1: only web addresses with a host, a bounded list, and items of a sane size are read.
    @Test func onlyWebAddressesWithAHostAreRead() throws {
        let pad = SharingDevice(sharing: true)
        defer { pad.clean() }
        let shared = pad.keychain.pinned(to: .shared)
        let creds = NavidromeCredentials(username: "jordan", password: "navidrome-pw")
        for bases in [[URL(string: "file:///etc/hosts")!], [URL(string: "http:///music")!],
                      Array(repeating: SharingDevice.home, count: 20)] {
            try pad.session.save(endpoint: ServerEndpoint(bases: bases), credentials: creds)
            #expect(pad.session.load().saved == nil, "\(bases.first?.absoluteString ?? "")")
        }
        try shared.set(Data(repeating: 0x20, count: 70_000), for: LidarrConnectionStore.key)
        #expect(pad.lidarr.load() == nil)
        try pad.lidarr.save(LidarrConnection(base: URL(string: "file:///tmp")!, apiKey: "test-key"))
        #expect(pad.lidarr.load() == nil)
    }

    /// KL2: the offer names the server's host and a username without control or direction characters.
    @Test func theOfferShowsAPlainHostAndUsername() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        try phone.session.save(endpoint: ServerEndpoint(bases: [URL(string: "https://music.example:4533/navidrome")!]),
                               credentials: NavidromeCredentials(username: "jor\u{202E}dan\u{07}", password: "pw"))
        #expect(pad.makeModel().sharedSignInOffer() == SharedSignInOffer(username: "jordan", host: "music.example"))
    }

    @Test func fixRoundCopy() {
        #expect(SignInSharingCopy.disconnectsOthers == "Your other iPhone or iPad that shares sign-ins will be disconnected too.")
        #expect(SignInSharingCopy.footer(sharing: true).hasSuffix(" Turning this off keeps them in iCloud for your other "
                                                                  + "devices. To remove them, sign out everywhere."))
        #expect(SignInSharingCopy.footer(sharing: false) == SignInSharingCopy.footer)
        #expect(SignInSharingCopy.signedInAs("jordan", host: "music.example") == "Signed in as jordan on music.example")
    }
}
