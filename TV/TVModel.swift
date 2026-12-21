import Foundation
import HubKit
import MagpieCore
import NavidromeKit
import Observation
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the Apple TV app's state (PD9; D458). Small on purpose: no Lidarr, Aurral
/// discovery, downloads or CarPlay (PD10, PD12, PD14). It owns the session and hands it to the three parts later
/// workstreams own, each in its own file: `library` (T2), `nowPlaying` (T3) and `settings` (T4).
@MainActor @Observable
final class TVModel {
    enum Phase: Equatable {
        /// No sign-in saved: the welcome and typed sign-in (plan §5.3).
        case signedOut
        /// A sign-in the server took, now or at an earlier launch.
        case signedIn
    }

    private(set) var phase: Phase = .signedOut
    private(set) var session: TVSavedSession?
    private(set) var client: NavidromeClient?
    /// Round 32 TV security fix round (H2; D459): a saved sign-in whose plain-http "Send Anyway" isn't on this TV: the
    /// sign-in screen is filled in with its address and username (never the password) and nothing is sent.
    private(set) var signInPrefill: TVSignInPrefill?
    /// Round 32 TV security fix round (H2; D459): set in the TV's UserDefaults at the first launch of an install.
    static let installedKey = "magpie.tv.installed"

    let library: TVLibraryModel
    let nowPlaying: TVNowPlayingModel
    let settings: TVSettingsModel
    // Round 33 A1 (owner, 2026-12-08, R4; D514, D515): the Aurral sign-in and Discover (TV/Aurral/).
    let aurral: TVAurral
    let discover: TVDiscoverModel
    // Round 33 A1 end

    let store: TVSessionStoring
    let transport: HTTPTransport
    // Round 43 I4 (owner, 2026-12-18; D675–D681): the Magpie server (TV/Hub/TVModel+Hub.swift). `transport` is this
    // wrapper: inactive (byte for byte today's) until the TV signs in to a Magpie server.
    let hubTransport: HubTransport
    let hubStore: TVHubStoring
    let hubState = TVHubState()
    // Round 43 I4 end
    let consent: PlainHTTPConsent
    /// R32T01 fix round 1 (M5): where a sign-out that couldn't clear the Keychain is remembered (`TVSessionClear`).
    let defaults: UserDefaults
    /// R32T01 fix round 1 (M1): the source of the sign-in waiting for "Send Anyway", so the yes goes to its lists.
    private var consentSource: TVLibrarySource = .navidrome

    // Round 33 P1 begin
    /// Round 33 P1 (owner, 2026-12-08): music just started (Play, Shuffle, a song's Select, a long-press Play or
    /// Shuffle), so Now Playing opens full screen at once (R2; D504). Set only by `TVPlay`; cleared when it is closed.
    /// `TVModel+NowPlayingCover.swift` has the rest.
    var nowPlayingRequested = false
    // Round 33 P1 end

