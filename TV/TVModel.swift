import Foundation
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

    let store: TVSessionStoring
    let transport: HTTPTransport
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
         defaults: UserDefaults = .standard) {
        self.store = store
        self.transport = transport
        self.defaults = defaults
        consent = PlainHTTPConsent(defaults: defaults)
        settings = TVSettingsModel(defaults: defaults)
        library = TVLibraryModel(defaults: defaults)
        nowPlaying = TVNowPlayingModel(quality: settings.streamingQuality, scrobbler: settings.scrobbling,   // Round 32 T4
                                       scrobbleRule: { [settings] in settings.scrobbleRule })
        settings.onQualityChange = { [nowPlaying] in nowPlaying.qualityChanged($0) }
        settings.onFindsLibraryChange = { [nowPlaying] in nowPlaying.findsLibraryId = $0 }   // Round 32 T4 (D29, D480)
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
            defaults.set(true, forKey: Self.installedKey)
            return
        }
        guard let saved = TVSessionClear.restore(store, defaults: defaults) else { return }
        let rules = TVAddressRules.phone(consent: consent)
        if saved.endpoint.bases.contains(where: { rules.needsConsent($0, saved.source) }) {
            consentSource = saved.source
            signInPrefill = TVSignInPrefill(source: saved.source, address: saved.endpoint.bases[0].absoluteString,
                                            username: saved.credentials.username)
            return
        }
        apply(saved, client: saved.makeClient(transport: transport))
    }

    // MARK: - Sign in / out

    /// The typed sign-in (D458): saved only once the server took it. Throws `TVSignInError.consentRequired` for a
    /// public plain-http address the owner hasn't allowed yet; `allowPlainHTTP` then a retry sends it.
    func signIn(_ form: TVSignInForm) async throws {
        consentSource = form.source
        let result = try await TVSignIn(transport: transport, store: store, rules: .phone(consent: consent)).signIn(form)
        TVSessionClear.saved(defaults: defaults)
        apply(result.session, client: result.client)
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
        TVSessionClear.clear(store, defaults: defaults)
        session = nil
        client = nil
        phase = .signedOut
        library.sessionChanged(client: nil, source: nil)
        nowPlaying.sessionChanged(client: nil)
        settings.sessionChanged(nil, client: nil)   // Round 32 T4 hook: nothing of the account is counted or offered
    }

    private func apply(_ saved: TVSavedSession, client: NavidromeClient) {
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
