import Foundation
import MagpieCore
import os

/// Round 32 T4 (owner, 2026-12-06): plays the TV couldn't send yet, kept in its own UserDefaults (PD17; D479). At most
/// `limit` (the oldest go first), metadata only (the song's id and library, when it was heard, which account), never a
/// credential or an address. A damaged or oversized saved list reads as empty.
public final class TVPendingPlays: Sendable {
    public static let key = "magpie.tv.pendingPlays"
    public static let limit = 200
    /// Far more than 200 entries need; anything larger is refused unread.
    public static let maxBytes = 256 * 1024

    public struct Entry: Codable, Hashable, Sendable {
        public var songId: String
        public var libraryId: Int?
        public var listenedAt: Date
        /// The account's scope (`TVAccountScope`, a hash): a play is sent only on the account it was heard on.
        public var account: String

        public init(songId: String, libraryId: Int?, listenedAt: Date, account: String) {
            self.songId = songId; self.libraryId = libraryId; self.listenedAt = listenedAt; self.account = account
        }

        /// The song as far as the find check needs it (D29 again at send time).
        var song: Song { Song(id: songId, title: "", artist: "", album: "", duration: 0, libraryId: libraryId) }
    }

    nonisolated(unsafe) private let defaults: UserDefaults
    private let lock: OSAllocatedUnfairLock<[Entry]>

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        lock = OSAllocatedUnfairLock(initialState: Self.read(defaults))
    }

    /// Oldest first.
    public var all: [Entry] { lock.withLock { $0 } }

    public func append(_ entry: Entry) {
        lock.withLock { items in
            items.append(entry)
            if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
            save(items)
        }
    }

    public func remove(_ sent: [Entry]) {
        guard !sent.isEmpty else { return }
        lock.withLock { items in
            var left = sent
            items.removeAll { entry in
                guard let i = left.firstIndex(of: entry) else { return false }
                left.remove(at: i)
                return true
            }
            save(items)
        }
    }

    /// Keeps only `account`'s plays (another account signed in, or signed out with nil).
    public func keepOnly(account: String?) {
        lock.withLock { items in
            let kept = items.filter { $0.account == account }
            guard kept.count != items.count else { return }
            items = kept
            save(items)
        }
    }

    private func save(_ items: [Entry]) {
        if items.isEmpty { defaults.removeObject(forKey: Self.key); return }
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: Self.key)
    }

    private static func read(_ defaults: UserDefaults) -> [Entry] {
        guard let data = defaults.data(forKey: key), data.count <= maxBytes,
              let items = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return Array(items.suffix(limit))
    }
}