    init(store: TVSessionStoring = TVSessionStore.standard,
         transport: HTTPTransport = URLSessionTransport(),
         defaults: UserDefaults = .standard,
         aurralStore: TVAurralStoring? = nil,   // Round 33 A1: else the sign-in store, when it keeps Aurral's too
         hubStore: TVHubStoring? = nil) {   // Round 43 I4: else the sign-in store, when it keeps the Magpie server's too
        self.store = store
        let hub = HubTransport(transport)   // Round 43 I4 (D677)
        hubTransport = hub
        self.transport = hub
        self.hubStore = hubStore ?? (store as? TVHubStoring) ?? TVMemoryHubStore()
        self.defaults = defaults
        consent = PlainHTTPConsent(defaults: defaults)
        // Round 33 A1 (D514): the TV's own Keychain (beside the music server's sign-in) and the TV's own transport.
        // Round 44 T1 (owner, 2026-12-21; D706): `hub`, the TV's one transport (D521), never the bare `transport` this
        // init was handed: through a Magpie server, Aurral's requests must carry the device's bearer like the library's.
        aurral = TVAurral(store: aurralStore ?? (store as? TVAurralStoring) ?? TVMemoryAurralStore(), transport: hub,
                          consent: consent, defaults: defaults)
        discover = TVDiscoverModel(aurral: aurral, defaults: defaults)
        // Round 33 A1 end
        settings = TVSettingsModel(defaults: defaults)
        library = TVLibraryModel(defaults: defaults)
        nowPlaying = TVNowPlayingModel(quality: settings.streamingQuality, scrobbler: settings.scrobbling,   // Round 32 T4
                                       scrobbleRule: { [settings] in settings.scrobbleRule },
                                       modes: .defaults(defaults))   // Round 42 (D630): Shuffle and Repeat are remembered
        settings.onQualityChange = { [nowPlaying] in nowPlaying.qualityChanged($0) }
        settings.onFindsLibraryChange = { [nowPlaying] in nowPlaying.findsLibraryId = $0 }   // Round 32 T4 (D29, D480)
        discover.playlists = { [weak self] in try await self?.client?.playlists() ?? [] }   // Round 33 A1 (D515)
        // Round 34 D1 (owner, 2026-12-08; D360, proposed D527): the music server's native playlist list, read only, for
        // each playlist's file path; the one place the TV names it (scripts/check-writes.sh). Unreadable: nil.
        discover.filePaths = { [weak self] in
            guard let rows = try? await self?.client?.nativePlaylists() else { return nil }
            var paths: [String: String] = [:]
            for row in rows { if let path = row.path { paths[row.id] = path } }   // D360 M2: only what the list gave
            return paths
        }
        // R34D1 fix round 1 (F2, F7): the user's own plain playlists and kept tiles are told by the music server's owner.
        // Round 43 I4: through a Magpie server, the user's own name on the music server (its account answer's).
        discover.navidromeUsername = { [weak self] in self?.hubState.saved?.library?.username ?? self?.session?.credentials.username }
        aurral.isWanted = { [weak self] in self?.phase == .signedIn && self?.session?.source == .navidrome }   // A1 fix round 1 (S-L3)
        hub.setOnSignedOut { [weak self] _ in Task { @MainActor in self?.hubSignedOut() } }   // Round 43 I4
        restore()
    }

    /// A saved sign-in opens the library at once; reads that fail say so on their own screen (plan §5.11, T2/T4).
    /// R32T01 fix round 1 (M5): a sign-out the Keychain refused is finished first, and nothing is restored then.
    /// Round 32 TV security fix round (H2; D459): UserDefaults goes with the app but the Keychain survives a reinstall.
    /// With no install marker the saved sign-in is cleared first (so a sign-out, even a pending one, never comes back
    /// after a reinstall), then the marker is set. And a saved sign-in to a public plain-http address is restored only
    /// while this TV holds its "Send Anyway" (the phone's rules, per source); otherwise nothing is sent and the
    /// sign-in screen is filled in with the address and username, as the phone's `SavedSessionAwaitingConsent`.
    private func restore() {
        if !defaults.bool(forKey: Self.installedKey) {
            TVSessionClear.clear(store, defaults: defaults)
            aurralRestore(nil)   // Round 33 A1 (D514): the reinstall clear forgets Aurral's sign-in too
            forgetHubForReinstall()   // Round 43 I4: and the Magpie server's
            defaults.set(true, forKey: Self.installedKey)
            return
        }
        // Round 43 I4 (D677): a Magpie server item wins; the direct sign-in beside it stays unused (D-P27).
        if !defaults.bool(forKey: TVSessionClear.pendingKey), restoreHub() { return }
        guard let saved = TVSessionClear.restore(store, defaults: defaults) else { aurralRestore(nil); return }
        _ = openDirect(saved)
    }

    /// A direct sign-in opens: at launch, and Round 43 I4's "Sign in directly instead". False (nothing sent, the form
    /// filled in) for a public plain-http address without this TV's "Send Anyway".
    func openDirect(_ saved: TVSavedSession) -> Bool {
        let rules = TVAddressRules.phone(consent: consent)
        if saved.endpoint.bases.contains(where: { rules.needsConsent($0, saved.source) }) {
            consentSource = saved.source
            signInPrefill = TVSignInPrefill(source: saved.source, address: saved.endpoint.bases[0].absoluteString,
                                            username: saved.credentials.username)
            aurralRestore(nil)   // Round 33 A1: the typed sign-in that follows starts without Aurral
            return false
        }
        apply(saved, client: saved.makeClient(transport: transport))
        aurralRestore(saved)   // Round 33 A1
        return true
    }

