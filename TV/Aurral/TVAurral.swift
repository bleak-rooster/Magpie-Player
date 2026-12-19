import AurralKit
import Foundation
import HubKit
import MagpieCore
import Observation
import TVCore

/// Round 33 A1 (owner, 2026-12-08, R4): "the tvOS version should allow for both navidrome and aurral login like on iOS"
/// (D514, D519). The TV's Aurral sign-in, as the phone's Settings › Aurral (`AppModel.connectAurral`): the address is
/// checked by the TV's address rules (the phone's, with the Aurral password's own plain-http consent), Aurral's
/// `/api/health` proves it is Aurral, then `POST /api/auth/login`; only a sign-in Aurral took is saved, in the TV's own
/// Keychain (`TVSessionStore`, key `tv.aurral`), with the password kept so the session can log in again when Aurral
/// ends it (2.10 has no refresh route).
///
/// **The one file the TV makes and calls an `AurralClient` in** (`scripts/check-writes.sh`, D519): only the reads on
/// the allow-list (sign-in and sign-out of the session, `health`, `status`, and Round 34 D1's `bootstrap`: exactly what
/// `TVAurralReadOnlyTransport` lets through, fix round 2). Nothing here downloads, retries, refreshes, creates, edits or
/// deletes. Every request goes through the TV's own transport (`TVModel.transport`: ephemeral, no URL cache, no cookies), as the music server's do,
/// wrapped in that run-time guard.
@MainActor @Observable
final class TVAurral {
    enum State: Equatable {
        case signedOut
        /// A sign-in Aurral took (now or at an earlier launch).
        case signedIn
        /// Aurral ended the session and the saved password no longer works: Settings asks to sign in again; Discover
        /// keeps what it read (as the phone's `needsSignIn`).
        case needsSignIn
    }

    private(set) var state: State = .signedOut
    /// The account signed in (or needing to sign in again): its address and username. Never the password.
    private(set) var base: URL?
    private(set) var username: String?
    /// Aurral's version as `/api/health` last said (nil: not read, or not said).
    private(set) var version: String?
    /// A saved sign-in to a public plain-http address this TV hasn't said yes to (security H2): nothing is sent; the
    /// form is filled in with its address and username.
    private(set) var prefill: (address: String, username: String)?
    /// Bumped at every sign-in and sign-out: a read or a renewal finishing after it changes nothing.
    private(set) var generation = 0

    @ObservationIgnored private var client: AurralClient?
    @ObservationIgnored private let store: TVAurralStoring
    @ObservationIgnored private let transport: HTTPTransport
    @ObservationIgnored private let consent: PlainHTTPConsent
    @ObservationIgnored private let defaults: UserDefaults

    /// R32T01 fix round 1 (M5)'s rule for Aurral: a sign-out the Keychain refused is finished at the next launch, and
    /// nothing is restored while it is pending.
    static let pendingClearKey = "tv.aurral.pendingClear"

    /// Fix round 1 (S-L3): whether a sign-in finishing now still has a music-server account to belong to (set by
    /// `TVModel`: signed in to Navidrome).
    @ObservationIgnored var isWanted: @MainActor () -> Bool = { true }

    init(store: TVAurralStoring, transport: HTTPTransport, consent: PlainHTTPConsent, defaults: UserDefaults) {
        self.store = store
        self.transport = transport
        self.consent = consent
        self.defaults = defaults
    }

    /// Signed in, or signed in once and asked to sign in again: Discover shows (what it last read) and Playlists
    /// leaves Aurral's out.
    var hasAccount: Bool { state != .signedOut }

    // MARK: - Launch

    /// At launch, beside a restored music-server sign-in (`TVModel.restore`): the saved Aurral sign-in, unless its
    /// clear is pending, or its address is public plain http without this TV's yes for the Aurral password (then the
    /// form is filled in and nothing is sent).
    func restore() {
        if defaults.bool(forKey: Self.pendingClearKey) { forget(sendingLogout: false); return }
        guard let saved = store.loadAurral() else { return }
        if TVAddressRules.phone(consent: consent).needsConsent(saved.base, .aurral) {
            prefill = (saved.base.absoluteString, saved.username)
            return
        }
        use(saved)
        if saved.password == nil, saved.login == nil { state = .needsSignIn; return }
        let generation = generation
        Task { await self.readVersion(generation: generation) }
    }

