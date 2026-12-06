import Foundation
import MagpieTransfer
import TVCore

/// Round 32 T4 (owner, 2026-12-06): the TV reads the snapshots iPhones and iPads leave in iCloud's key-value store,
/// through C1's `SnapshotShelf` (plan §7.1; D481). Only reads: a TV never publishes. The newest usable snapshot is
/// offered; when only a newer Magpie's is there, it says so. `MagpieTransfer` is linked into the TV by `project.yml`'s
/// Round 32 T4 hook line (it links MagpieCore alone, so the TV stays free of writers, PD10).
struct TVSettingsCloudSource: TVSnapshotSource {
    let cloud: any SettingsCloud

    func newest() async -> TVSnapshotLookup {
        cloud.synchronize()
        // The TV has no install id of its own: a key that can't be one excludes nothing.
        let entries = SnapshotShelf(cloud: cloud).entries(excluding: "")
        if let entry = entries.first(where: { $0.record != nil }), let record = entry.record {
            return .offer(TVSnapshotOffer(device: record.device.rawValue, at: record.at, values: Self.values(record.body)))
        }
        if let newer = entries.first(where: \.isNewer) { return .newer(device: newer.device?.rawValue ?? "iPhone") }
        return .none
    }

    func observeChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject? {
        cloud.observeExternalChanges(handler)
    }

    /// One field for each `SettingsSnapshot` field the TV uses (D481).
    static func values(_ snapshot: SettingsSnapshot) -> TVSnapshotValues {
        TVSnapshotValues(
            playback: snapshot.playback, layout: snapshot.layout, genres: snapshot.genres, scrobbling: snapshot.scrobbling,
            countPlays: snapshot.countPlays, character: snapshot.character, accent: snapshot.accent,
            account: snapshot.account.map { choices in
                TVAccountValues(matches: { choices.key.matches(accountScope: $0) }, playlistShow: choices.playlistShow,
                                mainLibrary: choices.mainLibrary, findsLibrary: choices.findsLibrary)
            })
    }
}