    // MARK: - Round 33 A1 (owner, 2026-12-08, R4; D514)

    /// Aurral's sign-in is restored only beside a restored music-server sign-in to Navidrome (an Aurral library isn't on
    /// the TV this round, R4); otherwise it is forgotten without a word to Aurral (the reinstall clear, a pending
    /// sign-out, a sign-in awaiting "Send Anyway"). Discover keeps the saved ids until its first read.
    private func aurralRestore(_ saved: TVSavedSession?) {
        if saved?.source == .navidrome {
            aurral.restore()
            discover.sessionChanged(keepSaved: aurral.hasAccount)
        } else {
            aurral.forget(sendingLogout: false)
            discover.sessionChanged()
        }
    }
    // Round 33 A1 end

    // MARK: - Sign in / out

    /// The typed sign-in (D458): saved only once the server took it. Throws `TVSignInError.consentRequired` for a
    /// public plain-http address the owner hasn't allowed yet; `allowPlainHTTP` then a retry sends it.
    func signIn(_ form: TVSignInForm) async throws {
        consentSource = form.source
        let result = try await TVSignIn(transport: transport, store: store, rules: .phone(consent: consent)).signIn(form)
        TVSessionClear.saved(defaults: defaults)
        forgetHubPrefill()   // Round 43 I4: a Magpie server item kept for its form goes
        aurral.signOut()   // Round 33 A1 (D514): a typed sign-in starts without Aurral (another account's never carries over)
        discover.sessionChanged()   // Round 33 A1
        apply(result.session, client: result.client)
        #if DEBUG
        seedAurralForUITest()   // Round 33 A1: UI tests only (`-MagpieTVUITestAurral`)
        #endif
    }

    /// "Send Anyway": the owner allows these plain-http addresses on this TV (security H2), for the secret the
    /// sign-in that asked would send (R32T01 fix round 1, M1: the Aurral library's yes covers the Aurral password too).
    func allowPlainHTTP(_ urls: [URL]) {
        consent.grant(urls, for: consentSource)
    }

    /// Forgets the sign-in on this TV and stops the music. Round 32 T4 hook: Settings' Sign Out (plan §5.10) calls this.
    /// R32T01 fix round 1 (M5): signed out on screen even when the Keychain refuses the delete; the next launch
    /// finishes it (`TVSessionClear`).
    func signOut() {
        leaveHubForSignOut()   // Round 43 I4 (D-P10, D-P27): a Magpie server's sign-out is a full one
        TVSessionClear.clear(store, defaults: defaults)
        aurral.signOut()   // Round 33 A1 (D514): Aurral goes with the account, as the phone's `forgetDiscover`
        discover.sessionChanged()   // Round 33 A1
        leaveSession()
    }

    /// Round 43 I4: the account leaves the screens and the music stops (Sign out, and signed out by a Magpie server).
    func leaveSession() {
        session = nil
        client = nil
        phase = .signedOut
        library.sessionChanged(client: nil, source: nil)
        nowPlaying.sessionChanged(client: nil)
        settings.sessionChanged(nil, client: nil)   // Round 32 T4 hook: nothing of the account is counted or offered
    }

    func apply(_ saved: TVSavedSession, client: NavidromeClient) {   // Round 43 I4: TVModel+Hub too
        session = saved
        signInPrefill = nil   // H2: the sign-in the server took replaces the one awaiting consent
        self.client = client
        phase = .signedIn
        library.sessionChanged(client: client, source: saved.source)
        nowPlaying.sessionChanged(client: client)
        settings.sessionChanged(saved, client: client, library: library)   // Round 32 T4 hook: libraries, plays, offer, browsing
    }
}

/// Round 32 TV security fix round (H2; D459): what the sign-in screen is filled in with for a saved sign-in awaiting
/// "Send Anyway": never the password.
struct TVSignInPrefill: Equatable {
    var source: TVLibrarySource
    var address: String
    var username: String
}
