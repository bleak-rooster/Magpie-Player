import Foundation
import MagpieCore
import NavidromeKit

/// Round 32 K1 (owner, 2026-12-06, Q3): the account page's "Share sign-ins with your other devices", its sign-out
/// choice, and Connect's "Use sign-ins from your iPhone" (SignInSharing.swift; D436–D442).
extension AppModel {
    /// Uses `sharing` (tests: a device on an in-memory Keychain) and shows its choice.
    func useSignInSharing(_ sharing: SignInSharing) {
        signInSharing = sharing
        sharesSignIns = sharing.isOn
    }

    /// The switch reads the flag again (a launch before first unlock read the settings as empty).
    func refreshSharesSignIns() {
        let on = signInSharing.isOn
        if on != sharesSignIns { sharesSignIns = on }
    }

    /// D437: a move a kill interrupted is tidied (launch only; a locked launch tries again at the next).
    func finishSignInSharingMove() {
        signInSharing.finishUnfinishedMove()
    }

    /// Fix round 1 (KL5): whether the settings (and so the sharing flag) can be read now.
    func noteSignInSharingProtectedData(_ available: Bool) {
        SignInSharing.setProtectedDataAvailable(available, for: appDefaults)
        SignInSharing.setProtectedDataAvailable(available, for: signInSharing.defaults)
        if available { refreshSharesSignIns() }
    }

    /// The switch: moves this device's sign-ins to iCloud Keychain or back. Nil when done; otherwise what to say (the
    /// choice is unchanged). Turning it on also picks up a sign-in iCloud holds that this device didn't have.
    func setSharesSignIns(_ on: Bool) -> String? {
        do {
            if on { try signInSharing.turnOn() } else { try signInSharing.turnOff() }
        } catch {
            let what = (error as? KeychainError).map { "OSStatus \($0.status)" } ?? Log.category(of: error)
            Log.logger("session").error("sign-in sharing unchanged: \(what, privacy: .public)")
            sharesSignIns = signInSharing.isOn
            return SignInSharingCopy.couldNotChange
        }
        sharesSignIns = signInSharing.isOn
        if on { adoptSharedSignIns() }
        return nil
    }

    /// "Sign Out Everywhere": today's sign-out, on the shared sign-ins (they leave iCloud Keychain; each other sharing
    /// device signs itself out at its next launch, `reconcileSharedAccount`). This device keeps sharing.
    func signOutEverywhere() {
        signOut()
    }

    /// "Only This iPhone/iPad": this device stops sharing first (keeping the ListenBrainz token here, fix round 1 KM6),
    /// so the sign-out clears only what is on it; the shared sign-ins stay for the other devices.
    func signOutOnlyHere() {
        signInSharing.stopSharingHere()
        sharesSignIns = false
        hasListenBrainzToken = tokenStore.load() != nil
        signOut()
    }

    /// Connect's offer: nothing is signed in here and iCloud Keychain holds a music server sign-in, whether or not this
    /// device shares yet (ruling c1: a new iPad; reading writes nothing), unless "Only This" was chosen here since
    /// sharing was last turned on (fix round 1, KL2). Reads the Keychain: ask once per appearance.
    func sharedSignInOffer() -> SharedSignInOffer? {
        guard session == nil, !signInSharing.declinedHere, let saved = signInSharing.sharedSession() else { return nil }
        return SharedSignInOffer(saved)
    }

    /// D440: signs in with the shared sign-in exactly as the form would: this device's consent first (nothing sent to a
    /// plain-http public address without it), then the bare `/rest/ping` check (no password) on each address, then the
    /// login. Then the other shared sign-ins (Lidarr, slskd, Aurral) are read in; this device's Allow changes and set-up
    /// stay its own.
    ///
    /// Ruling c1, reworked in fix round 1 (KM5): on a device that doesn't share yet, the sign-in runs first with sharing
    /// still off (the values held in memory, saved here as any sign-in is); only once it succeeded does this device join
    /// (`SignInSharing.join`). A failed sign-in changes nothing; a failed join leaves it signed in on its own.
    func useSharedSignIns() async throws {
        guard let saved = signInSharing.sharedSession() else { throw SignInError.noAddress }
        try await signIn(urls: saved.endpoint.bases, username: saved.credentials.username,
                         password: saved.credentials.password)
        if !signInSharing.isOn {
            do { try signInSharing.join() } catch {
                let what = (error as? KeychainError).map { "OSStatus \($0.status)" } ?? Log.category(of: error)
                Log.logger("session").error("signed in here; sharing not turned on: \(what, privacy: .public)")
            }
            sharesSignIns = signInSharing.isOn
        }
        adoptSharedSignIns()
    }

    /// The shared Lidarr, slskd, ListenBrainz and Aurral sign-ins, read in where this device has none yet.
    func adoptSharedSignIns() {
        if reloadKeychainItems() { rebuildRunner() }
        if discover.connection == nil, let connection = discover.store.load() {
            discover.use(connection)
            discover.needsSignIn = connection.password == nil && connection.login == nil
        }
    }
}
