import AurralKit
import Foundation
import MagpieCore
import NavidromeKit
import Observation
import Security

/// Round 13 item 1 (supersedes round 12's API key): the owner's Aurral (Discover), signed in as a user (Aurral's
/// playlists are per user). Its address, the username, the session Aurral handed out, and the password, kept so Magpie
/// can log in again when the session ends (Aurral 2.10 has no refresh route). All of it lives only in the Keychain
/// (same item and protection class as before: after first unlock, this device only), is never logged and never shown.
/// Round 32 K1 (D438): on a device that shares its sign-ins, in iCloud Keychain without the session token.
struct AurralConnection: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
                        CustomReflectable {
    var base: URL
    var username: String
    /// Kept only to log in again on a 401 or after `login.expiresAt`; nil once Aurral refused it (Z1 fix I1: saved
    /// so, with `login` nil too, so nothing is sent again until the owner signs in).
    var password: String?
    /// The session token and the user Aurral named, as last logged in.
    var login: AurralLogin?

    /// Which Aurral and which user (a new login for the same one isn't another connection).
    var account: Account { Account(base: base, username: username.lowercased()) }
    struct Account: Equatable, Sendable {
        var base: URL
        var username: String
    }

    // Fix M6: never prints the password or the token.
    var description: String { "AurralConnection(\(Redactor.sanitize(base)), \(username))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["base": Redactor.sanitize(base), "username": username]) }
}

/// Round 12's saved shape (address and API key), read only to delete it on upgrade.
private struct LegacyAurralConnection: Decodable {
    var base: URL
    var apiKey: String
}

/// One song's lookup for its main-library copy (fix M1): the copy, or none, and when it was looked up. Round 27 D1
/// (D285): kept with the saved page across launches, used for a week (a copy the match index still holds) or a day
/// (none), `DiscoverSnapshot.Lookup.isFresh`.
struct DiscoverLookup: Equatable {
    var copy: Song?
    var at: Date
}

/// A Refresh Flow Magpie sent (fix I3): when, and the flow's last run then (a change says the run finished).
struct RefreshLatch: Equatable {
    var startedAt: Date
    var lastRunAt: Date?
}

/// Where the Aurral connection is kept. Tests substitute their own.
protocol AurralConnectionStoring: Sendable {
    func save(_ connection: AurralConnection) throws
    func load() -> AurralConnection?
    func clear()
    /// Round 13: deletes a round-12 connection (address and API key) and hands back its address, so Settings can
    /// ask to sign in there; nil when there is none.
    func removeLegacyKey() -> URL?
    /// Round 29 E1 (owner, 2026-11-23, D377): the Keychain is locked (before first unlock), so `load()`'s nil isn't
    /// "signed out": Aurral only with no Navidrome waits for unlock instead of showing the first-run screen.
    func isLocked() -> Bool
    /// Round 32 K1 fix round 1 (KM3): Aurral logged in again: only this device's session changes.
    func saveRenewed(_ connection: AurralConnection) throws
    /// Round 32 K1 fix round 1 (KM3): Aurral refused `refusedPassword`: forgotten here, and wherever it is still the
    /// saved one.
    func saveRefused(_ connection: AurralConnection, refusedPassword: String?) throws
}

extension AurralConnectionStoring {
    /// Stores that are never locked (tests).
    func isLocked() -> Bool { false }
    /// Stores only this device writes (tests' own): the whole connection.
    func saveRenewed(_ connection: AurralConnection) throws { try save(connection) }
    func saveRefused(_ connection: AurralConnection, refusedPassword: String?) throws { try save(connection) }
}

/// Kept in the Keychain next to the Navidrome session and Lidarr (same service), never in UserDefaults.
///
/// Round 32 K1 (owner, 2026-12-06, Q3; D438): where this device shares its sign-ins, the address, username and
/// password go to iCloud Keychain but the session token never does: each device logs in for its own session (D72, D74).
/// The token is then kept apart, on this device only (`sessionKey`), with the account it belongs to, and joins the
/// shared connection only when the account matches and a password is kept. On this device only, the connection is kept
/// whole, as before.
struct AurralConnectionStore: AurralConnectionStoring {
    let keychain: KeychainStore

    static let standard = AurralConnectionStore(keychain: SessionStore.standard.keychain)

    static let key = "aurral.connection"
    /// Round 32 K1 (D438): this device's own Aurral session, always local.
    static let sessionKey = "aurral.login"

    /// Round 32 K1 (D438): a session token and the account it was handed out for.
    private struct KeptSession: Codable {
        var base: URL
        var username: String
        var login: AurralLogin
    }

    func save(_ connection: AurralConnection) throws {
        guard let mode = keychain.mode else { throw KeychainError(status: errSecInteractionNotAllowed) }
        let local = keychain.pinned(to: .local)
        guard mode == .shared else {
            try local.set(JSONEncoder().encode(connection), for: Self.key)
            try? local.remove(Self.sessionKey)   // K1: the whole connection holds the session now (fix round 1 TR-M6)
            return
        }
        // K1: the session first, on this device (persisted before the shared item that leaves it out is written).
        if let login = connection.login {
            let kept = KeptSession(base: connection.base, username: connection.account.username, login: login)
            try local.set(JSONEncoder().encode(kept), for: Self.sessionKey)
        } else {
            try local.remove(Self.sessionKey)
        }
        var shared = connection
        shared.login = nil
        try keychain.pinned(to: .shared).set(JSONEncoder().encode(shared), for: Self.key)
    }

    /// K1 fix round 1 (KM3): this device's session only; the shared item (another device's password, or none after a
    /// sign-out everywhere) is never written back from memory.
    func saveRenewed(_ connection: AurralConnection) throws {
        guard keychain.mode == .shared else { return try save(connection) }
        guard let login = connection.login else { return }
        let kept = KeptSession(base: connection.base, username: connection.account.username, login: login)
        try keychain.pinned(to: .local).set(JSONEncoder().encode(kept), for: Self.sessionKey)
    }

    /// K1 fix round 1 (KM3): this device's session goes; the shared password goes only while it is still the refused
    /// one for the same account (a newer password saved elsewhere stays).
    func saveRefused(_ connection: AurralConnection, refusedPassword: String?) throws {
        guard keychain.mode == .shared else { return try save(connection) }
        try? keychain.pinned(to: .local).remove(Self.sessionKey)
        let shared = keychain.pinned(to: .shared)
        guard let data = SignInItems.bounded(try shared.get(Self.key)),
              var saved = try? JSONDecoder().decode(AurralConnection.self, from: data),
              saved.account == connection.account, saved.password == refusedPassword else { return }
        saved.password = nil
        saved.login = nil
        try shared.set(JSONEncoder().encode(saved), for: Self.key)
    }

    func load() -> AurralConnection? {
        guard let data = SignInItems.bounded(try? keychain.get(Self.key)),
              var connection = try? JSONDecoder().decode(AurralConnection.self, from: data),
              SignInItems.isServer(connection.base) else { return nil }   // K1 fix round 1 (KL1)
        // K1 (D438): a connection without its session takes this device's own, for the same account only, and never
        // after Aurral refused the password (Z1 fix I1: nothing is sent again until the owner signs in).
        if connection.login == nil, connection.password != nil, let kept = keptSession(),
           kept.base == connection.base, kept.username == connection.account.username {
            connection.login = kept.login
        }
        return connection
    }

    private func keptSession() -> KeptSession? {
        guard let data = try? keychain.pinned(to: .local).get(Self.sessionKey) else { return nil }
        return try? JSONDecoder().decode(KeptSession.self, from: data)
    }

    func clear() {
        try? keychain.remove(Self.key)
        try? keychain.pinned(to: .local).remove(Self.sessionKey)   // K1 (D438)
    }

    /// Round 32 K1 (D438): before this device's sign-ins move to iCloud Keychain, its session is kept apart on this
    /// device (the move then copies the connection without it, `withoutSession`). Nothing to do without one.
    func keepSessionLocally() throws {
        let local = keychain.pinned(to: .local)
        guard let data = try local.get(Self.key),
              let connection = try? JSONDecoder().decode(AurralConnection.self, from: data),
              let login = connection.login else { return }
        let kept = KeptSession(base: connection.base, username: connection.account.username, login: login)
        try local.set(JSONEncoder().encode(kept), for: Self.sessionKey)
    }

    /// Round 32 K1 (D438): a saved connection without its session token, for iCloud Keychain; nil when it can't be read
    /// (then it is neither shared nor removed).
    static func withoutSession(_ data: Data) -> Data? {
        guard var connection = try? JSONDecoder().decode(AurralConnection.self, from: data) else { return nil }
        connection.login = nil
        return try? JSONEncoder().encode(connection)
    }

    func isLocked() -> Bool {   // Round 29 E1 (D377)
        do { _ = try keychain.get(Self.key); return false } catch { return (error as? KeychainError)?.isLocked == true }
    }

    func removeLegacyKey() -> URL? {
        // Round 32 K1 fix round 1 (KM1): only this device's own item; an iCloud item another device wrote is never
        // deleted for failing to decode here.
        let local = keychain.pinned(to: .local)
        guard let data = try? local.get(Self.key), (try? JSONDecoder().decode(AurralConnection.self, from: data)) == nil
        else { return nil }
        let legacy = try? JSONDecoder().decode(LegacyAurralConnection.self, from: data)
        try? local.remove(Self.key)   // the API key (or anything unreadable) goes, whatever it was
        return legacy?.base
    }
}

/// Discover's state for the signed-in account (AppModel+Discover.swift): the Aurral connection, what Aurral last said,
/// the playlists that are its flows, and the main library's copies found for flow songs.
@MainActor @Observable final class DiscoverState {
    @ObservationIgnored let store: any AurralConnectionStoring
    /// The saved Aurral, if any. Discover shows only while there is one.
    var connection: AurralConnection?
    /// Round 13: the session every client is made from (re-logins shared), for `connection`'s account.
    @ObservationIgnored var session: AurralSession?
    /// Round 13: Aurral ended the session and Magpie couldn't log in again (no password, or Aurral refused it):
    /// Settings asks to sign in again.
    var needsSignIn = false
    /// Round 13: the address of a round-12 connection (API key) deleted on upgrade, until the owner signs in.
    var upgradedAddress: URL?
    /// Round 13: the logout last sent at sign-out (tests wait for it).
    @ObservationIgnored var pendingLogout: Task<Void, Never>?
    /// `/api/health`, as last read (Settings shows the version).
    var health: AurralHealth?
    /// Round 14 fix M3: `/api/health/bootstrap`, as last read signed in (capabilities, the user's permissions, the
    /// download sources: `AppModel+AurralCapabilities.swift`).
    var bootstrap: AurralBootstrap?
    /// When `bootstrap` was read.
    @ObservationIgnored var bootstrapReadAt: Date?
    /// Round 14 (D79 amendment): Aurral 2.13 refused the flow reads (403: this user has no accessFlow). Discover's
    /// shelves hide quietly; what was learnt (its playlists, its library) is kept, so they stay out of Playlists and
    /// the lists (D75, D76). Cleared by the next read Aurral allows.
    var flowsNotPermitted = false
    /// `/api/playlists/status`, as last read (the flows, the worker's progress).
    var status: AurralStatus?
    /// When `status` was read.
    @ObservationIgnored var statusReadAt: Date?
    /// Every flow song Aurral knows, as last read (empty when its route is missing).
    var jobs: [AurralJob] = []
    /// The Navidrome playlists that are Aurral's flows, as last matched.
    var playlists: [DiscoverPlaylist] = []
    /// Every song id seen in a Discover playlist (Aurral's copies): never a "library copy" of anything.
    var flowSongIds: Set<String> = []
    /// The main library's copy of a flow song, by the flow song's id (what Discover shows and plays in its place).
    var copies: [String: Song] = [:]
    /// Album ids of Aurral's copies (an artist page hides one whose every song has a library copy).
    var flowAlbumSongs: [String: Set<String>] = [:]
    /// The clock (tests move it).
    @ObservationIgnored var now: () -> Date = { Date() }
    /// A Refresh Flow just sent, per flow, until Aurral's status speaks for it (`AppModel.noteStatus`).
    var refreshing: [String: RefreshLatch] = [:]
    /// Round 16: recipe flows deleted here whose queued delete Aurral hasn't run yet (kept out of Your flows).
    var deletingFlowIds: Set<String> = []
    /// Round 13 Z2: the read of Aurral under way, shared by every screen that asks (`refreshDiscover(waitingAtMost:)`).
    @ObservationIgnored var refreshTask: (id: UUID, task: Task<Void, Never>)?
    /// Every song in Aurral's library, as last read this session (fix I2; saved per account too).
    var aurralSongIds: Set<String> = []
    /// Each song's library-copy lookup this session (fix M1).
    @ObservationIgnored var lookups: [String: DiscoverLookup] = [:]
    /// Round 23 R23F (D189): the matched playlists that are other users' flows' or playlists', as last read.
    var othersPlaylistIds: Set<String> = []
    /// Round 24 R24A (D205): another user's claimed playlists' owners, by playlist id, as last read (the caption).
    var playlistOwners: [String: String] = [:]
    /// Round 26 L (D271): the Aurral items no Navidrome playlist is known to be (rows of their own, by Aurral id), and
    /// Aurral's empty playlists no item claimed (never rows), as last read.
    var itemRows: [DiscoverItemRow] = []
    var hiddenPlaylistIds: Set<String> = []
    /// R26L fix round 1 (I1): a read this session set `hiddenPlaylistIds` (until then the saved set stands).
    var hiddenRead = false
    /// Round 23 R23F (D190): bumped when "Show everyone's flows" changes (Library › Discover lists again).
    var everyoneRevision = 0
    /// Round 23 R23F (D199): "Search again for missing songs", per flow or playlist id, this session.
    var searchAgain: [String: SearchAgainRun] = [:]
    /// Round 24 C (D212): the user's flows and playlists whose delete Aurral queued, by Aurral id, until it has run.
    var removing: [String: AurralRemoval] = [:]
    /// R37A fix round 1 (I3): when each delete under way was last looked at by its follower (D212's page loop, the
    /// swipe list): a Discover read leaves those to them.
    @ObservationIgnored var removalCheckedAt: [String: Date] = [:]
    /// Round 24 C fix round 1 (I5): the songs (Aurral job ids) an Approve, Try another source or Search now is under way for.
    var songsAsking: Set<String> = []
    /// Round 27 D1 (owner, 2026-11-14): every song in Aurral's libraries as last read in full this session (nil until
    /// then, or when a read stopped at its page limit): a playlist song not in it is the main library's own (D285).
    @ObservationIgnored var discoverLibrarySongIds: Set<String>?
    /// Round 27 D1: the shared playlists (Aurral ids) among the saved rows, until Aurral's status is read (D283).
    @ObservationIgnored var savedSharedItemIds: Set<String> = []
    /// Round 27 D1: bumped when a read changed what Library › Discover lists (it swaps its rows in place, D284).
    var rowsRevision = 0

    init(store: any AurralConnectionStoring) {
        self.store = store
        self.upgradedAddress = store.removeLegacyKey()
        self.connection = store.load()
        self.session = connection.map(makeSession)
        self.needsSignIn = connection.map { $0.password == nil && $0.login == nil } ?? false   // fix I1: after a refusal
    }

    /// A session for `connection`; each new login is saved to the Keychain (for the same account only). Round 29 A fix
    /// round 1 (task I2, security M1): seeded with the contract of the bootstrap kept for this account (`.none`, which
    /// refuses every renamed route, until one is read), so a new session never spells for the wrong Aurral.
    func makeSession(_ connection: AurralConnection) -> AurralSession {
        AurralSession(username: connection.username, password: connection.password, login: connection.login,
                      contract: self.connection?.account == connection.account ? bootstrap?.capabilities.contract ?? .none : .none,
                      onLogin: { [weak self] login in Task { @MainActor in self?.renewed(login, for: connection.account) } },
                      onRefused: { [weak self] in Task { @MainActor in self?.refused(for: connection.account) } })
    }

    /// Z1 fix I1: Aurral refused the saved password. It and the token are forgotten in the Keychain (the address and
    /// username stay, to sign in again), so no later launch sends it again.
    func refused(for account: AurralConnection.Account) {
        needsSignIn = true
        guard var current = connection, current.account == account else { return }
        let refusedPassword = current.password   // Round 32 K1 fix round 1 (KM3)
        current.password = nil
        current.login = nil
        do { try store.saveRefused(current, refusedPassword: refusedPassword) } catch {
            Log.logger("aurral").error("couldn't save the signed-out Aurral: \(Log.category(of: error), privacy: .public)")
        }
        connection = current
    }

    /// Aurral logged Magpie in again: the new session replaces the old one in the Keychain.
    func renewed(_ login: AurralLogin, for account: AurralConnection.Account) {
        guard var current = connection, current.account == account else { return }
        current.login = login
        do { try store.saveRenewed(current) } catch {   // fix M6; Round 32 K1 fix round 1 (KM3): this device's session only
            Log.logger("aurral").error("couldn't save the renewed Aurral session: \(Log.category(of: error), privacy: .public)")
        }
        connection = current
        needsSignIn = false
    }

    /// Signed in (or out): the connection and its session.
    func use(_ connection: AurralConnection?) {
        self.connection = connection
        session = connection.map(makeSession)
        needsSignIn = false
        if connection != nil { upgradedAddress = nil }
    }

    /// Forgets everything read for the account (sign-out, another Aurral).
    func forgetReads() {
        health = nil
        bootstrap = nil
        bootstrapReadAt = nil
        flowsNotPermitted = false
        status = nil
        statusReadAt = nil
        jobs = []
        playlists = []
        flowSongIds = []
        copies = [:]
        flowAlbumSongs = [:]
        refreshing = [:]
        aurralSongIds = []
        lookups = [:]
        othersPlaylistIds = []   // R23F
        playlistOwners = [:]   // R24A (D205)
        itemRows = []   // R26L (D271)
        hiddenPlaylistIds = []
        hiddenRead = false
        searchAgain = [:]   // R23F
        removing = [:]   // R24C (D212)
        removalCheckedAt = [:]   // R37A fix round 1 (I3)
        songsAsking = []   // R24C fix round 1 (I5)
        discoverLibrarySongIds = nil   // Round 27 D1 (D285)
        savedSharedItemIds = []
        refreshTask?.task.cancel()   // Round 13 Z2: the next account's first ask starts its own read
        refreshTask = nil
    }
}
