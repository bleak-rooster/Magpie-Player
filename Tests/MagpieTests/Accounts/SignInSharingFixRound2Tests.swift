import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 32 K1 fix round 2 (re-review N1, N2, m1, m2): two devices on one in-memory iCloud Keychain.
@MainActor
@Suite(.serialized) struct SignInSharingFixRound2Tests {
    /// N1: a car launch on a locked phone (protected data unavailable, the Keychain readable after first unlock) on a
    /// device that never shared opens the saved session; the flag is then written as "separate".
    @Test func aLockedPhoneThatNeverSharedStillOpensItsSession() throws {
        let phone = SharingDevice()
        defer { phone.clean() }
        try phone.session.save(endpoint: ServerEndpoint(bases: [SharingDevice.home]),
                               credentials: NavidromeCredentials(username: "jordan", password: "navidrome-pw"))
        phone.defaults.removeObject(forKey: SignInSharing.defaultsKey)
        let model = phone.makeModel(protectedDataAvailable: false)
        model.resumeSavedSession()
        #expect(model.session?.username == "jordan")
        #expect(phone.defaults.object(forKey: SignInSharing.defaultsKey) as? Bool == false)
    }

    /// N1: before first unlock (the Keychain itself locked) the mode stays unknown and nothing is written.
    @Test func beforeFirstUnlockTheModeStaysUnknown() {
        let phone = SharingDevice()
        defer { phone.clean() }
        phone.defaults.removeObject(forKey: SignInSharing.defaultsKey)
        phone.backend.isLocked = true
        #expect(phone.keychain.mode == nil)
        #expect(phone.defaults.object(forKey: SignInSharing.defaultsKey) == nil)
        phone.backend.isLocked = false
        #expect(phone.keychain.mode == .local)
    }

    /// The iPad signed in (shared) with something to lose, then something happens to iCloud.
    private func signedInPad(_ cloud: InMemoryKeychain.Cloud) async throws -> SharingDevice {
        let pad = SharingDevice(cloud: cloud, sharing: true)
        try await pad.makeModel().signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        RecentSearches(defaults: pad.defaults).add("Lullaby")
        return pad
    }

    private func expectNothingWiped(_ pad: SharingDevice, _ why: Comment) {
        pad.backend.failsReads = false
        #expect(pad.session.accountHere()?.username == "jordan", why)
        #expect(RecentSearches(defaults: pad.defaults).items == ["Lullaby"], why)
        #expect(pad.sharing.isOn, why)
    }

    /// N2: an address item without its credentials (half synced) is no evidence: nothing is cleaned up.
    @Test func halfSyncedPairWipesNothing() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let pad = try await signedInPad(cloud)
        defer { pad.clean() }
        try pad.keychain.pinned(to: .shared).remove(SessionStore.credentialsKey)
        pad.makeModel().resumeSavedSession()
        expectNothingWiped(pad, "address without credentials")
    }

    /// N2: credentials whose fingerprint doesn't match the address: nothing is cleaned up.
    @Test func fingerprintMismatchWipesNothing() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let pad = try await signedInPad(cloud)
        defer { pad.clean() }
        try pad.keychain.pinned(to: .shared).set(
            JSONEncoder().encode(ServerEndpoint(bases: [URL(string: "http://music.example:4533")!])),
            for: SessionStore.endpointKey)
        pad.makeModel().resumeSavedSession()
        expectNothingWiped(pad, "fingerprint mismatch")
    }

    /// N2: a Keychain read error other than "locked": nothing is cleaned up.
    @Test func aReadErrorWipesNothing() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let pad = try await signedInPad(cloud)
        defer { pad.clean() }
        let model = pad.makeModel()
        pad.backend.failsReads = true
        model.resumeSavedSession()
        expectNothingWiped(pad, "read error")
    }

    /// m1, m2: the launch clean-up never turns sharing off (not even for a moment a kill could keep) and leaves no
    /// local copy of the ListenBrainz token.
    @Test func cleanUpKeepsSharingOnAndCopiesNoToken() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true)
        let pad = try await signedInPad(cloud)
        defer { phone.clean(); pad.clean() }
        try phone.token.save("test-key-listenbrainz")
        var flips: [Bool] = []
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                              object: pad.defaults, queue: nil) { _ in
            MainActor.assumeIsolated { flips.append(pad.defaults.bool(forKey: SignInSharing.defaultsKey)) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        phone.session.clear()
        pad.makeModel().resumeSavedSession()
        #expect(RecentSearches(defaults: pad.defaults).items.isEmpty, "cleaned up")
        #expect(!flips.contains(false), "sharing never off")
        #expect(!pad.backend.localAccounts.contains(ListenBrainzTokenStore.key))
        #expect(pad.sharing.isOn)
    }
}
