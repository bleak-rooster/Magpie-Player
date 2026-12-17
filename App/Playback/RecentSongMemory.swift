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