    // MARK: - Sign in / out

    /// Settings › Aurral › Sign In. Throws `TVSignInError` before anything is sent (`consentRequired` for a public
    /// plain-http address: "Send Anyway" then a retry), `AurralError.notFound`/`.decoding` for an address that isn't
    /// Aurral, `.badLogin`, `.rateLimited`, a `URLError`, or `URLError(.timedOut)` past the phone's login deadline.
    func signIn(address: String, username: String, password: String) async throws {
        let (base, name) = try TVAurralForm.check(address: address, username: username, password: password,
                                                  rules: .phone(consent: consent))
        let transport = transport
        let started = generation
        let answer = await Deadline.run(TVSignIn.loginDeadline) { () async throws -> (AurralHealth, AurralLogin) in
            let probe = AurralClient(base: base, session: AurralSession(username: name, password: nil, login: nil),
                                     transport: TVAurralReadOnlyTransport(base: base, inner: transport))
            let health = try await probe.health()
            let login = try await AurralClient.signIn(base: base, username: name, password: password,
                                                      transport: TVAurralReadOnlyTransport(base: base, inner: transport))
            return (health, login)
        }
        let health: AurralHealth, login: AurralLogin
        switch answer {
        case .success(let value): (health, login) = value
        case .failure(let error): throw error is Deadline.Exceeded ? URLError(.timedOut) : error
        }
        let saved = TVSavedAurral(base: base, username: name, password: password, login: login)
        // Fix round 1 (security S-L3): a sign-in that comes back after a sign-out, the music server's account changing
        // or another Aurral sign-in is nobody's now: its session is ended in Aurral and nothing is saved.
        guard started == generation, isWanted() else {
            endSession(makeClient(saved))
            throw CancellationError()
        }
        do {
            try store.saveAurral(saved)
        } catch {
            endSession(makeClient(saved))   // never leave the new session behind (the phone's fix M5)
            throw error
        }
        if let old = client { endSession(old) }
        defaults.removeObject(forKey: Self.pendingClearKey)
        prefill = nil
        use(saved)
        version = health.appVersion
    }

    /// "Send Anyway" for the Aurral password (the address's list and the Aurral password's own, as the phone's
    /// `allowAurralPassword`).
    func allowPlainHTTP(_ urls: [URL]) {
        consent.grant(urls, for: .aurral)
    }

    /// Settings › Aurral › Sign Out, and the music server's sign-out (the phone's `forgetDiscover`): ends the session
    /// in Aurral (sent and forgotten, never a new login for it) and forgets the address, user, session and password on
    /// this TV. Nothing else in Aurral changes. A Keychain that refuses the delete finishes it at the next launch.
    func signOut() {
        forget(sendingLogout: true)
    }

    /// The reinstall clear (security H2) and a pending clear: forgotten without a word to Aurral.
    func forget(sendingLogout: Bool) {
        if sendingLogout, let client { endSession(client) }
        do {
            try store.clearAurral()
            defaults.removeObject(forKey: Self.pendingClearKey)
        } catch {
            defaults.set(true, forKey: Self.pendingClearKey)
        }
        generation += 1
        isThroughHub = false   // Round 43 I4
        client = nil
        state = .signedOut
        base = nil
        username = nil
        version = nil
        prefill = nil
    }

    // MARK: - Round 43 I4 (owner, 2026-12-18; D677): Aurral through a Magpie server

    /// Discover's Aurral is the Magpie server's (its emulated sign-in, plan §4.5): nothing of it is kept on this TV.
    private(set) var isThroughHub = false

    /// Aurral at `<hub>/hub/aurral` with §4.5's placeholders: the Magpie username and `magpie-hub`, which the server
    /// strips for the user's own Aurral sign-in. Same read-only guard as ever; the session is never saved, its renewals
    /// and refusals write nothing (a refusal asks to set it up on the Magpie server, `state` `needsSignIn`).
    func useHub(base: URL, username: String) {
        generation += 1
        isThroughHub = true
        self.base = base
        self.username = username
        version = nil
        prefill = nil
        let generation = generation
        let session = AurralSession(username: username, password: HubPlaceholders.aurralPassword, login: nil,
                                    onRefused: { [weak self] in Task { @MainActor in self?.hubRefused(generation: generation) } })
        client = AurralClient(base: base, session: session, transport: TVAurralReadOnlyTransport(base: base, inner: transport))
        state = .signedIn
        Task { await self.readVersion(generation: generation) }
    }

