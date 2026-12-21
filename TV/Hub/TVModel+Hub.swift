import Foundation
import HubKit
import MagpieCore
import NavidromeKit
import Observation
import TVCore
#if canImport(UIKit)
import UIKit
#endif

/// Round 43 I4 (owner, 2026-12-18; plan §5 I4; D675–D681): the Apple TV and a Magpie server.
///
/// - **Signing in** (D-P19): the source picker's Magpie server is a typed sign-in (address, username, password), checked
///   and asked about as the TV's other sign-ins (D460), device kind `tv`. The item is the TV's own Keychain's, beside
///   the direct sign-in, never shared (D-P11).
/// - **Running through it**: the TV's one transport becomes `HubTransport` (inactive until signed in, so a direct
///   sign-in is byte for byte today's); its library (Navidrome, or the Aurral library when the server has no Navidrome)
///   and Aurral Discover are built from the server's account answer; nothing else (PD10 holds: no Lidarr, slskd or
///   ListenBrainz through the server). Covers and streams load by URL with the library-key token; the TV shows no
///   outside pictures (D681).
/// - **Signed out by the server**: back to Welcome with §6's notice, the address and username kept for the form.
/// - **Moving** (owner answer 7, plan §4.9; D678): Settings' "Move to a Magpie server" (and the Welcome sign-in while
///   a direct sign-in is still on the TV) signs in, keeps the device credential in memory, runs the TV's "same library"
///   proof (`TVHubMoveProof`), and only then keeps the item, with the direct account's key carried so the TV's
///   per-account settings and waiting plays stay; a switch in place that never runs Sign out. "Sign in directly
///   instead" goes back with the direct sign-in still on the TV (D-P27, D-P28).
@MainActor @Observable
final class TVHubState {
    /// Signed in to a Magpie server (Magpie server mode); nil signed in directly or signed out.
    fileprivate(set) var saved: TVSavedHub?
    /// The server's services as its account answer last said.
    fileprivate(set) var services: [HubServiceKind: HubServiceState] = [:]
    /// §6's "signed this Apple TV out" line, on Welcome until the next sign-in.
    fileprivate(set) var notice: String?
    /// The address and username to fill the form with (signed out by the server, or awaiting "Send Anyway").
    fileprivate(set) var prefill: TVHubPrefill?
    /// A device sign-in waiting on "Start fresh" or "Stay as I am" (memory only, §4.9 step 2).
    fileprivate(set) var pending: TVHubSignedIn?
    /// The server's account answer offers no library for this user any more: Settings says to set it up there.
    fileprivate(set) var libraryMissing = false
    /// Round 44 T1 (D707): the last account answer couldn't be read (a launch offline, or the server busy).
    fileprivate(set) var accountUnread = false

    init() {}
}

/// Round 43 I4: what the Magpie server form is filled in with: never a password.
struct TVHubPrefill: Equatable {
    var address: String
    var username: String
}

/// Round 43 I4 (D678): how a Magpie server sign-in ended.
enum TVHubOutcome: Equatable {
    /// First run: signed in, nothing to carry.
    case signedIn
    /// The same library: moved, with the TV's settings.
    case moved
    /// Not the same library: "Start fresh with the Magpie server" or "Stay as I am" (the credential waits in memory).
    case notTheSame
    /// The proof couldn't read: nothing kept, the device signed out at the server.
    case couldntCheck
}

extension TVModel {
    /// Signed in to a Magpie server.
    var hubMode: TVSavedHub? { hubState.saved }

    /// The direct sign-in is still on this TV (kept after a move, D-P27), so "Sign in directly instead" can go back.
    var hasEarlierSignIns: Bool { hubState.saved != nil && store.load() != nil }

    /// A Magpie server item whose delete the Keychain refused (R32T01 fix round 1, M5's rule): cleared at the next
    /// launch, and never restored meanwhile.
    static let hubPendingClearKey = "tv.hub.pendingClear"

    /// The device's name on the server's devices list (tvOS gives "Apple TV" unless the owner named it).
    static var hubDeviceName: String {
        #if canImport(UIKit)
        UIDevice.current.name
        #else
        "Apple TV"
        #endif
    }

