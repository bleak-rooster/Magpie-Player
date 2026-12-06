import Foundation

/// Round 32 C1 (owner, 2026-12-06, Q1: "yes, settings only"): where the settings snapshot is kept (plan §7.1, D429).
/// The system's iCloud key-value store in the app; `MemorySettingsCloud` under hosted and UI tests; `FakeSettingsCloud`
/// in package tests. Values are the snapshot records' bytes, one key per publishing install.
public protocol SettingsCloud: AnyObject, Sendable {
    func data(forKey key: String) -> Data?
    /// nil removes the key.
    func setData(_ data: Data?, forKey key: String)
    /// Every key the store holds now.
    func keys() -> [String]
    /// Asks the store to exchange with iCloud soon (the system decides when).
    func synchronize()
    /// Fix round 1 (task review M1): calls `handler` whenever another device's change arrives; keep the token to keep
    /// watching.
    func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject
}

/// Round 32 C1 (D429): the iCloud key-value store (`com.apple.developer.ubiquity-kvstore-identifier`). This file is
/// the only one in the app or the package that names it (`scripts/check-writes.sh` pins that): Magpie never names or
/// calls an Apple address; the system carries the store. Plan decision 11 still bans every direct Deezer or Apple
/// media call; Q1 narrowed it to music media for this store, which holds settings only (PD19).
public final class UbiquitousSettingsCloud: SettingsCloud, @unchecked Sendable {
    // @unchecked: NSUbiquitousKeyValueStore is documented as safe to use from any thread.
    private let store: NSUbiquitousKeyValueStore

    public init() { store = NSUbiquitousKeyValueStore.default }

    public func data(forKey key: String) -> Data? { store.data(forKey: key) }

    public func setData(_ data: Data?, forKey key: String) {
        if let data { store.set(data, forKey: key) } else { store.removeObject(forKey: key) }
    }

    public func keys() -> [String] { Array(store.dictionaryRepresentation.keys) }

    public func synchronize() { store.synchronize() }

    public func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject {
        ExternalChangeToken(NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: nil) { _ in handler() })
    }
}

/// Stops watching when released.
final class ExternalChangeToken: @unchecked Sendable {
    private let observer: any NSObjectProtocol
    init(_ observer: any NSObjectProtocol) { self.observer = observer }
    deinit { NotificationCenter.default.removeObserver(observer) }
}
