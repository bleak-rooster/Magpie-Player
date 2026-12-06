import Foundation
import Security

public struct KeychainError: Error, Equatable, Sendable {
    public let status: OSStatus

    public init(status: OSStatus) { self.status = status }

    /// `errSecInteractionNotAllowed`: the device hasn't been unlocked since boot. Clears on first unlock.
    public var isLocked: Bool { status == errSecInteractionNotAllowed }
}

/// Generic-password storage, no access group. Local (the default, as before round 32): `AfterFirstUnlockThisDeviceOnly`,
/// never synchronised. Round 32 K1 (owner, 2026-12-06, Q3; D436): shared, for a device that chose to share its
/// sign-ins: `kSecAttrSynchronizable` with `AfterFirstUnlock` (iCloud Keychain refuses the "this device only" classes).
/// The two are separate items under the same service and key.
public struct KeychainStore: Sendable {
    /// Round 32 K1 (D436): where an item lives.
    public enum Mode: String, Sendable, Equatable {
        /// This device only (never in iCloud, never in a backup that leaves it).
        case local
        /// iCloud Keychain: every iPhone and iPad on the Apple ID that also shares sees it.
        case shared
    }

    public let service: String
    private let modeSource: @Sendable () -> Mode?
    private let backend: any KeychainBackend

    /// A store whose items always live in `mode`.
    public init(service: String, mode: Mode = .local, backend: any KeychainBackend = SystemKeychain()) {
        self.service = service
        self.modeSource = { mode }
        self.backend = backend
    }

    /// Round 32 K1 (D436): a store whose mode is read at every call (the device's "Share sign-ins" choice), so the
    /// stores built once at launch follow a switch made later. Fix round 1 (KL5): nil when the mode can't be known yet
    /// (the settings are unreadable before first unlock): every call then fails as locked, never reads "local".
    public init(service: String, backend: any KeychainBackend = SystemKeychain(), mode: @escaping @Sendable () -> Mode?) {
        self.service = service
        self.modeSource = mode
        self.backend = backend
    }

    /// The mode the next call uses (nil: not known yet, calls fail as locked).
    public var mode: Mode? { modeSource() }

    private func knownMode() throws -> Mode {
        guard let mode = modeSource() else { throw KeychainError(status: errSecInteractionNotAllowed) }
        return mode
    }

    /// The same service and keychain, always in `mode` (the move reads one side and writes the other).
    public func pinned(to mode: Mode) -> KeychainStore {
        KeychainStore(service: service, mode: mode, backend: backend)
    }

    private func baseQuery(_ key: String, _ mode: Mode) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
        // Local names no synchronizable attribute, exactly as before (such a query sees only local items).
        if mode == .shared { query[kSecAttrSynchronizable as String] = kCFBooleanTrue }
        return query
    }

    private static func accessible(_ mode: Mode) -> CFString {
        mode == .shared ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    }

    public func set(_ data: Data, for key: String) throws {
        let mode = try knownMode()
        // V-fix: an update sets the class too, so an item saved earlier with another class can't keep it.
        let update: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: Self.accessible(mode)]
        var status = backend.update(baseQuery(key, mode), with: update)
        if status == errSecItemNotFound {
            var add = baseQuery(key, mode)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = Self.accessible(mode)
            status = backend.add(add)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func get(_ key: String) throws -> Data? {
        var query = baseQuery(key, try knownMode())
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = backend.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return data
    }

    public func remove(_ key: String) throws {
        let status = backend.delete(baseQuery(key, try knownMode()))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    /// Round 32 K1 (D437): what a move did.
    public struct MoveResult: Equatable, Sendable {
        /// Keys copied to the target (and read back unchanged), in the order asked.
        public var moved: [String]
        /// Keys copied whose original the keychain wouldn't remove (still readable on both sides; a later pass tidies).
        public var leftovers: [String]
    }

    /// Round 32 K1 (D437): copies `keys` from one mode to the other, persist first: every present key is written to
    /// `target` and read back before anything else happens; then `between` runs (the caller records the new mode);
    /// only then, with `removingSource`, are the originals removed. A failure (or a kill) anywhere before the removal
    /// leaves every original in place, so both sides are readable and nothing is lost. A read that fails (a locked
    /// keychain) throws before anything is written. `transform` may rewrite what is copied, or drop a key (nil: neither
    /// copied nor removed). Missing keys are skipped. Fix round 1: a failed copy is rolled back (KM2), and an original is
    /// removed only if it still holds what was copied (TR-M1).
    @discardableResult
    public func move(_ keys: [String], from source: Mode, to target: Mode, removingSource: Bool = true,
                     transform: (String, Data) -> Data? = { $1 },
                     between: () throws -> Void = {}) throws -> MoveResult {
        let from = pinned(to: source), to = pinned(to: target)
        var copies: [(key: String, original: Data, data: Data, before: Data?)] = []
        for key in keys {
            guard let data = try from.get(key), let copy = transform(key, data) else { continue }
            copies.append((key, data, copy, try to.get(key)))
        }
        var written: [(key: String, data: Data, before: Data?)] = []
        do {
            for copy in copies {
                written.append((copy.key, copy.data, copy.before))
                try to.set(copy.data, for: copy.key)
                guard try to.get(copy.key) == copy.data else { throw KeychainError(status: errSecDecode) }
            }
        } catch {
            // Fix round 1 (KM2): what was written goes back as it was (put back, or removed if there was none), only
            // where the target still holds what this wrote.
            for write in written.reversed() where (try? to.get(write.key)) == write.data {
                if let before = write.before { try? to.set(before, for: write.key) } else { try? to.remove(write.key) }
            }
            throw error
        }
        try between()
        var leftovers: [String] = []
        if removingSource, source != target {
            for copy in copies {
                // Fix round 1 (TR-M1): an original changed meanwhile is kept.
                guard (try? from.get(copy.key)) == copy.original else { leftovers.append(copy.key); continue }
                do { try from.remove(copy.key) } catch { leftovers.append(copy.key) }
            }
        }
        return MoveResult(moved: copies.map(\.key), leftovers: leftovers)
    }
}

/// Round 32 K1 (D436): the four `SecItem` calls `KeychainStore` makes, so tests can use `InMemoryKeychain` (never a
/// real iCloud Keychain).
public protocol KeychainBackend: Sendable {
    func add(_ attributes: [String: Any]) -> OSStatus
    func update(_ query: [String: Any], with attributes: [String: Any]) -> OSStatus
    func copyMatching(_ query: [String: Any]) -> (status: OSStatus, data: Data?)
    func delete(_ query: [String: Any]) -> OSStatus
}

/// The device's Keychain.
public struct SystemKeychain: KeychainBackend {
    public init() {}

    public func add(_ attributes: [String: Any]) -> OSStatus { SecItemAdd(attributes as CFDictionary, nil) }

    public func update(_ query: [String: Any], with attributes: [String: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    public func copyMatching(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    public func delete(_ query: [String: Any]) -> OSStatus { SecItemDelete(query as CFDictionary) }
}