    /// "Send Anyway" for the Magpie password on these plain-http addresses (the address's list and the Magpie
    /// password's own).
    func allowHubPlainHTTP(_ urls: [URL]) {
        consent.grantHub(urls)
    }

    // MARK: - Signing in

    /// The Magpie server sign-in, from Welcome or Settings' Move. Throws before anything is kept: `TVSignInError` (the
    /// form; `consentRequired` asks first), `HubError` (§6's lines), `TVHubSignInError.libraryNotReady` (signed in, but
    /// no library is ready for this user there: the device is signed out again). With a direct sign-in still on this TV
    /// it is the move: the proof decides what is kept.
    func connectHub(_ form: TVHubForm) async throws -> TVHubOutcome {
        endPendingHub()
        let signedIn = try await TVHubSignIn(transport: transport, rules: .phone(consent: consent),
                                             needsConsent: { [consent] in consent.hubNeedsConsent($0) },
                                             deviceName: Self.hubDeviceName).signIn(form)
        guard hubState.saved == nil else { endHubDevice(signedIn); throw CancellationError() }   // signed in meanwhile
        guard let library = TVHubLibrary.choose(signedIn.account) else {
            endHubDevice(signedIn)
            throw TVHubSignInError.libraryNotReady
        }
        if let direct = directForMove() {
            return await move(signedIn, library: library, direct: direct)
        }
        try keepHub(signedIn.saved(), signedIn)
        switchToHub(signedIn.saved(), account: signedIn.account)
        return .signedIn
    }

    /// "Start fresh with the Magpie server": the item is kept without the direct key; the direct data stays untouched
    /// under its own keys, for a return (D-P23).
    func startFreshWithHub() throws {
        guard let pending = hubState.pending else { return }
        hubState.pending = nil
        try keepHub(pending.saved(), pending)
        switchToHub(pending.saved(), account: pending.account)
    }

    /// "Stay as I am": the device credential is signed out at the server; nothing is kept.
    func stayAsIAm() {
        endPendingHub()
    }

    // MARK: - Moving (owner answer 7, plan §4.9; D678)

    /// The direct sign-in to carry from: the one in use, or one still saved on this TV (signed out by a Magpie server
    /// earlier). Not one whose address waits for "Send Anyway": its password isn't sent for the proof.
    private func directForMove() -> TVSavedSession? {
        let direct = session ?? store.load()
        guard let direct, hubState.saved == nil,
              !direct.endpoint.bases.contains(where: { TVAddressRules.phone(consent: consent).needsConsent($0, direct.source) })
        else { return nil }
        return direct
    }

    private func move(_ signedIn: TVHubSignedIn, library: TVHubLibrary, direct: TVSavedSession) async -> TVHubOutcome {
        let directClient = (session != nil ? client : nil) ?? direct.makeClient(transport: transport)
        let samples = await TVHubMoveProof.samples(direct: directClient)
        let kept = TVAccountScope.scope(direct).flatMap { TVLibraryRoles(defaults: defaults, accountScope: $0).libraries }
        // §4.9 step 3: a transport used only for the proof, reads only; the TV's own stays as it is until the switch.
        let proof = HubTransport(transport, credential: HubCredential(base: signedIn.base, token: signedIn.credential.deviceToken))
        guard let hubSession = signedIn.saved().session() else { endHubDevice(signedIn); return .couldntCheck }
        let verdict = await TVHubMoveProof.check(direct: direct, library: library, samples: samples, savedLibraries: kept,
                                                 hub: hubSession.makeClient(transport: proof))
        guard hubState.saved == nil else { endHubDevice(signedIn); return .couldntCheck }
        switch verdict {
        case .same:
            let carried = TVHubMoveProof.carried(direct: direct, library: library, now: .now)
            do { try keepHub(signedIn.saved(carried: carried), signedIn) } catch { return .couldntCheck }
            switchToHub(signedIn.saved(carried: carried), account: signedIn.account)
            return .moved
        case .notTheSame:
            hubState.pending = signedIn
            return .notTheSame
        case .couldntCheck:
            endHubDevice(signedIn)
            return .couldntCheck
        }
    }

