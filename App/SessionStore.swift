import CryptoKit
import Foundation
import MagpieCore
import NavidromeKit

/// A saved server and the credentials for it.
struct SavedSession: Sendable {
    var endpoint: ServerEndpoint
    var credentials: NavidromeCredentials
}

/// What reading the saved session found.
enum SessionLoad: Sendable {
    /// Nothing saved (or what is saved can't be decoded, or the Keychain fails other than locked): show Connect.
    case none
    case session(SavedSession)
    /// The Keychain is locked (`errSecInteractionNotAllowed`) before the first unlock after a reboot
    /// (CarPlay or background launch). Not the same as signed out.
    case unavailable
}

/// Where the session is kept. `SessionStore` is the Keychain; tests substitute their own.
protocol SessionStoring: Sendable {
    func save(endpoint: ServerEndpoint, credentials: NavidromeCredentials) throws
    func load() -> SessionLoad
    func clear()
    /// Round 32 K1 fix round 1 (TR-M2): the account this device last signed in to (kept on this device only).
    func accountHere() -> SessionAccount?
    /// Round 32 K1 fix round 2 (N2): what the saved sign-in firmly says.
    func accountRead() -> SessionAccountRead
}

extension SessionStoring {
    /// Stores without a record of it (tests' own).
    func accountHere() -> SessionAccount? { nil }
    func accountRead() -> SessionAccountRead { .unknown }
}

/// Round 32 K1 fix round 2 (N2): the saved sign-in, read three ways so only firm evidence counts.
enum SessionAccountRead: Equatable, Sendable {
    /// Both items read cleanly as not there.
    case absent
    /// A whole, fingerprint-matched sign-in for this account.
    case account(SessionAccount)
    /// Anything else: a read error (locked or not), one item without the other, junk, a fingerprint mismatch.
    case unknown
}

/// Round 32 K1 fix round 1 (TR-M2): which account (first address and username), never the password.
struct SessionAccount: Codable, Equatable, Sendable {
    var base: URL
    var username: String

    init(_ endpoint: ServerEndpoint, _ credentials: NavidromeCredentials) {
        base = endpoint.bases[0]
        username = credentials.username.lowercased()
    }
}

/// Round 32 K1 fix round 1 (KL1): what a sign-in item read from the Keychain (iCloud's included) may be: at most 64 KB,
/// addresses only http or https with a host, at most eight of them. Anything else reads as nothing saved.
enum SignInItems {
    static let maxBytes = 64 * 1024
    static let maxAddresses = 8

    static func bounded(_ data: Data?) -> Data? {
        guard let data, data.count <= maxBytes else { return nil }
        return data
    }

    static func isServer(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }

    static func isServer(_ endpoint: ServerEndpoint) -> Bool {
        (1...maxAddresses).contains(endpoint.bases.count) && endpoint.bases.allSatisfy(isServer)
    }
}

/// The signed-in server and credentials, kept in the Keychain (never UserDefaults). Round 32 K1 (owner, 2026-12-06, Q3;
/// D436): on this device only, or in iCloud Keychain where this device chose to share its sign-ins (`SignInSharing`);
/// the Lidarr, ListenBrainz, slskd and Aurral stores use this same Keychain store, so they follow the same choice.
struct SessionStore: SessionStoring {
    let keychain: KeychainStore

    static let standard = SessionStore(keychain: SignInSharing.keychain(service: "com.bleak-rooster.magpie.session",
                                                                        backend: SystemKeychain(), defaults: .standard))

    static let endpointKey = "navidrome.endpoint"
    static let credentialsKey = "navidrome.credentials"
    /// Round 32 K1 fix round 1 (TR-M2): the account this device last signed in to, this device only.
    static let accountHereKey = "navidrome.accountHere"

    /// Round 32 K1 fix round 1 (KM2): the credentials with a fingerprint of the addresses they were saved with, so an
    /// address and credentials written by two different sign-ins (two devices, one item each) never pair up.
    struct PairedCredentials: Codable {
        var credentials: NavidromeCredentials
        var endpoint: String
    }

