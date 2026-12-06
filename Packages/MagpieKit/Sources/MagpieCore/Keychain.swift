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
    private let modeSource: @Sendable () -> Mode
    private let backend: any KeychainBackend

    /// A store whose items always live in `mode`.
    public init(service: String, mode: Mode = .local, backend: any KeychainBackend = SystemKeychain()) {
        self.service = service
        self.modeSource = { mode }
        self.backend = backend
    }

    /// Round 32 K1 (D436): a store whose mode is read at every call (the device's "Share sign-ins" choice), so the
    /// stores built once at launch follow a switch made later.
    public init(service: String, backend: any KeychainBackend = SystemKeychain(), mode: @escaping @Sendable () -> Mode) {
        self.service = service
        self.modeSource = mode
        self.backend = backend
    }

    /// The mode the next call uses.
    public var mode: Mode { modeSource() }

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
        let mode = mode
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
        var query = baseQuery(key, mode)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = backend.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return data
    }

    public func remove(_ key: String) throws {
        let status = backend.delete(baseQuery(key, mode))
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
    /// copied nor removed). Missing keys are skipped.
    @discardableResult
    public func move(_ keys: [String], from source: Mode, to target: Mode, removingSource: Bool = true,
                     transform: (String, Data) -> Data? = { $1 },
                     between: () throws -> Void = {}) throws -> MoveResult {
        let from = pinned(to: source), to = pinned(to: target)
        var copies: [(key: String, data: Data)] = []
        for key in keys {
            guard let data = try from.get(key), let copy = transform(key, data) else { continue }
            copies.append((key, copy))
        }
        for copy in copies {
            try to.set(copy.data, for: copy.key)
            guard try to.get(copy.key) == copy.data else { throw KeychainError(status: errSecDecode) }
        }
        try between()
        var leftovers: [String] = []
        if removingSource, source != target {
            for copy in copies {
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

/// Round 32 K1 (D436): a keychain in memory, for tests. Local items belong to this instance (one device); shared
/// (synchronizable) items live in its `Cloud`, which several instances (several devices on one Apple ID) may share.
/// A query without `kSecAttrSynchronizable` sees only local items, as the real Keychain does.
public final class InMemoryKeychain: KeychainBackend, @unchecked Sendable {
    public struct Item: Equatable, Sendable {
        public var data: Data
        public var accessible: String
        public var synchronizable: Bool
    }

    fileprivate struct ItemKey: Hashable {
        var service: String
        var account: String
    }

    /// The iCloud Keychain several in-memory devices share.
    public final class Cloud: @unchecked Sendable {
        fileprivate let lock = NSLock()
        fileprivate var items: [ItemKey: Item] = [:]
        public init() {}
        /// Every shared item's key (tests: what went to iCloud).
        public var accounts: [String] { lock.withLock { items.keys.map(\.account).sorted() } }
        /// Every shared item's data.
        public var contents: [Data] { lock.withLock { items.values.map(\.data) } }
    }

    public let cloud: Cloud
    private let lock = NSLock()
    private var local: [ItemKey: Item] = [:]
    private var _queries: [[String: String]] = []
    private var _failsDeletes = false
    private var _isLocked = false
    private var _writeFailure: (synchronizable: Bool, after: Int)?

    public init(cloud: Cloud = Cloud()) { self.cloud = cloud }

    /// Every query's service, account and synchronizable attribute (if named), as strings.
    public var queries: [[String: String]] { lock.withLock { _queries } }
    /// Deletes fail (`errSecIO`).
    public var failsDeletes: Bool {
        get { lock.withLock { _failsDeletes } }
        set { lock.withLock { _failsDeletes = newValue } }
    }
    /// Every call fails as before first unlock.
    public var isLocked: Bool {
        get { lock.withLock { _isLocked } }
        set { lock.withLock { _isLocked = newValue } }
    }
    /// Writes to the shared (or local) side fail after `after` more succeed.
    public func failsWrites(synchronizable: Bool, after: Int) { lock.withLock { _writeFailure = (synchronizable, after) } }

    /// The stored item, if any.
    public func item(service: String, account: String, synchronizable: Bool) -> Item? {
        let key = ItemKey(service: service, account: account)
        return synchronizable ? cloud.lock.withLock { cloud.items[key] } : lock.withLock { local[key] }
    }

    /// Every local item's key (tests: what stayed on this device).
    public var localAccounts: [String] { lock.withLock { local.keys.map(\.account).sorted() } }

    private enum Side { case local, shared, any }

    private func parse(_ query: [String: Any]) -> (ItemKey, Side) {
        let service = query[kSecAttrService as String] as? String ?? ""
        let account = query[kSecAttrAccount as String] as? String ?? ""
        let raw = query[kSecAttrSynchronizable as String]
        let side: Side
        if let flag = raw as? Bool { side = flag ? .shared : .local }
        else if let text = raw as? String, text == kSecAttrSynchronizableAny as String { side = .any }
        else { side = .local }
        var record = ["service": service, "account": account]
        if let raw { record[kSecAttrSynchronizable as String] = "\(raw)" }
        lock.withLock { _queries.append(record) }
        return (ItemKey(service: service, account: account), side)
    }

    private func read(_ key: ItemKey, _ shared: Bool) -> Item? {
        shared ? cloud.lock.withLock { cloud.items[key] } : lock.withLock { local[key] }
    }

    private func write(_ key: ItemKey, _ shared: Bool, _ item: Item?) {
        if shared { cloud.lock.withLock { cloud.items[key] = item } } else { lock.withLock { local[key] = item } }
    }

    /// Counts a write against `failsWrites`; true when this one fails.
    private func writeFails(_ shared: Bool) -> Bool {
        lock.withLock {
            guard let failure = _writeFailure, failure.synchronizable == shared else { return false }
            if failure.after <= 0 { return true }
            _writeFailure = (failure.synchronizable, failure.after - 1)
            return false
        }
    }

    public func add(_ attributes: [String: Any]) -> OSStatus {
        let (key, side) = parse(attributes)
        if isLocked { return errSecInteractionNotAllowed }
        let shared = side == .shared
        if writeFails(shared) { return errSecIO }
        guard read(key, shared) == nil else { return errSecDuplicateItem }
        guard let data = attributes[kSecValueData as String] as? Data else { return errSecParam }
        let accessible = attributes[kSecAttrAccessible as String] as? String ?? (kSecAttrAccessibleWhenUnlocked as String)
        write(key, shared, Item(data: data, accessible: accessible, synchronizable: shared))
        return errSecSuccess
    }

    public func update(_ query: [String: Any], with attributes: [String: Any]) -> OSStatus {
        let (key, side) = parse(query)
        if isLocked { return errSecInteractionNotAllowed }
        let shared = side == .shared
        guard var item = read(key, shared) else { return errSecItemNotFound }
        if writeFails(shared) { return errSecIO }
        if let data = attributes[kSecValueData as String] as? Data { item.data = data }
        if let accessible = attributes[kSecAttrAccessible as String] as? String { item.accessible = accessible }
        write(key, shared, item)
        return errSecSuccess
    }

    public func copyMatching(_ query: [String: Any]) -> (status: OSStatus, data: Data?) {
        let (key, side) = parse(query)
        if isLocked { return (errSecInteractionNotAllowed, nil) }
        let item: Item? = switch side {
        case .local: read(key, false)
        case .shared: read(key, true)
        case .any: read(key, false) ?? read(key, true)
        }
        guard let item else { return (errSecItemNotFound, nil) }
        return (errSecSuccess, item.data)
    }

    public func delete(_ query: [String: Any]) -> OSStatus {
        let (key, side) = parse(query)
        if isLocked { return errSecInteractionNotAllowed }
        if failsDeletes { return errSecIO }
        var found = false
        for shared in side == .any ? [false, true] : [side == .shared] where read(key, shared) != nil {
            write(key, shared, nil)
            found = true
        }
        return found ? errSecSuccess : errSecItemNotFound
    }
}
