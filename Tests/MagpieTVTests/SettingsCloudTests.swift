#if canImport(MagpieTransfer)
import Foundation
import MagpieCore
import MagpieTransfer
import Testing
import TVCore
@testable import Magpie

/// Round 32 T4 (owner, 2026-12-06): the TV reads C1's snapshots (D481) from an in-memory store; never iCloud.
@Suite struct SettingsCloudTests {
    /// The newest usable iPhone or iPad snapshot is offered with its Wi-Fi quality; an empty store offers nothing; only a
    /// newer Magpie's says so. The account choices match only the account they were made on.
    @Test func readsTheNewestSnapshotFromTheShelf() async throws {
        let empty = TVSettingsCloudSource(cloud: MemorySettingsCloud())
        guard case .none = await empty.newest() else { Issue.record("an empty store offers nothing"); return }

        var playback = PlaybackPreferences.defaultValue
        playback.wifi = .opusHigh
        let scope = TVAccountScope.scope(base: URL(string: "https://music.example")!, username: "jordan", source: .navidrome)
        let account = AccountChoices(key: SnapshotAccountKey(accountScope: scope), playlistShow: "yours", findsLibrary: 7)
        let cloud = MemorySettingsCloud()
        let shelf = SnapshotShelf(cloud: cloud)
        let old = SnapshotRecord(at: Date(timeIntervalSince1970: 1_800_000_000), device: .iPad, body: SettingsSnapshot())
        let new = SnapshotRecord(at: Date(timeIntervalSince1970: 1_800_000_100), device: .iPhone,
                                 body: SettingsSnapshot(playback: playback, account: account))
        #expect(shelf.publish(old, installId: "11111111-1111-1111-1111-111111111111"))
        #expect(shelf.publish(new, installId: "22222222-2222-2222-2222-222222222222"))

        guard case .offer(let found) = await TVSettingsCloudSource(cloud: cloud).newest() else {
            Issue.record("the newest snapshot is offered"); return
        }
        #expect(found.device == "iPhone")
        let mapped = TVSettingsMapping.map(found.values, accountScope: scope)
        #expect(mapped.streamingQuality == .opusHigh)
        #expect(mapped.account?.findsLibrary == 7)
        let other = TVAccountScope.scope(base: URL(string: "https://music.example")!, username: "sam", source: .navidrome)
        #expect(TVSettingsMapping.map(found.values, accountScope: other).account == nil)
    }
}
#endif
