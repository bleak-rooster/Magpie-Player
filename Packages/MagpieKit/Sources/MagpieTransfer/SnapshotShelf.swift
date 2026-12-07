import Foundation
import Synchronization

/// Round 32 C1 (owner, 2026-12-06): the snapshots in a `SettingsCloud`, one key per publishing install,
/// `v1.settings.<install id>` (plan §7.1, D430). This install's own key is written and withdrawn here; the others are
/// listed, newest first, by device and time. A key of a later scheme (`v2.settings.…`) is listed as newer, never read.
public struct SnapshotShelf: Sendable {
    public static let keyPrefix = "v1.settings."
    /// At most this many snapshots are listed, newest first.
    public static let maxEntries = 16
    /// At most this many keys are read for a list: the most the store can hold (1,024 keys, 1 MB in all), so the
    /// newest is never missed.
    static let maxKeysRead = 1_024

    let cloud: any SettingsCloud

    public init(cloud: any SettingsCloud) { self.cloud = cloud }

    /// The key for an install id: 8 to 64 ASCII letters, digits and dashes (a UUID), else none.
    public static func key(installId: String) -> String? {
        guard (8...64).contains(installId.utf8.count),
              installId.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 })
        else { return nil }
        return keyPrefix + installId
    }

    /// Writes this install's record; false (nothing written) for a bad install id or a record over the cap.
    @discardableResult
    public func publish(_ record: SnapshotRecord, installId: String) -> Bool {
        guard let key = Self.key(installId: installId), let data = record.encoded() else { return false }
        cloud.setData(data, forKey: key)
        return true
    }

    /// Removes this install's record (sharing turned off).
    public func withdraw(installId: String) {
        guard let key = Self.key(installId: installId) else { return }
        cloud.setData(nil, forKey: key)
    }

    /// This install's record as kept, if it reads.
    public func ownRecord(installId: String) -> SnapshotRecord? {
        guard let key = Self.key(installId: installId), let data = cloud.data(forKey: key) else { return nil }
        return SnapshotRecord.read(data).record
    }

    /// The other installs' snapshots that read (or are newer), newest first; unreadable ones aren't listed.
    public func entries(excluding installId: String) -> [SnapshotEntry] { listing(excluding: installId).entries }

    /// Fix round 2 (N1): at most this many records are decoded for a list (the newest by their peeked time).
    public static let maxDecoded = 4 * maxEntries

    /// The other installs' snapshots and how many records were decoded. Every key's time is peeked from the record's
    /// first bytes (`SnapshotRecord.peekAt`); only the newest `maxDecoded` are decoded (those that can't be peeked
    /// last), so a crowded store costs little more than reading its bytes.
    func listing(excluding installId: String) -> (entries: [SnapshotEntry], decoded: Int) {
        let own = Self.key(installId: installId)
        let keys = cloud.keys().filter { $0 != own && Self.schemeVersion(of: $0) != nil }.sorted().prefix(Self.maxKeysRead)
        let peeked: [(key: String, data: Data, at: Date?)] = keys.compactMap { key in
            guard let data = cloud.data(forKey: key) else { return nil }
            return (key, data, SnapshotRecord.peekAt(data))
        }
        let chosen = peeked.sorted { ($0.at ?? .distantPast, $0.key) > ($1.at ?? .distantPast, $1.key) }.prefix(Self.maxDecoded)
        var entries: [SnapshotEntry] = []
        for item in chosen {
            guard let version = Self.schemeVersion(of: item.key) else { continue }
            var reading = SnapshotRecord.read(item.data)
            if version > 1, case .ready(let record) = reading { reading = .newer(device: record.device, at: record.at) }
            switch reading {
            case .ready, .newer: entries.append(SnapshotEntry(id: item.key, reading: reading))
            case .refused: continue
            }
        }
        let listed = entries.sorted { ($0.at ?? .distantPast, $0.id) > ($1.at ?? .distantPast, $1.id) }.prefix(Self.maxEntries)
        return (Array(listed), chosen.count)
    }

    /// Fix round 1 (security L2): takes one listed snapshot out of iCloud (Settings › Your settings › Remove). Only a
    /// snapshot key is ever removed.
    public func remove(_ entry: SnapshotEntry) {
        guard Self.schemeVersion(of: entry.id) != nil else { return }
        cloud.setData(nil, forKey: entry.id)
    }

    /// Round 33 S1 (owner, 2026-12-08, R1): Settings › Your settings › "Replace iCloud's settings with this iPhone's"
    /// takes every other install's snapshot out of iCloud, listed or not (a newer Magpie's, an unreadable one, one past
    /// the listing's cap), so the store holds this install's only. Only snapshot keys are removed; a bad install id
    /// removes nothing. Returns how many were removed (D501).
    @discardableResult
    public func removeOthers(excluding installId: String) -> Int {
        guard let own = Self.key(installId: installId) else { return 0 }
        let others = cloud.keys().filter { $0 != own && Self.schemeVersion(of: $0) != nil }
        for key in others { cloud.setData(nil, forKey: key) }
        return others.count
    }

    /// The newest snapshot that can be used (the one offered).
    public func newest(excluding installId: String) -> SnapshotEntry? {
        entries(excluding: installId).first { $0.record != nil }
    }

    /// `n` for a key `v<n>.settings.<install id>`, else nil (a key that isn't a snapshot's).
    static func schemeVersion(of key: String) -> Int? {
        guard key.hasPrefix("v"), let dot = key.firstIndex(of: ".") else { return nil }
        let digits = key[key.index(after: key.startIndex)..<dot]
        let rest = key[dot...]
        guard (1...4).contains(digits.count), digits.allSatisfy(\.isASCII), let n = Int(digits), n >= 1,
              rest.hasPrefix(".settings."), rest.count > ".settings.".count else { return nil }
        return n
    }
}

/// One listed snapshot.
public struct SnapshotEntry: Identifiable, Hashable, Sendable {
    /// The key it is kept under.
    public let id: String
    public let reading: SnapshotReading

    public var record: SnapshotRecord? { reading.record }
    public var isNewer: Bool { if case .newer = reading { true } else { false } }

    public var device: SnapshotDevice? {
        switch reading {
        case .ready(let record): record.device
        case .newer(let device, _): device
        case .refused: nil
        }
    }

    public var at: Date? {
        switch reading {
        case .ready(let record): record.at
        case .newer(_, let at): at
        case .refused: nil
        }
    }
}

/// Round 32 C1 (D429): a store in memory, for the app under hosted and UI tests (`-MagpieSettingsCloudFake YES`), so
/// tests never reach iCloud.
public final class MemorySettingsCloud: SettingsCloud {
    private let values: Mutex<[String: Data]>

    public init(_ values: [String: Data] = [:]) { self.values = Mutex(values) }

    public func data(forKey key: String) -> Data? { values.withLock { $0[key] } }

    public func setData(_ data: Data?, forKey key: String) { values.withLock { $0[key] = data } }

    public func keys() -> [String] { values.withLock { $0.keys.sorted() } }

    public func synchronize() {}

    /// Nothing arrives from elsewhere.
    public func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject { NSObject() }
}
