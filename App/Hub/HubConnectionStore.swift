import Foundation
import HubKit
import MagpieCore

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 2, D-P11; D659): this device's sign-in to a Magpie server: its
/// address, the Magpie username, and the device credential the server issued (`deviceId`, `deviceToken`, `libraryKey`).
/// After a proven move (§4.9, D-P23) it also holds what was carried from the direct sign-in (`carried`).
///
/// Signed out by the server (`signed_out`), the token and library key are forgotten and the address and username stay,
/// so the sign-in form is filled in (plan item 5).
struct HubConnection: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
                      CustomReflectable {
    var base: URL
    var username: String
    var deviceId: String?
    var deviceToken: String?
    var libraryKey: String?
    /// The direct account's keys this device adopted after the proof (D-P23, D-P25); nil when it started fresh.
    var carried: HubCarried?
    /// What `me` said last, so a launch offline (or before the server answers) builds the same connections.
    var me: HubSavedMe?

    /// A device credential is held (signed in).
    var credential: HubDeviceCredential? {
        guard let deviceId, let deviceToken, let libraryKey else { return nil }
        return HubDeviceCredential(deviceId: deviceId, deviceToken: deviceToken, libraryKey: libraryKey)
    }

    init(base: URL, username: String, credential: HubDeviceCredential?, carried: HubCarried? = nil, me: HubMe? = nil) {
        self.base = base
        self.username = username
        self.deviceId = credential?.deviceId
        self.deviceToken = credential?.deviceToken
        self.libraryKey = credential?.libraryKey
        self.carried = carried
        self.me = me.map(HubSavedMe.init)
    }

    /// Signed out by the server: address and username kept for the form.
    var signedOut: HubConnection { HubConnection(base: base, username: username, credential: nil) }

    // Never prints the token or the library key.
    var description: String { "HubConnection(\(Redactor.sanitize(base)), \(username))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["base": Redactor.sanitize(base), "username": username]) }

    // MARK: - Bounded reading

    /// The most the saved item may be (a small JSON object; anything bigger is damage).
    static let maxBytes = 16 * 1024

    /// Every field in its shape (D651's shapes), or nil: a damaged or tampered item is never used, so nothing it holds
    /// can end up in a header or a scope.
    static func decode(_ data: Data?) -> HubConnection? {
        guard let data, data.count <= maxBytes,
              let connection = try? JSONDecoder().decode(HubConnection.self, from: data),
              connection.isWellFormed else { return nil }
        return connection
    }

    var isWellFormed: Bool {
        guard let scheme = base.scheme?.lowercased(), scheme == "http" || scheme == "https", base.host()?.isEmpty == false,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              !username.isEmpty, username.utf8.count <= HubContract.maxNameBytes else { return false }
        // Either all three parts of the credential or none (signed out).
        switch (deviceId, deviceToken, libraryKey) {
        case (nil, nil, nil): break
        case let (id?, token?, key?):
            guard Self.isId(id), HubTokens.isDeviceToken(token), HubTokens.isLibraryKey(key) else { return false }
        default: return false
        }
        return (carried?.isWellFormed ?? true) && (me?.isWellFormed ?? true)
    }

    /// 1–64 of `[A-Za-z0-9_-]` (D651).
    static func isId(_ s: String) -> Bool {
        (1...64).contains(s.count) && s.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "-"
        }
    }
}

/// `me` as last read, kept with the item (the services' states, instances and upstream usernames; never a secret).
struct HubSavedMe: Codable, Equatable, Sendable {
    var userId: String
    var isAdmin: Bool
    var services: [String: Service]

    struct Service: Codable, Equatable, Sendable {
        var state: String
        var instance: String?
        var username: String?
    }

    init(_ me: HubMe) {
        userId = me.user.id
        isAdmin = me.user.isAdmin
        services = Dictionary(uniqueKeysWithValues: me.services.map {
            ($0.key.rawValue, Service(state: $0.value.state.rawValue, instance: $0.value.instance, username: $0.value.username))
        })
    }

    var isWellFormed: Bool {
        HubConnection.isId(userId) && services.count <= 16 && services.allSatisfy { key, service in
            key.utf8.count <= 32 && service.state.utf8.count <= 32 && (service.instance.map(HubTokens.isInstance) ?? true)
                && (service.username.map { !$0.isEmpty && $0.utf8.count <= HubContract.maxNameBytes } ?? true)
        }
    }

    /// The saved state as `me` (an unknown service skipped, an unknown state `notSetUp`, as the live reader does).
    func me(username: String) -> HubMe {
        var known: [HubServiceKind: HubService] = [:]
        for (key, service) in services {
            guard let kind = HubServiceKind(rawValue: key) else { continue }
            known[kind] = HubService(state: HubServiceState(rawValue: service.state) ?? .notSetUp,
                                     instance: service.instance, username: service.username)
        }
        return HubMe(user: HubUser(id: userId, username: username, isAdmin: isAdmin, mustChangePassword: false),
                     services: known, device: nil)
    }
}

/// What reading the item found.
enum HubConnectionLoad: Equatable {
    case none
    /// The Keychain is locked (before first unlock): not "signed out".
    case unavailable
    case connection(HubConnection)

    var connection: HubConnection? { if case .connection(let c) = self { c } else { nil } }
}

/// Where the Magpie server sign-in is kept. Tests substitute their own.
protocol HubConnectionStoring: Sendable {
    func save(_ connection: HubConnection) throws
    func load() -> HubConnectionLoad
    func clear()
}

/// One Keychain item, `hub.connection`, **on this device only** (D-P11): never in iCloud, never among the sign-ins
/// that sharing moves (`SignInSharing.signInKeys`), so each device signs in itself and is listed on its own.
struct HubConnectionStore: HubConnectionStoring {
    let keychain: KeychainStore

    /// The sign-ins' service, pinned to this device whatever "Share sign-ins" says.
    static let standard = HubConnectionStore(keychain: SessionStore.standard.keychain.pinned(to: .local))

    static let key = "hub.connection"

    func save(_ connection: HubConnection) throws {
        try keychain.set(JSONEncoder().encode(connection), for: Self.key)
    }

    func load() -> HubConnectionLoad {
        do {
            return HubConnection.decode(try keychain.get(Self.key)).map(HubConnectionLoad.connection) ?? .none
        } catch let error as KeychainError where error.isLocked {
            return .unavailable
        } catch {
            return .none
        }
    }

    func clear() { try? keychain.remove(Self.key) }
}

/// Tests: kept in memory.
final class InMemoryHubConnectionStore: HubConnectionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: HubConnection?
    private(set) var saves = 0
    init(_ connection: HubConnection? = nil) { saved = connection }
    func save(_ connection: HubConnection) throws { lock.withLock { saved = connection; saves += 1 } }
    func load() -> HubConnectionLoad { lock.withLock { saved.map(HubConnectionLoad.connection) ?? .none } }
    func clear() { lock.withLock { saved = nil } }
}
