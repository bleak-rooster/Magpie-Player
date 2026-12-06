import Foundation
import MagpieCore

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

    /// D437: a move a kill interrupted is tidied (launch).
    func finishSignInSharingMove() {
        signInSharing.finishUnfinishedMove()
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

    /// "Sign Out Everywhere": today's sign-out, on the shared sign-ins (every sharing device finds itself signed out at
    /// its next launch). This device keeps sharing.
    func signOutEverywhere() {
        signOut()
    }

    /// "Only This iPhone/iPad": this device stops sharing first, so the sign-out clears only what is on it; the shared
    /// sign-ins stay for the other devices.
    func signOutOnlyHere() {
        signInSharing.stopSharingHere()
        sharesSignIns = false
        signOut()
    }

    /// Connect's offer: nothing is signed in here and iCloud Keychain holds a music server sign-in, whether or not this
    /// device shares yet (ruling c1: a new iPad; reading writes nothing). Reads the Keychain: ask once per appearance.
    func sharedSignInOffer() -> SharedSignInOffer? {
        guard session == nil, let saved = signInSharing.sharedSession() else { return nil }
        return SharedSignInOffer(username: saved.credentials.username)
    }

    /// D440: signs in with the shared sign-in exactly as the form would: this device's consent first (nothing sent to a
    /// plain-http public address without it), then the bare `/rest/ping` check (no password) on each address, then the
    /// login. Then the other shared sign-ins (Lidarr, slskd, Aurral) are read in; this device's Allow changes and set-up
    /// stay its own.
    ///
    /// Ruling c1: on a device that doesn't share yet, sharing is turned on here first (`SignInSharing.join`); if the
    /// sign-in then fails (unreachable, refused, or waiting for this device's consent), it goes back off and nothing is
    /// left behind (`undo`).
    func useSharedSignIns() async throws {
        guard let saved = signInSharing.sharedSession() else { throw SignInError.noAddress }
        let joined = try signInSharing.join()
        sharesSignIns = signInSharing.isOn
        do {
            try await signIn(urls: saved.endpoint.bases, username: saved.credentials.username,
                             password: saved.credentials.password)
        } catch {
            if let joined {
                signInSharing.undo(joined)
                sharesSignIns = signInSharing.isOn
            }
            throw error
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
