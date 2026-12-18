import AurralKit
import CryptoKit
import Foundation
import MagpieCore
import NavidromeKit
import Observation

/// Round 29 E1 (owner, 2026-11-23, item 1; Q1, Q8): where the library plays from.
enum LibrarySource: String, Codable, Sendable, CaseIterable {
    /// Navidrome (with Aurral): today's setup.
    case navidrome
    /// Aurral only: Aurral 3's `/rest` is the library (D's Aurral flavour); Navidrome may stay signed in, used only by
    /// E3's favourite mirror (D380).
    case aurralOnly
}

/// Whether one of the two choices can be picked now, and if not, why (D376: shown, never dead).
enum LibraryChoiceAvailability: Equatable, Sendable {
    case selectable
    /// Aurral older than 3 (or not read yet): "Playing your library from Aurral needs Aurral 3 or later."
    case needsAurral3
    /// No Navidrome account: "Connect Navidrome to choose this." with Connect Navidrome.
    case needsNavidromeAccount
    /// Fix round 1 (design M6): Aurral's version isn't read yet: "Checking your Aurral…".
    case checking
}

/// Settings › Aurral › Your library › Play your library from, as it reads now (D376).
struct LibraryChoice: Equatable, Sendable {
    var current: LibrarySource
    var navidrome: LibraryChoiceAvailability
    var aurralOnly: LibraryChoiceAvailability

    func availability(_ source: LibrarySource) -> LibraryChoiceAvailability {
        source == .navidrome ? navidrome : aurralOnly
    }
}

/// Why the Aurral-only library can't be asked anything now (D378, D383). Downloads keep playing from the phone; nothing
/// is deleted; no `/rest` URL is built.
enum LibraryBlock: Equatable, Sendable {
    /// Aurral refused the session (or the password): "Aurral signed you out. Sign in again to play your library."
    case signedOut
    /// A public plain-http Aurral address without the Aurral password's consent (D74, D383).
    case awaitingConsent
}

/// The steps of a library switch, in order (D379). Tests stop a switch after any of them, as a kill would.
enum LibrarySwitchStep: String, CaseIterable, Sendable {
    case journalSaved, stopped, audioDeleted, deleted, sourceSaved, journalCleared
    /// Fix round 2 (m1): an account switch's journal is saved, before the new account's sign-in.
    case accountJournalSaved
}

/// Round 29 E1: what Aurral only keeps beside the session (one object, so `AppModel` holds a single property for it).
@MainActor @Observable final class LibrarySourceState {
    /// D378: the Navidrome account kept signed in beside Aurral only (Keychain, as before), used only by E3's favourite
    /// mirror; nil without one, and in Navidrome (with Aurral), where it is the session itself.
    var navidromeBeside: SavedSession?
    /// D379: a switch is being finished (now, or one a kill left): "Finishing the switch…" in place of Home.
    var finishingSwitch = false
    /// D378: the Aurral-only library refused the saved password (Subsonic 40/41).
    var refused = false
    /// D382: Aurral said "too many" (429): nothing is asked of the library until then (on `now`).
    var busyUntil: Date?
    @ObservationIgnored var journal: any LibrarySwitchJournalStoring
    /// Tests: runs after each step of a switch; throwing stops the switch there, as killing the app would.
    @ObservationIgnored var afterStep: (@MainActor (LibrarySwitchStep) throws -> Void)?
    /// The resumed switch under way at launch (tests wait for it).
    @ObservationIgnored var resuming: Task<Void, Never>?
    @ObservationIgnored var connectionWatch: Task<Void, Never>?
    @ObservationIgnored var now: () -> Date = { Date() }
    // Round 29 E1 fix round 1
    /// Task I1: the Aurral session (its login) under which the library refused the password. A new login (Sign In Again,
    /// or Aurral renewing it, which saves the library password again: plan §2.2) lets the library be tried again.
    @ObservationIgnored var refusedLogin: AurralLogin?
    /// Design H1: a step of a switch failed (or its journal can't be read with the phone unlocked): "Couldn't finish
    /// changing your library." with Try Again, which runs the idempotent steps again.
    var switchFailed = false
    /// The journal Try Again finishes (nil: read it again).
    @ObservationIgnored var failedJournal: LibrarySwitchJournal?
    /// Design M1: "Changing where your library plays from…" (in the app) or "Finishing the switch…" (at launch).
    var finishingKind = LibrarySwitchKind.changing
    /// Task I4: the wake at `busyUntil` (tests turn it off and wake by hand).
    @ObservationIgnored var busyWakes = true
    @ObservationIgnored var busyWake: Task<Void, Never>?
    /// Fix round 2 (m3): the seconds the last wake was set for (tests read it with the wake turned off).
    @ObservationIgnored var busyWakeSeconds: Int?
    /// Fix round 2 (m2): a switch's journal is waiting for first unlock (the car says locked only then).
    var waitingForUnlock = false
    /// Design H1: whether protected data is readable (an unreadable journal is "waiting for unlock" only when it isn't).
    @ObservationIgnored var protectedDataAvailable: () -> Bool = { ProtectedDataSnapshot.shared.isAvailable() }
    // Round 29 E1 fix round 1 end
    /// Crash hunt R29X2 (hunt 5): an account switch is signing in (before `finishingSwitch`): no second switch starts.
    @ObservationIgnored var accountSwitchSigningIn = false

