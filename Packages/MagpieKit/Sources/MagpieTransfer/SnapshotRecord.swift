import Foundation
import MagpieCore

/// Round 32 C1 (owner, 2026-12-06): the device a snapshot came from (plan §7.1). A TV never publishes.
public enum SnapshotDevice: String, CaseIterable, Sendable {
    case iPhone, iPad
}

/// Round 32 C1 (owner, 2026-12-06): one install's snapshot as kept under its key (plan §7.1, D430):
/// `{ "v": 1, "at": <ms>, "device": "iPhone" | "iPad", "body": <snapshot> }`. At most 256 KB, read with bounded
/// nesting, unknown fields ignored, a newer version refused (`SnapshotCopy.newerVersion`).
public struct SnapshotRecord: Hashable, Sendable {
    public static let version = 1
    public static let maxBytes = 256 * 1024
    /// Milliseconds since 1970 up to the year 3000: anything else isn't a time this record was written.
    static let atRange: ClosedRange<Int64> = 0...32_503_680_000_000

    public var at: Date
    public var device: SnapshotDevice
    public var body: SettingsSnapshot

    public init(at: Date, device: SnapshotDevice, body: SettingsSnapshot) {
        self.at = at
        self.device = device
        self.body = body
    }

    /// The bytes to keep, sorted keys; nil (nothing is written) when they'd be over `maxBytes`.
    public func encoded(maxBytes: Int = SnapshotRecord.maxBytes) -> Data? {
        guard let body = body.jsonObject() else { return nil }
        // Fix round 1 (review M2): a time that isn't finite, or past any Int64 of milliseconds, writes 0; never a trap.
        let raw = (at.timeIntervalSince1970 * 1000).rounded()
        let ms = raw.isFinite ? Int64(exactly: raw) : nil
        let object: [String: Any] = ["v": Self.version, "at": ms.flatMap { Self.atRange.contains($0) ? $0 : nil } ?? 0,
                                     "device": device.rawValue, "body": body]
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              data.count <= maxBytes else { return nil }
        return data
    }

    /// Fix round 2 (N1): the time a record was written, from its first bytes alone: records are written with sorted
    /// keys, so they start `{"at":<ms>,`. nil when the record doesn't start that way, or the time isn't one.
    public static func peekAt(_ data: Data) -> Date? {
        let prefix = Array("{\"at\":".utf8)
        guard data.count > prefix.count, data.prefix(prefix.count).elementsEqual(prefix) else { return nil }
        var ms: Int64 = 0, digits = 0
        for byte in data.dropFirst(prefix.count).prefix(20) {
            if byte == UInt8(ascii: ",") { break }
            guard (48...57).contains(byte), digits < 16 else { return nil }
            ms = ms * 10 + Int64(byte - 48)
            digits += 1
        }
        guard digits > 0, atRange.contains(ms) else { return nil }
        return Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    /// Reads a kept record: refused over `maxBytes` or past the nesting limit, unreadable without a version, a time and
    /// a known device, newer (with its device and time, for the list) when its version is above this build's.
    public static func read(_ data: Data) -> SnapshotReading {
        guard data.count <= maxBytes else { return .refused(.oversize) }
        guard let top = JSONNesting.object(with: data) as? [String: Any],
              let version = SnapshotValue.int(top["v"]), version >= 1 else { return .refused(.unreadable) }
        let device = (top["device"] as? String).flatMap(SnapshotDevice.init(rawValue:))
        let at = SnapshotValue.int(top["at"]).flatMap { Int64(exactly: $0) }.flatMap { atRange.contains($0) ? $0 : nil }
            .map { Date(timeIntervalSince1970: Double($0) / 1000) }
        if version > Self.version { return .newer(device: device, at: at) }
        guard let device, let at, let body = top["body"] as? [String: Any] else { return .refused(.unreadable) }
        return .ready(SnapshotRecord(at: at, device: device, body: SettingsSnapshot(jsonObject: body)))
    }
}

/// What reading a kept record gave.
public enum SnapshotReading: Hashable, Sendable {
    case ready(SnapshotRecord)
    /// From a newer Magpie: never applied; listed with `SnapshotCopy.newerVersion`.
    case newer(device: SnapshotDevice?, at: Date?)
    case refused(SnapshotRefusal)

    public var record: SnapshotRecord? {
        if case .ready(let record) = self { record } else { nil }
    }
}

public enum SnapshotRefusal: Hashable, Sendable {
    /// Over `SnapshotRecord.maxBytes`.
    case oversize
    /// Not a record this build can read (not JSON, too deep, no version, time or known device, no body).
    case unreadable
}

/// Round 32 C1 (owner, 2026-12-06): the transfer's words that live with the format (plan §7.1).
public enum SnapshotCopy {
    public static let newerVersion = "These settings come from a newer Magpie. Update Magpie here first."
}