    /// The addresses' fingerprint (SHA-256 of them in order).
    static func fingerprint(_ endpoint: ServerEndpoint) -> String {
        let text = endpoint.bases.map(\.absoluteString).joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func pairedData(_ endpoint: ServerEndpoint, _ credentials: NavidromeCredentials) throws -> Data {
        try JSONEncoder().encode(PairedCredentials(credentials: credentials, endpoint: fingerprint(endpoint)))
    }

    /// The saved endpoint and credentials, if they belong together: paired with this endpoint's fingerprint, or (on
    /// this device only, from builds before round 32) the plain credentials. Bounded (KL1).
    static func decode(endpoint e: Data?, credentials c: Data?, allowsPlain: Bool) -> SavedSession? {
        guard let e = SignInItems.bounded(e), let c = SignInItems.bounded(c),
              let endpoint = try? JSONDecoder().decode(ServerEndpoint.self, from: e),
              SignInItems.isServer(endpoint) else { return nil }
        if let paired = try? JSONDecoder().decode(PairedCredentials.self, from: c) {
            guard paired.endpoint == fingerprint(endpoint) else { return nil }
            return SavedSession(endpoint: endpoint, credentials: paired.credentials)
        }
        guard allowsPlain, let plain = try? JSONDecoder().decode(NavidromeCredentials.self, from: c) else { return nil }
        return SavedSession(endpoint: endpoint, credentials: plain)
    }

    func save(endpoint: ServerEndpoint, credentials: NavidromeCredentials) throws {
        try keychain.set(JSONEncoder().encode(endpoint), for: Self.endpointKey)
        try keychain.set(Self.pairedData(endpoint, credentials), for: Self.credentialsKey)
        if let account = try? JSONEncoder().encode(SessionAccount(endpoint, credentials)) {   // K1 fix round 1 (TR-M2)
            try? keychain.pinned(to: .local).set(account, for: Self.accountHereKey)
        }
    }

    func load() -> SessionLoad {
        let e: Data?, c: Data?
        let mode = keychain.mode
        do {
            e = try keychain.get(Self.endpointKey)
            c = try keychain.get(Self.credentialsKey)
        } catch {
            return Self.loadFailure(error)
        }
        guard let saved = Self.decode(endpoint: e, credentials: c, allowsPlain: mode == .local) else { return .none }
        // K1 re-review 2 (P3): a shared sign-in adopted here (after a clean-up, or on joining) is recorded as this
        // device's account, so a later change of account elsewhere is still noticed at launch.
        if mode == .shared, accountHere() == nil,
           let account = try? JSONEncoder().encode(SessionAccount(saved.endpoint, saved.credentials)) {
            try? keychain.pinned(to: .local).set(account, for: Self.accountHereKey)
        }
        return .session(saved)
    }

    func accountRead() -> SessionAccountRead {
        let e: Data?, c: Data?
        let mode = keychain.mode
        do {
            e = try keychain.get(Self.endpointKey)
            c = try keychain.get(Self.credentialsKey)
        } catch {
            return .unknown
        }
        if e == nil, c == nil { return .absent }
        guard let saved = Self.decode(endpoint: e, credentials: c, allowsPlain: mode == .local) else { return .unknown }
        return .account(SessionAccount(saved.endpoint, saved.credentials))
    }

    func accountHere() -> SessionAccount? {
        guard let data = SignInItems.bounded(try? keychain.pinned(to: .local).get(Self.accountHereKey)) else { return nil }
        return try? JSONDecoder().decode(SessionAccount.self, from: data)
    }

    /// Only "locked" waits for unlock. Any other Keychain error (e.g. -34018 under ad-hoc signing) won't clear
    /// by itself, so it reads as signed out: Connect is shown and signing in again is the way out.
    static func loadFailure(_ error: Error) -> SessionLoad {
        if (error as? KeychainError)?.isLocked == true {
            Log.logger("session").info("keychain locked; waiting for first unlock")
            return .unavailable
        }
        let what = (error as? KeychainError).map { "OSStatus \($0.status)" } ?? Log.category(of: error)
        Log.logger("session").error("keychain unreadable: \(what, privacy: .public)")
        return .none
    }

    func clear() {
        try? keychain.remove(Self.endpointKey)
        try? keychain.remove(Self.credentialsKey)
        try? keychain.pinned(to: .local).remove(Self.accountHereKey)   // K1 fix round 1 (TR-M2)
    }
}

extension SessionLoad {
    /// The saved session, if one was read.
    var saved: SavedSession? { if case .session(let s) = self { return s } else { return nil } }
}