    init(journal: any LibrarySwitchJournalStoring) { self.journal = journal }
}

/// Round 29 E1 fix round 1 (task I5): the library can't be asked now (Aurral only blocked); pages say why.
struct LibraryBlocked: Error, Equatable {
    var block: LibraryBlock
}

/// Round 29 E1 fix round 1 (design M1): an in-app switch, or one finished at launch.
enum LibrarySwitchKind: Equatable, Sendable { case changing, resuming }

/// A switch was stopped at a step by a test (the app "killed").
struct LibrarySwitchStopped: Error {}

/// The first-run Aurral sign-in found an Aurral older than 3 (section 8's line; Navidrome is offered).
struct AurralOnlyNeedsAurral3: Error {}

/// Round 29 E1 (owner, 2026-11-23, item 1 "Magpie should have a setting to not use navidrome (even though it can remain
/// connected) and do everything through Aurral"; Q1 "You should be able to choose either navidrome with aurral … or
/// aurral only"; Q8 "state that you need Aurral 3 if you want to run only Aurral").
///
/// - The choice is saved per Aurral account (`magpie.librarySource.<Aurral account hash>`); Navidrome (with Aurral) is
///   the default whenever a Navidrome account exists, Aurral only when there is none (D376).
/// - The session carries its source; "signed in" is `session != nil` everywhere, for either source (D377).
/// - The library account is part of the scope: `navidromeScope` is the active library's (D379, plan §3 c).
/// - In Aurral only, nothing is sent to Navidrome except E3's favourite mirror (`mirrorNavidromeClient`, D380).
/// - Lidarr plays no part in the choice.
extension AppModel {
    nonisolated static let librarySourceKeyPrefix = "magpie.librarySource."

    // MARK: - Where the library plays from

    /// The library plays from Aurral only (D376).
    var isAurralOnly: Bool { session?.source == .aurralOnly }

    /// The source in use (Navidrome (with Aurral) when signed out).
    var librarySourceInUse: LibrarySource { session?.source ?? .navidrome }

    /// The scope of a library account: Navidrome's as before (D331), Aurral's library its own, so ids, downloads and
    /// saved pages of the two never mix (plan §3 c).
    nonisolated static func libraryScope(base: URL, username: String, source: LibrarySource) -> String {
        switch source {
        case .navidrome: FindsSetupStore.navidromeScope(base: base, username: username)
        case .aurralOnly: FindsSetupStore.navidromeScope(base: base, username: "aurral-library|" + username.lowercased())
        }
    }

