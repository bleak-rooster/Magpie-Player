import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 32 K1 (owner, 2026-12-06, Q3): Connect on a device that shares sign-ins, with sign-ins already in iCloud
/// Keychain: "Use sign-ins from your iPhone" checks the server answers (no password sent) before signing in (D440).
@MainActor
@Suite(.serialized) struct ConnectSharingTests {
    /// The phone signed in and shared; the iPad, sharing on, is at Connect.
    private func phoneShared(_ cloud: InMemoryKeychain.Cloud) throws -> SharingDevice {
        let phone = SharingDevice(cloud: cloud, sharing: true)
        try phone.saveEverySignIn()
        return phone
    }

    @Test func useSignInsFromYourIPhoneProbesFirst() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = try phoneShared(cloud), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        let model = pad.makeModel()
        #expect(model.sharedSignInOffer() == SharedSignInOffer(username: "jordan", host: "192.168.1.2"))

        // The server doesn't answer the check: nothing with the password is sent, and nothing is signed in or lost.
        pad.serverUp.isUp = false
        await #expect(throws: SignInError.self) { try await model.useSharedSignIns() }
        #expect(model.session == nil)
        let paths = pad.transport.requests.map { $0.url?.path ?? "" }
        #expect(paths == ["/rest/ping"])
        #expect(cloud.accounts.contains("navidrome.credentials"), "the shared sign-in stays")

        pad.serverUp.isUp = true
        let asked = pad.transport.requests.count
        try await model.useSharedSignIns()
        let after = Array(pad.transport.requests.dropFirst(asked))
        let first = try #require(after.first?.url)
        #expect(first.path == "/rest/ping", "the check comes first")
        let query = URLComponents(url: first, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
        #expect(!query.contains("p") && !query.contains("t") && !query.contains("u"), "the check carries no sign-in")
        let loggedIn = after.contains { $0.url?.path == "/auth/login" }
        #expect(loggedIn)
        #expect(model.session?.username == "jordan")
        #expect(model.lidarr?.apiKey == "test-key-lidarr", "the shared Lidarr comes along")
        #expect(model.slskd?.apiKey == "test-key-slskd")
        #expect(model.discover.connection?.username == "jordan")
        #expect(model.discover.connection?.login == nil, "the iPad logs in to Aurral for its own session")
        #expect(model.sharedSignInOffer() == nil, "signed in: no offer")
    }

    /// A plain-http address outside home still needs this device's own yes: nothing is sent before it.
    @Test func useSignInsAsksThisDevicesConsent() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = try phoneShared(cloud), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        let away = URL(string: "http://music.example:4533")!
        try phone.session.save(endpoint: ServerEndpoint(bases: [away]),
                               credentials: NavidromeCredentials(username: "jordan", password: "navidrome-pw"))
        let model = pad.makeModel()
        await #expect(throws: PlainHTTPConsentRequired(urls: [away])) { try await model.useSharedSignIns() }
        let navidromeAsked = pad.transport.requests.filter { $0.url?.port == 4533 }
        #expect(navidromeAsked.isEmpty)
    }

    /// Ruling c1: a new iPad (sharing off here) is offered the shared sign-in; nothing is offered with nothing shared.
    @Test func offerShownWithSharingOffWhenSomethingIsShared() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = try phoneShared(cloud)
        let fresh = SharingDevice(cloud: cloud), empty = SharingDevice(sharing: true), emptyOff = SharingDevice()
        defer { phone.clean(); fresh.clean(); empty.clean(); emptyOff.clean() }
        #expect(fresh.makeModel().sharedSignInOffer() == SharedSignInOffer(username: "jordan", host: "192.168.1.2"))
        #expect(!fresh.sharing.isOn, "reading the offer turns nothing on")
        #expect(fresh.backend.localAccounts.isEmpty, "and writes nothing")
        #expect(empty.makeModel().sharedSignInOffer() == nil, "nothing in iCloud Keychain")
        #expect(emptyOff.makeModel().sharedSignInOffer() == nil)
    }

    /// Ruling c1: tapping it on a device that doesn't share yet turns sharing on here, then signs in.
    @Test func tapTurnsSharingOnAndSignsIn() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = try phoneShared(cloud), pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        let model = pad.makeModel()
        try await model.useSharedSignIns()
        #expect(pad.sharing.isOn)
        #expect(model.sharesSignIns)
        #expect(model.session?.username == "jordan")
        #expect(model.lidarr?.apiKey == "test-key-lidarr")
        #expect(phone.lidarr.load()?.apiKey == "test-key-lidarr", "the phone's shared sign-ins are untouched")
    }

    /// Ruling c1: a failed sign-in turns sharing back off here and leaves nothing behind: this device's own items are
    /// as they were, and iCloud holds only what it held.
    @Test func failureLeavesSharingOff() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        try phone.session.save(endpoint: ServerEndpoint(bases: [SharingDevice.home]),
                               credentials: NavidromeCredentials(username: "jordan", password: "navidrome-pw"))
        try pad.token.save("test-key-pad-listenbrainz")   // kept here across a sign-out, as today
        let before = cloud.accounts
        let model = pad.makeModel()
        pad.serverUp.isUp = false
        await #expect(throws: SignInError.self) { try await model.useSharedSignIns() }
        #expect(!pad.sharing.isOn)
        #expect(!model.sharesSignIns)
        #expect(model.session == nil)
        #expect(cloud.accounts == before, "nothing added to iCloud")
        #expect(pad.backend.localAccounts == ["listenbrainz.token"])
        #expect(pad.token.load() == "test-key-pad-listenbrainz")
    }
}
