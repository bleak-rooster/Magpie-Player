import Foundation
import MagpieCore
import Security

/// Round 32 K1 (D436; fix round 1 TR-M4: moved here from MagpieCore): a keychain in memory, for tests. Local items belong to this instance (one device); shared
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
    private var _failsReads = false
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
    /// K1 fix round 2 (N2): reads fail with an error other than "locked" (`errSecIO`).
    public var failsReads: Bool {
        get { lock.withLock { _failsReads } }
        set { lock.withLock { _failsReads = newValue } }
    }
    /// The next write to the shared (or local) side after `after` more succeed fails (once).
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
            if failure.after <= 0 { _writeFailure = nil; return true }   // one write fails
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
        if failsReads { return (errSecIO, nil) }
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