    /// The Aurral account's key for its saved choice (a hash: never the address or the name).
    nonisolated static func aurralAccountKey(_ connection: AurralConnection) -> String {
        if let carried = HubCarriedAurralKeys.shared.key(for: connection.account) { return carried }   // Round 43 I2 (D690)
        var text = connection.base.absoluteString.lowercased()
        while text.hasSuffix("/") { text.removeLast() }
        let digest = SHA256.hash(data: Data("aurral|\(text)|\(connection.username.lowercased())".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// The choice saved for the signed-in Aurral account, if any.
    var savedLibrarySource: LibrarySource? {
        guard let connection = discover.connection else { return nil }
        return appDefaults.string(forKey: Self.librarySourceKeyPrefix + Self.aurralAccountKey(connection))
            .flatMap(LibrarySource.init(rawValue:))
    }

    func saveLibrarySource(_ source: LibrarySource, aurralAccount: String) {
        appDefaults.set(source.rawValue, forKey: Self.librarySourceKeyPrefix + aurralAccount)
    }

    /// Which library a launch opens (D376): Aurral only when chosen for this Aurral account, or when there is no
    /// Navidrome account at all; otherwise Navidrome (with Aurral).
    func librarySourceAtLaunch(navidromeSaved: Bool) -> LibrarySource {
        guard discover.connection != nil else { return .navidrome }
        if !navidromeSaved { return .aurralOnly }
        return savedLibrarySource ?? .navidrome
    }

    /// A Navidrome account is signed in: the session itself, or the one kept beside Aurral only.
    var hasNavidromeAccount: Bool {
        isAurralOnly ? librarySource.navidromeBeside != nil : session != nil
    }

    /// Settings › Aurral › Your library (D376): shown while Aurral is signed in. Aurral only needs Aurral 3 (contract
    /// 2, as last read); Navidrome (with Aurral) needs a Navidrome account. The current one always reads as chosen.
    var libraryChoice: LibraryChoice? {
        guard aurralSetUp, session != nil else { return nil }
        let current = librarySourceInUse
        return LibraryChoice(
            current: current,
            navidrome: current == .navidrome || hasNavidromeAccount ? .selectable : .needsNavidromeAccount,
            aurralOnly: current == .aurralOnly || aurralContract == .v2_3x ? .selectable
                : discover.bootstrap == nil ? .checking : .needsAurral3)
    }

    /// Round 29 B's hint (D364, Q7) points here: shown while Aurral only can be chosen and isn't on.
    var aurralOnlyCanBeChosenNow: Bool {
        guard let choice = libraryChoice else { return false }
        return choice.current != .aurralOnly && choice.aurralOnly == .selectable
    }

    // MARK: - The Aurral-only session

    /// D378, D383: stream, download and cover URLs may be built from the session's client (not while blocked).
    var libraryURLsAllowed: Bool { libraryBlock == nil }

    /// Why the Aurral-only library can't be asked anything now; nil when it can (or in Navidrome (with Aurral)).
    var libraryBlock: LibraryBlock? {
        guard isAurralOnly, let connection = discover.connection else { return nil }
        if !aurralAllows(connection.base) { return .awaitingConsent }
        if librarySource.refused || discover.needsSignIn || connection.password == nil { return .signedOut }
        return nil
    }

    /// D383: the Aurral-only library client for `connection`, or nil while its address waits for the Aurral password's
    /// consent or the password is gone (Aurral refused it): no `/rest` URL can be built then.
    func makeAurralLibraryClient(_ connection: AurralConnection) -> NavidromeClient? {
        // Round 43 I2 (§4.5): through a Magpie server the library's password is the device's library key.
        guard aurralAllows(connection.base), let password = hubAurralLibraryPassword(connection) ?? connection.password else { return nil }
        return NavidromeClient(endpoint: ServerEndpoint(bases: [connection.base]),
                               credentials: NavidromeCredentials(username: connection.username, password: password),
                               transport: transport,
                               flavour: .aurral(username: connection.username, password: password))
    }

    /// The Session for Aurral only. Blocked (D378, D383), its client holds no password and never connects (so no URL it
    /// could make carries a credential), and the app builds none from it: `request` refuses first, the player's box is
    /// empty, covers and downloads ask `libraryBlock` (`libraryURLsAllowed`). Downloads still play from the phone.
    func aurralOnlySession(_ connection: AurralConnection, isAdmin: Bool = false) -> Session {
        let client = makeAurralLibraryClient(connection)
            ?? NavidromeClient(endpoint: ServerEndpoint(bases: [connection.base]),
                               credentials: NavidromeCredentials(username: connection.username, password: ""),
                               transport: transport, flavour: .aurral(username: connection.username, password: ""))
        return Session(client: client, endpoint: ServerEndpoint(bases: [connection.base]),
                       credentials: NavidromeCredentials(username: connection.username,
                                                         password: hubAurralLibraryPassword(connection) ?? connection.password ?? ""),   // Round 43 I2
                       activeBase: connection.base, isAdmin: isAdmin, source: .aurralOnly)
    }

    /// D380: a client for the Navidrome kept beside Aurral only, for E3's favourite mirror only (nil without one, while
    /// its address waits for consent, or in Navidrome (with Aurral), where the session's own client is used).
    var mirrorNavidromeClient: NavidromeClient? {
        guard isAurralOnly, let saved = librarySource.navidromeBeside else { return nil }
        let bases = sendableBases(saved.endpoint)
        guard !bases.isEmpty else { return nil }
        return NavidromeClient(endpoint: ServerEndpoint(bases: bases), credentials: saved.credentials, transport: transport)
    }

    /// D378: the library's answer refused the password in Aurral only: signed out of the library, not a switch.
    func noteLibraryRefused(_ error: Error) {
        guard isAurralOnly, (error as? NavidromeError) == .badCredentials else { return }
        markLibraryRefused()
    }

    /// Fix round 1 (task I1, M7): the library refused the password under this Aurral login (a request's answer, or a
    /// reconnect's login): nothing more is sent until Aurral is signed in again.
    func markLibraryRefused() {
        guard isAurralOnly else { return }
        librarySource.refused = true
        librarySource.refusedLogin = discover.connection?.login
        setBoxedClient(nil)   // nothing streams from Aurral until signed in again; the phone's songs still play
    }

    /// Fix round 1 (task I5): in Aurral only a refused password reads, on pages, as signed out (not a server error).
    func libraryError(_ error: Error) -> Error {
        guard isAurralOnly, (error as? NavidromeError) == .badCredentials else { return error }
        return LibraryBlocked(block: .signedOut)
    }

    /// D378: Aurral's connection changed (signed in again, a new password, refused): the Aurral-only session follows.
    /// Signed in again with the same account rebuilds the library client; another account is never picked up here
    /// (Settings signs out first).
    func aurralConnectionChanged() {
        forgetStaleAurralOnlyChoice()   // fix round 1 (task I3)
        guard isAurralOnly, let current = session, let connection = discover.connection else { return }
        // Fix round 1 (task I1): signed in again (a new login): the library is tried again.
        if librarySource.refused, connection.login != librarySource.refusedLogin {
            librarySource.refused = false
            librarySource.refusedLogin = nil
        }
        guard Self.libraryScope(base: connection.base, username: connection.username, source: .aurralOnly) == navidromeScope
        else { return }
        let block = libraryBlock
        if block == nil, current.credentials.password != connection.password || boxedClient == nil {
            librarySource.refused = false
            replaceSession(aurralOnlySession(connection, isAdmin: current.isAdmin))
            Task { [weak self] in await self?.reconnect(rebuildAlways: true) }
        } else if block != nil, boxedClient != nil {
            setBoxedClient(nil)
        }
    }

    /// Fix round 1 (task I3): in Navidrome (with Aurral), Aurral connected from Settings never opens the next launch in
    /// an Aurral-only choice an earlier run left for that account.
    func forgetStaleAurralOnlyChoice() {
        guard session?.source == .navidrome, !librarySource.finishingSwitch, let connection = discover.connection else { return }
        let key = Self.librarySourceKeyPrefix + Self.aurralAccountKey(connection)
        if appDefaults.string(forKey: key) == LibrarySource.aurralOnly.rawValue { appDefaults.removeObject(forKey: key) }
    }

    /// Fix round 1 (task I3): sign-out of everything forgets every saved choice.
    func forgetLibrarySourceChoices() {
        for key in appDefaults.dictionaryRepresentation().keys where key.hasPrefix(Self.librarySourceKeyPrefix) {
            appDefaults.removeObject(forKey: key)
        }
    }

    /// Follows `discover.connection` and `needsSignIn` for as long as the model lives.
    func watchAurralConnection() {
        librarySource.connectionWatch?.cancel()
        librarySource.connectionWatch = Task { [weak self, discover] in
            let changes = Observations { @MainActor in (discover.connection, discover.needsSignIn) }
            for await _ in changes {
                guard let self else { return }
                self.aurralConnectionChanged()
            }
        }
    }

    // MARK: - First run without Navidrome (D377)

    /// "Where's your music?" › Aurral: signs in to Aurral (D72's sign-in, D74's consents), reads its bootstrap, and with
    /// Aurral 3 (contract 2) makes the library session with D's Aurral flavour. With an older Aurral nothing is kept:
    /// throws `AurralOnlyNeedsAurral3` (section 8's line; Navidrome is offered). Lidarr can be connected later, or never.
    func signInWithAurral(base: URL, username: String, password: String) async throws {
        forgetSignedOutHub()   // Round 43 I2 (D-P10): signing in directly leaves a signed-out Magpie server's form
        leaveOfflineModeForSignIn()
        _ = try await connectAurral(base: base, username: username, password: password)
        guard aurralContract == .v2_3x, let connection = discover.connection else {
            disconnectAurral()
            throw AurralOnlyNeedsAurral3()
        }
        let session = aurralOnlySession(connection)
        let login: LoginResult
        do {
            login = try await withReachabilityDeadline(Self.loginDeadline) { try await session.client.connect() }
        } catch {
            disconnectAurral()
            throw error
        }
        saveLibrarySource(.aurralOnly, aurralAccount: Self.aurralAccountKey(connection))   // fix round 1 (I3): once connected
        librarySource.navidromeBeside = nil
        librarySource.refused = false
        beginSession(Session(client: session.client, endpoint: session.endpoint, credentials: session.credentials,
                             activeBase: session.activeBase, isAdmin: login.isAdmin, source: .aurralOnly))
        noteReachable()
        startMatchIndexNow()
        startDownloads()
        rebuildRunner()
    }

    // MARK: - Navidrome beside Aurral only (D378)

    /// Settings › Navidrome › Connect Navidrome in Aurral only: signs in to Navidrome for the favourite mirror only. The
    /// library keeps playing from Aurral; nothing else is read from Navidrome.
    func connectNavidromeBeside(urls: [URL], username: String, password: String) async throws {
        guard isAurralOnly else { return try await signIn(urls: urls, username: username, password: password) }
        guard !urls.isEmpty else { throw SignInError.noAddress }
        let unencrypted = urls.filter { !plainHTTPConsent.allows($0) }
        guard unencrypted.isEmpty else { throw PlainHTTPConsentRequired(urls: unencrypted) }
        _ = await localNetwork.ensureAccess(for: urls)
        var failures: [ProbeFailure] = []
        var reached: URL?
        for base in urls {
            if let error = await probe(base) { failures.append(ProbeFailure(url: base, error: error)) } else { reached = base; break }
        }
        guard let base = reached else { throw SignInError.unreachable(failures) }
        let endpoint = ServerEndpoint(bases: urls), credentials = NavidromeCredentials(username: username, password: password)
        let client = NavidromeClient(endpoint: Self.preferring(base, in: endpoint), credentials: credentials, transport: transport)
        _ = try await withReachabilityDeadline(Self.loginDeadline) { try await client.connect() }
        try sessionStore.save(endpoint: endpoint, credentials: credentials)
        librarySource.navidromeBeside = SavedSession(endpoint: endpoint, credentials: credentials)
        favouriteMirror.forget()   // Round 29 E3 fix round 1 (I1): the mirror's work for any other account stops
    }

    /// Settings › Navidrome › Sign out in Aurral only: only Navidrome goes (the mirror stops); the library, its
    /// downloads, Aurral and Lidarr stay (D378). In Navidrome (with Aurral) it is today's sign-out.
    func signOutOfNavidrome() {
        guard isAurralOnly else { return signOut() }
        sessionStore.clear()
        librarySource.navidromeBeside = nil
        favouriteMirror.forget()   // Round 29 E3 fix round 1 (I1): the mirror stops at once
    }

    /// What Settings › Aurral › Sign Out does (D378): in Aurral only with Navidrome signed in it is a switch to
    /// Navidrome (the caller shows the switch's warning first and calls `switchLibrary(to: .navidrome, signingOutOfAurral:
    /// true)`); in Aurral only with no Navidrome it signs out of everything (back to "Where's your music?", downloads
    /// erased as at any sign-out); otherwise Aurral alone goes, as before.
    enum AurralSignOut: Equatable { case switchesToNavidrome, signsOutOfEverything, aurralOnly }

    var aurralSignOutKind: AurralSignOut {
        guard isAurralOnly else { return .aurralOnly }
        return librarySource.navidromeBeside != nil ? .switchesToNavidrome : .signsOutOfEverything
    }

    /// Fix round 1 (design H3): the switch's outcome when signing out is a switch (nil otherwise), so the page can say
    /// "Couldn't switch. Nothing was changed."
    @discardableResult
    func signOutOfAurral() async -> LibrarySwitchOutcome? {
        switch aurralSignOutKind {
        case .aurralOnly: disconnectAurral()
        case .signsOutOfEverything: signOut()
        case .switchesToNavidrome: return await switchLibrary(to: .navidrome, signingOutOfAurral: true)
        }
        return nil
    }

    // MARK: - Fix round 1 (task I7): another Aurral account in Aurral only is a switch

    /// Signing in to Aurral at `base` as `username` would change the Aurral-only library's account.
    func isAurralAccountChange(base: URL, username: String) -> Bool {
        guard isAurralOnly, let current = discover.connection else { return false }
        let other = AurralConnection(base: base, username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                     password: nil, login: nil)
        return Self.aurralAccountKey(other) != Self.aurralAccountKey(current)
    }

    /// The owner confirmed the switch's warning for another Aurral account (D379): the journal is saved, the new
    /// account is signed in (if that fails the journal goes and nothing changed: the old account stays signed in), then
    /// the old library's downloads go and the new account's library opens. An Aurral before 3 is refused before anything.
    func switchAurralAccount(base: URL, username: String, password: String) async throws -> LibrarySwitchOutcome {
        guard isAurralAccountChange(base: base, username: username), !librarySource.finishingSwitch,
              !librarySource.accountSwitchSigningIn, let fromScope = navidromeScope else { return .notAllowed }
        librarySource.accountSwitchSigningIn = true   // crash hunt R29X2 (hunt 5): until the finish takes over
        defer { librarySource.accountSwitchSigningIn = false }
        if atsBlocks(base) { throw Self.atsError(base) }
        guard aurralAllows(base) else { throw PlainHTTPConsentRequired(urls: [base]) }
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let health = try await AurralClient(base: base, session: AurralSession(username: name, password: nil, login: nil),
                                            transport: transport).health()
        guard Self.isAurral3(health.appVersion) else { throw AurralOnlyNeedsAurral3() }
        let account = Self.aurralAccountKey(AurralConnection(base: base, username: name, password: nil, login: nil))
        var journal = librarySwitchJournal(fromScope: fromScope, toSource: .aurralOnly, aurralAccount: account)
        journal.isAccountSwitch = true   // fix round 2 (m1): resumed only once this account's sign-in has landed
        guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }
        do { try librarySource.afterStep?(.accountJournalSaved) } catch { return .stopped }   // tests: a kill here
        do {
            _ = try await connectAurral(base: base, username: name, password: password)
        } catch {
            try? librarySource.journal.clear()   // nothing changed: the old account is still signed in
            throw error
        }
        // Crash hunt R29X2 (hunt 3): signed out (or the library changed) while the new sign-in ran: no switch, and the
        // new account isn't left signed in behind the sign-out.
        guard navidromeScope == fromScope else {
            disconnectAurral()
            try? librarySource.journal.clear()
            return .notAllowed
        }
        return await runLibrarySwitch(journal, kind: .changing)
    }

    /// An Aurral whose version says 3 or later (the bootstrap's contract is read again once signed in).
    nonisolated static func isAurral3(_ version: String?) -> Bool {
        guard let version, let major = Int(version.split(separator: ".").first ?? "") else { return false }
        return major >= 3
    }

    // MARK: - D382: busy

    /// The library answered "too many" (429): an answer (never offline, D325); fetchers and pages wait until then.
    func noteLibraryBusy(_ error: Error) {
        guard case .busy(let seconds)? = error as? NavidromeError else { return }
        noteLibraryBusy(seconds: seconds)
    }

    /// Fix round 1 (task I4): busy for `seconds` (1…900): requests, downloads and covers wait; they go again at the wake.
    func noteLibraryBusy(seconds: Int) {
        let wait = min(max(seconds, 1), 900)
        librarySource.busyUntil = librarySource.now().addingTimeInterval(TimeInterval(wait))
        armBusyWake(seconds: wait)
    }

    /// The wake after `seconds` (fix round 2, m3: also re-armed for the time left by an early wake).
    private func armBusyWake(seconds wait: Int) {
        librarySource.busyWake?.cancel()
        librarySource.busyWakeSeconds = wait
        guard librarySource.busyWakes else { return }
        librarySource.busyWake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.libraryBusyEnded()
        }
    }

    /// Fix round 1 (task I4): the busy spell is over: held downloads and covers go again.
    func libraryBusyEnded() {
        if isLibraryBusy, let until = librarySource.busyUntil {   // fix round 2 (m3): woken early: wait the rest
            let left = until.timeIntervalSince(librarySource.now()).rounded(.up)
            return armBusyWake(seconds: Int(exactly: min(max(left, 1), 900)) ?? 1)
        }
        librarySource.busyUntil = nil
        librarySource.busyWake = nil
        downloads?.libraryBusyEnded()
    }

    /// The library said it is busy and its `Retry-After` hasn't passed.
    var isLibraryBusy: Bool {
        guard let until = librarySource.busyUntil else { return false }
        // Crash hunt R29X2 (hunt 4): more than the longest wait (900 s) left means the clock was set back: not busy,
        // or every request would be refused unsent for as long as the clock moved.
        let left = until.timeIntervalSince(librarySource.now())
        return left > 0 && left <= 900
    }
}

/// Round 29 E1: the words (plan §8, final; British; services named only in Settings).
enum LibrarySourceCopy {
    static let rowTitle = "Play your library from"
    static func title(_ source: LibrarySource) -> String {
        source == .navidrome ? "Navidrome (with Aurral)" : "Aurral only"
    }
    static let footerNavidrome = "Choose Aurral only to browse, play and keep playlists on Aurral. Navidrome can stay signed in."
    static let footerAurralOnly = "Your library, playlists and flows play from Aurral."
    static let needsAurral3 = LibraryFlavour.olderAurral
    static let needsNavidrome = "Connect Navidrome to choose this."
    static let connectNavidrome = "Connect Navidrome"
    static let signedOut = "Aurral signed you out. Sign in again to play your library."
    static let signInAgain = "Sign In Again"
    static let navidromeNotInUse = "Not in use. Your library plays from Aurral."
    static let busy = "Your library is busy. Try again in a moment."
    // Fix round 1 (design M3, M4, M6, M7, M9).
    static let needsConnection = "Changing this needs a connection."
    static let inUse = "In use"
    static let checking = "Checking your Aurral\u{2026}"
    static let navidromeBesideFooter = "Connect it to copy your favourites there, or to play from it again later."

    /// Design M7: the Navidrome footer invites Aurral only only when it can be picked.
    static func footer(_ choice: LibraryChoice) -> String? {
        if choice.current == .aurralOnly { return footerAurralOnly }
        return choice.aurralOnly == .selectable ? footerNavidrome : nil
    }

    static func footer(_ source: LibrarySource) -> String { source == .navidrome ? footerNavidrome : footerAurralOnly }

    static func reason(_ availability: LibraryChoiceAvailability) -> String? {
        switch availability {
        case .selectable: nil
        case .needsAurral3: needsAurral3
        case .needsNavidromeAccount: needsNavidrome
        case .checking: checking
        }
    }
}

/// Round 29 E1: the first run's words (plan §8).
enum FirstRunCopy {
    static let title = "Where\u{2019}s your music?"
    static let navidrome = "Navidrome"
    static let navidromeDetail = "Sign in to your Navidrome server."
    static let aurral = "Aurral"
    static let aurralDetail = "Sign in to Aurral 3 or later. Navidrome isn\u{2019}t needed."
    static let olderAurral = "Playing your library from Aurral needs Aurral 3 or later. Sign in with Navidrome instead, or update Aurral."
}