    /// "Sign in directly instead" (D-P27): the device is signed out at the Magpie server, its item forgotten, and the
    /// direct sign-in still on this TV opens as at launch; its keys are the direct ones, so everything is there.
    func signInDirectlyInstead() {
        guard let saved = hubState.saved, let direct = store.load() else { return }
        pauseForSwitch()
        leaveHub(signingOut: saved)
        if !openDirect(direct) { leaveSession() }
    }

    // MARK: - Running through the server

    /// Launch: the kept item, signed in, opens the library at once (its account answer is read again after); signed
    /// out by the server earlier, the form is filled in; a plain-http public address without this TV's yes sends
    /// nothing. False when there is no item (the direct sign-in, if any, opens).
    func restoreHub() -> Bool {
        if defaults.bool(forKey: Self.hubPendingClearKey) {
            if (try? hubStore.clearHub()) != nil { defaults.removeObject(forKey: Self.hubPendingClearKey) }
            return false
        }
        guard let saved = hubStore.loadHub() else { return false }
        let prefill = TVHubPrefill(address: saved.base.absoluteString, username: saved.username)
        guard saved.isSignedIn, let session = saved.session(), !consent.hubNeedsConsent(saved.base) else {
            hubState.prefill = prefill   // the direct sign-ins (and Aurral's) stay as they are, unused (D-P27)
            discover.sessionChanged()
            return true
        }
        hubTransport.setCredential(saved.credential)
        hubState.saved = saved
        apply(session, client: session.makeClient(transport: transport))
        discover.sessionChanged(keepSaved: true)
        Task { await self.refreshHub() }
        return true
    }

    /// The server's account answer again: services appear and go, a new library instance is a new library, and
    /// `signed_out` returns to Welcome. Offline or refused otherwise: what the TV has stands.
    func refreshHub() async {
        guard let saved = hubState.saved, saved.isSignedIn else { return }
        do {
            let account = try await HubClient(base: saved.base, transport: transport).account()
            guard hubState.saved?.deviceToken == saved.deviceToken else { return }
            useAccount(account)
        } catch HubError.signedOut {
            hubSignedOut()
        } catch {
            // Unreachable or busy: the library opened from the kept item; reads say so on their own screens.
            if hubState.saved?.deviceToken == saved.deviceToken { hubState.accountUnread = true }   // Round 44 T1 (D707)
        }
    }

    /// `signed_out` (from `HubTransport` or the account answer): the music stops, the token and library key are
    /// forgotten (the address and username stay for the form), and Welcome shows §6's notice. The direct sign-in, if
    /// still kept, stays (D-P27).
    func hubSignedOut() {
        guard var saved = hubState.saved else { return }
        saved.deviceId = nil; saved.deviceToken = nil; saved.libraryKey = nil; saved.carried = nil
        try? hubStore.saveHub(saved)
        hubTransport.setCredential(nil)
        hubState.saved = nil
        hubState.services = [:]
        hubState.libraryMissing = false
        hubState.accountUnread = false   // Round 44 T1
        hubState.prefill = TVHubPrefill(address: saved.base.absoluteString, username: saved.username)
        hubState.notice = TVHubCopy.signedOut
        aurral.suspend()
        discover.sessionChanged()
        leaveSession()
    }

    /// Sign out (Settings, and "Sign In Again"): in Magpie server mode a full sign-out (D-P10, D-P27): the device is
    /// signed out at the server and its item forgotten; `signOut()` then forgets the direct sign-ins too, as today. A
    /// Keychain that refuses the delete finishes it at the next launch, and nothing comes back meanwhile.
    func leaveHubForSignOut() {
        endPendingHub()
        hubState.notice = nil
        hubState.prefill = nil
        guard hubState.saved != nil || hubStore.loadHub() != nil else { return }
        leaveHub(signingOut: hubState.saved)
    }

    /// A direct typed sign-in the server took: a Magpie server item kept only for the form goes.
    func forgetHubPrefill() {
        guard hubState.saved == nil else { return }
        hubState.prefill = nil
        hubState.notice = nil
        if hubStore.loadHub() != nil, (try? hubStore.clearHub()) == nil { defaults.set(true, forKey: Self.hubPendingClearKey) }
    }