    /// Leaves Aurral without a word to it and without touching what is kept (a move to or from a Magpie server, or
    /// being signed out by one): the direct sign-in stays saved for a return (D-P27).
    func suspend() {
        generation += 1
        isThroughHub = false
        client = nil
        state = .signedOut
        base = nil
        username = nil
        version = nil
        prefill = nil
    }

    private func hubRefused(generation: Int) {
        guard generation == self.generation, isThroughHub else { return }
        state = .needsSignIn
    }
    // Round 43 I4 end

    // MARK: - Reads (the allow-list)

    /// Aurral's flows and playlists (`GET /api/playlists/status`), scoped to the signed-in user (another user's are
    /// `othersPlaylists`). Throws `AurralError.signInNeeded` when there is no session to ask with.
    func status() async throws -> AurralStatus {
        guard let client, state == .signedIn else { throw AurralError.signInNeeded }
        let generation = generation
        do {
            return try await client.status()
        } catch AurralError.signInNeeded {
            if generation == self.generation { state = .needsSignIn }
            throw AurralError.signInNeeded
        }
    }

    /// Round 34 D1 (owner, 2026-12-08; proposed D527): Aurral's `GET /api/health/bootstrap`, a read: the contract (Aurral 3
    /// or 2.13) and the signed-in user (an admin is shown every user's items), so Discover reads Aurral 3's file paths as
    /// the phone does (D361). A failure is no evidence (the caller's rule); a refused session asks to sign in again.
    func bootstrap() async throws -> AurralBootstrap {
        guard let client, state == .signedIn else { throw AurralError.signInNeeded }
        let generation = generation
        do {
            // Fix round 1 (F4, security M1): read only; the session's spelling of renamed routes is never changed by it.
            return try await client.bootstrap(notingContract: false)
        } catch AurralError.signInNeeded {
            if generation == self.generation { state = .needsSignIn }
            throw AurralError.signInNeeded
        }
    }

    /// Settings › Aurral's version line, read again when the page opens.
    func readVersion() async { await readVersion(generation: generation) }

    private func readVersion(generation: Int) async {
        guard let client else { return }
        let health = try? await client.health()
        guard generation == self.generation, let health else { return }
        version = health.appVersion
    }

    // MARK: - Plumbing

    private func use(_ saved: TVSavedAurral) {
        generation += 1
        isThroughHub = false   // Round 43 I4
        base = saved.base
        username = saved.login?.user.username ?? saved.username
        client = makeClient(saved)
        state = .signedIn
    }

    /// A client on the TV's transport. Each new login Aurral hands out replaces the saved one; a password Aurral
    /// refuses is forgotten (with the session), and Settings asks to sign in again (the phone's Z1 fix I1).
    private func makeClient(_ saved: TVSavedAurral) -> AurralClient {
        let generation = generation
        let session = AurralSession(
            username: saved.username, password: saved.password, login: saved.login,
            onLogin: { [weak self] login in Task { @MainActor in self?.renewed(login, generation: generation) } },
            onRefused: { [weak self] in Task { @MainActor in self?.refused(generation: generation) } })
        return AurralClient(base: saved.base, session: session,
                            transport: TVAurralReadOnlyTransport(base: saved.base, inner: transport))
    }

    private func renewed(_ login: AurralLogin, generation: Int) {
        guard generation == self.generation, !isThroughHub, var saved = store.loadAurral() else { return }
        saved.login = login
        try? store.saveAurral(saved)
    }

    private func refused(generation: Int) {
        guard generation == self.generation, !isThroughHub, var saved = store.loadAurral() else { return }
        saved.password = nil
        saved.login = nil
        try? store.saveAurral(saved)
        state = .needsSignIn
    }

    /// `POST /api/auth/logout`, sent and forgotten.
    private func endSession(_ client: AurralClient) {
        Task { _ = try? await client.logout() }
    }
}
