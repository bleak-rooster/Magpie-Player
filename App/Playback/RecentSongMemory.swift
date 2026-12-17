import AudioMuseKit
import Foundation
import MagpieCore
import os

/// Round 41 A4 (owner, 2026-12-16: "This may require memory of the prior songs in order to allow a clean flow of music
/// selection."; plan decision 20; D618): the songs started lately, oldest first, so keep playing doesn't line one up again
/// soon. At most 200 and for 24 hours (`KeepPlayingPlan`); song ids and times only.
struct RecentSongMemory: Equatable {
    private(set) var plays: [KeepPlayingPlan.Play] = []

    init(_ plays: [KeepPlayingPlan.Play] = [], now: Date) {
        self.plays = plays
        trim(now)
    }

    /// `id` started at `now`.
    mutating func note(_ id: String, now: Date) {
        plays.append(.init(id: id, at: now))
        trim(now)
    }

    private mutating func trim(_ now: Date) {
        plays.removeAll { now.timeIntervalSince($0.at) > KeepPlayingPlan.rememberedFor }
        if plays.count > KeepPlayingPlan.remembered { plays.removeFirst(plays.count - KeepPlayingPlan.remembered) }
    }
}

/// The memory on disk: one small file per account beside the flow plays (`FlowPlaysStore`), so sign-out removes it with
/// them (`HomeShelfCache.removeAll`). Excluded from backup.
struct RecentSongStore {
    let url: URL

    private struct Row: Codable {
        var id: String
        var at: Date
    }

    init(root: URL, scope: String) {
        url = HomeShelfCache.directory(root: root).appending(path: "\(scope).recentsongs.json")
    }

    /// The saved songs; none when there is no file or it doesn't read. Bounded whatever the file says.
    func load(now: Date) -> RecentSongMemory {
        guard let data = try? Data(contentsOf: url), data.count <= HomeShelfCache.maxBytes,
              let rows = try? JSONDecoder().decode([Row].self, from: data) else { return RecentSongMemory(now: now) }
        return RecentSongMemory(rows.map { .init(id: $0.id, at: $0.at) }, now: now)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }

    func save(_ memory: RecentSongMemory) {
        do {
            try AtomicFile.write(memory.plays.map { Row(id: $0.id, at: $0.at) }, to: url)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var saved = url
            try saved.setResourceValues(values)
        } catch {
            Log.logger("playback").error("cannot save the recent songs: \(Log.category(of: error), privacy: .public)")
        }
    }
}

/// Round 41 A4 fix round 1 (M4; D618): the memory's writes, off the main actor and in order. `stop` (sign-out, just before the
/// folder is removed) drops those still waiting and waits out one under way, so none brings the file back.
final class RecentSongWriter: Sendable {
    let queue = DispatchQueue(label: "magpie.recent-songs", qos: .utility)
    /// The write itself (tests watch it).
    let write = OSAllocatedUnfairLock<@Sendable (RecentSongMemory, RecentSongStore) -> Void>(initialState: { $1.save($0) })
    /// Bumped by `stop`; held through each write.
    private let turn = OSAllocatedUnfairLock(initialState: 0)

    func save(_ memory: RecentSongMemory, to store: RecentSongStore) {
        let mine = turn.withLock { $0 }
        queue.async { [self] in
            let write = write.withLock { $0 }
            turn.withLock { if $0 == mine { write(memory, store) } }
        }
    }

    func stop() { turn.withLock { $0 += 1 } }

    /// Tests: everything asked so far is written.
    func flush() async { await withCheckedContinuation { done in queue.async { done.resume() } } }
}