    /// The reinstall clear (security H2): the Magpie server item goes with the direct sign-in.
    func forgetHubForReinstall() {
        try? hubStore.clearHub()
        defaults.removeObject(forKey: Self.hubPendingClearKey)
    }

    // MARK: - Plumbing

    /// Persist before switching (M6's spirit): an item the Keychain won't keep is no sign-in; the device is signed out
    /// at the server again and the error goes to the form.
    private func keepHub(_ saved: TVSavedHub, _ signedIn: TVHubSignedIn) throws {
        do {
            try hubStore.saveHub(saved)
            defaults.removeObject(forKey: Self.hubPendingClearKey)
        } catch {
            endHubDevice(signedIn)
            throw error
        }
    }

    /// The switch in place (§4.9 step 5): the music pauses (the queue stays), the transport sends everything to the
    /// server with the device's bearer, the library opens through it, and Aurral Discover comes from it. Never Sign out:
    /// the direct sign-ins stay, unused (D-P27).
    private func switchToHub(_ saved: TVSavedHub, account: HubMe) {
        guard let session = saved.session() else { return }
        pauseForSwitch()
        aurral.suspend()   // the direct Aurral sign-in stays saved for a return; its session isn't ended
        hubTransport.setCredential(saved.credential)
        hubState.saved = saved
        hubState.notice = nil
        hubState.prefill = nil
        apply(session, client: session.makeClient(transport: transport))
        useAccount(account)
    }

    /// What the account answer says: the services' states, the library (a new source or instance is a new library;
    /// none ready: Settings says to set it up there), and Aurral Discover beside a Navidrome library.
    private func useAccount(_ account: HubMe) {
        guard var saved = hubState.saved else { return }
        hubState.services = account.services.mapValues(\.state)
        hubState.accountUnread = false   // Round 44 T1 (D707)
        if let library = TVHubLibrary.choose(account) {
            hubState.libraryMissing = false
            if library != saved.library {
                let opensAnew = library.source != saved.library?.source || library.instance != saved.library?.instance
                saved.library = library
                try? hubStore.saveHub(saved)
                hubState.saved = saved
                if opensAnew, let session = saved.session() { apply(session, client: session.makeClient(transport: transport)) }
            }
        } else {
            hubState.libraryMissing = true
        }
        let aurralReady = saved.library?.source == .navidrome && account.service(.aurral).state == .ready
        let base = HubPlaceholders.base(.aurral, hub: saved.base)
        if aurralReady, let base, !(aurral.isThroughHub && aurral.base == base) {
            aurral.useHub(base: base, username: saved.username)
            discover.sessionChanged()
        } else if !aurralReady, aurral.isThroughHub || aurral.hasAccount {
            aurral.suspend()
            discover.sessionChanged()
        }
    }

    /// Leaving Magpie server mode (back to a direct sign-in, or signing out): the transport stops adding the bearer
    /// first, so the sign-out request carries only its own; the item is forgotten.
    private func leaveHub(signingOut saved: TVSavedHub?) {
        hubTransport.setCredential(nil)
        if let saved, let token = saved.deviceToken {
            let client = HubClient(base: saved.base, transport: transport, deviceToken: token)
            Task { try? await client.signOut() }   // best effort: the server ends the device either way when asked again
        }
        if (try? hubStore.clearHub()) == nil { defaults.set(true, forKey: Self.hubPendingClearKey) }
        hubState.saved = nil
        hubState.services = [:]
        hubState.libraryMissing = false
        hubState.accountUnread = false   // Round 44 T1
        aurral.suspend()
    }

    /// Signs a device credential out at the server, best effort (a sign-in nothing was kept for).
    private func endHubDevice(_ signedIn: TVHubSignedIn) {
        let client = HubClient(base: signedIn.base, transport: transport, deviceToken: signedIn.credential.deviceToken)
        Task { try? await client.signOut() }
    }

    private func endPendingHub() {
        guard let pending = hubState.pending else { return }
        hubState.pending = nil
        endHubDevice(pending)
    }

    /// §4.9 step 5: pause; the queue stays.
    private func pauseForSwitch() {
        if nowPlaying.player.isPlaying { nowPlaying.player.toggle() }
    }
}
