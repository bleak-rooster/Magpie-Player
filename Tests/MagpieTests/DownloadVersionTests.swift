import Foundation
import MagpieCore
import Playback
import Testing
@testable import Magpie

/// Round 30 B (owner item 2b, D405): asking to download a song whose copy on the phone is a cached one at another
/// quality fetches the Settings download quality as its own version, stored first, never swapped under the player.
@MainActor @Suite(.serialized) final class DownloadVersionTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "DownloadVersionTests-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: tmp) }

    /// Offline, as the app's `isOffline` answers it (a box: the manager may outlive the test).
    @MainActor final class Flag { var on = false }
    let offline = Flag()

    func makeManager(quality: StreamQuality = .original) async -> (DownloadManager, FakeFetcher) {
        var prefs = DownloadPreferences.defaultValue
        prefs.quality = quality
        let fetcher = FakeFetcher(directory: tmp.appending(path: "fetched"))
        let manager = DownloadManager(
            store: AudioStore(root: tmp, scope: "abc"), fetcher: fetcher, network: FakeNetwork(.wifi),
            preferences: { prefs },
            url: { song, q in URL(string: "https://music.example/rest/stream?id=\(song.id)&format=\(q.format)")! },
            coverURL: { _ in nil }, isOffline: { [offline] in offline.on })
        await manager.start()
        return (manager, fetcher)
    }

    func songs(_ ids: String...) -> [Song] {
        ids.map { Song(id: $0, title: "T\($0)", artist: "A", album: "Album", albumId: "a1", duration: 200, suffix: "mp3") }
    }

    func fetches(_ f: FakeFetcher, _ id: String, format: String) -> Int {
        f.urls.count { $0.query?.contains("id=\(id)&") == true && $0.query?.contains("format=\(format)") == true }
    }

    func exists(_ m: DownloadManager, _ fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: m.storeDirectory.appending(path: fileName).path)
    }

    @Test func downloadOfACachedSongFetchesTheDownloadQuality() async throws {
        let (m, f) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        let old = try #require(await m.store.entry(songId: "c1"))
        #expect(old.kind == .cache && old.quality == .mp3Low)
        m.download(songs("c1"), reason: .song); await m.settled()
        #expect(fetches(f, "c1", format: "raw") == 1, "fetched again at the download quality")
        let entry = try #require(await m.store.entry(songId: "c1"))
        #expect(entry.kind == .download && entry.quality == .original && entry.reasons == [.song])
        #expect(m.status(for: ["c1"]) == .downloaded && m.localQualities["c1"] == .original)
        #expect(await eventually { !self.exists(m, old.fileName) }, "the cached copy goes once nothing holds it")
    }

    @Test func sameQualityPromotes() async throws {
        let (m, f) = await makeManager(quality: .mp3Low)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        let count = f.urls.count
        m.download(songs("c1"), reason: .song); await m.settled()
        #expect(f.urls.count == count, "the cached copy is already at the download quality: no fetch")
        let entry = try #require(await m.store.entry(songId: "c1"))
        #expect(entry.kind == .download && entry.quality == .mp3Low)
    }

    @Test func alreadyDownloadedOnlyGainsTheReason() async throws {
        let (m, f) = await makeManager(quality: .mp3Low)
        m.download(songs("d1"), reason: .song); await m.settled()
        #expect(f.urls.count == 1)
        m.cancelAll()
        // The setting changes afterwards: a download keeps its quality (Re-download in this format changes it).
        let (m2, f3) = await makeManager(quality: .original)
        let count = f3.urls.count
        m2.download(songs("d1"), reason: .album("a1")); await m2.settled()
        #expect(f3.urls.count == count, "no fetch")
        let entry = try #require(await m2.store.entry(songId: "d1"))
        #expect(entry.quality == .mp3Low && entry.reasons == [.song, .album("a1")])
    }

    @Test func notSwappedUnderThePlayer() async throws {
        let (m, _) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        let old = try #require(await m.store.entry(songId: "c1"))
        var playing = true
        m.isSongInUse = { $0 == "c1" && playing }
        m.download(songs("c1"), reason: .song); await m.settled()
        #expect(await m.store.entry(songId: "c1")?.quality == .original, "the download is stored")
        #expect(exists(m, old.fileName), "the file the player holds stays while it holds it")
        playing = false
        m.applyCacheSwap(target: .original)   // the queue moved on
        await m.settled()
        #expect(!exists(m, old.fileName), "gone once the player let go")
    }

    @Test func storedBeforeTheOldGoes() async throws {
        let (m, _) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        let old = try #require(await m.store.entry(songId: "c1"))
        let gate = StoreGate(["c1"])
        m.beforeStoreForTesting = { await gate.pass($0) }
        m.download(songs("c1"), reason: .song)
        #expect(await eventually { gate.isWaiting("c1") })
        // Fix round 1 (I3): the cached copy is already the download while the new copy arrives, and still plays.
        let kept = try #require(await m.store.entry(songId: "c1"))
        #expect(kept.kind == .download && kept.quality == .mp3Low && kept.fileName == old.fileName)
        #expect(exists(m, old.fileName))
        gate.release("c1")
        await m.settled()
        let new = try #require(await m.store.entry(songId: "c1"))
        #expect(new.kind == .download && new.quality == .original && exists(m, new.fileName))
    }

    /// Fix round 1 (I3, controller ruling): offline, Download keeps the cached copy as the download at once, so cache
    /// upkeep can't take it; back online it is replaced at the download quality.
    @Test func offlineDownloadKeepsTheCopyThenReplacesIt() async throws {
        let (m, f) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        offline.on = true
        m.networkChanged()
        m.download(songs("c1"), reason: .song); await m.settled()
        let kept = try #require(await m.store.entry(songId: "c1"))
        #expect(kept.kind == .download && kept.quality == .mp3Low && kept.reasons == [.song], "kept as the download at once")
        try await m.store.evictCache(limit: 0, protecting: [])   // cache upkeep over the limit
        #expect(await m.store.entry(songId: "c1")?.kind == .download, "still on the phone")
        #expect(fetches(f, "c1", format: "raw") == 0, "nothing fetched offline")
        offline.on = false
        m.networkChanged(); await m.settled()
        let replaced = try #require(await m.store.entry(songId: "c1"))
        #expect(replaced.kind == .download && replaced.quality == .original && replaced.reasons == [.song])
        #expect(fetches(f, "c1", format: "raw") == 1)
        #expect(await eventually { !self.exists(m, kept.fileName) })
    }

    /// Fix round 2 (R1): the upgrade survives a relaunch: it is kept in pending.json and fetched once back online.
    @Test func upgradeSurvivesARelaunch() async throws {
        let (m, f) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        offline.on = true
        m.networkChanged()
        m.download(songs("c1"), reason: .song); await m.settled()
        #expect(await m.store.entry(songId: "c1")?.quality == .mp3Low)
        #expect(fetches(f, "c1", format: "raw") == 0)
        // Magpie quits here; the second manager reads the same store and pending.json.
        let (again, f2) = await makeManager(quality: .original)   // same store
        offline.on = false
        again.networkChanged(); await again.settled()
        #expect(fetches(f2, "c1", format: "raw") == 1, "fetched once after the relaunch")
        let entry = try #require(await again.store.entry(songId: "c1"))
        #expect(entry.kind == .download && entry.quality == .original && entry.reasons == [.song])
        #expect(again.jobs.isEmpty)
    }

    /// Fix round 2 (R2): Remove download drops the waiting upgrade: nothing is fetched and nothing fails.
    @Test func removeDropsTheUpgrade() async throws {
        let (m, f) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        offline.on = true
        m.networkChanged()
        m.download(songs("c1"), reason: .song); await m.settled()
        #expect(m.jobs.contains { $0.songId == "c1" && $0.kind == .replace })
        await m.remove(songIds: ["c1"])
        #expect(m.status(for: ["c1"]) == .none)
        #expect(!m.jobs.contains { $0.songId == "c1" }, "its upgrade went with it")
        offline.on = false
        m.networkChanged(); await m.settled()
        #expect(fetches(f, "c1", format: "raw") == 0 && m.failed.isEmpty)
        #expect(await m.store.entry(songId: "c1") == nil)
    }

    /// Fix round 2 (R2): an upgrade whose song went another way (the store no longer has it) ends with no fetch.
    @Test func upgradeOfAGoneSongEndsQuietly() async throws {
        let (m, f) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        offline.on = true
        m.networkChanged()
        m.download(songs("c1"), reason: .song); await m.settled()
        try await m.store.removeReason(.song, songIds: ["c1"])   // gone behind the manager's back
        offline.on = false
        m.networkChanged(); await m.settled()
        #expect(fetches(f, "c1", format: "raw") == 0 && m.failed.isEmpty && m.jobs.isEmpty)
    }

    /// Fix round 2 (m1): a waiting upgrade isn't listed in Downloading now, so it never shows Keep Magpie open.
    @Test func waitingUpgradeShowsNoKeepOpen() async throws {
        let (m, _) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        offline.on = true
        m.networkChanged()
        m.download(songs("c1"), reason: .song); await m.settled()
        #expect(m.jobs.contains { $0.kind == .replace } && m.activity.isEmpty)
        #expect(!m.hasActiveDownloads && !m.showsKeepOpen)
    }

    /// Fix round 3 (R3): a removal for another reason (the favourite going) never drops the owner's own Download
    /// upgrade: it is still queued, and fetched at the download quality once online.
    @Test func anotherReasonsRemovalKeepsTheUpgrade() async throws {
        let (m, f) = await makeManager(quality: .original)
        m.preDownload(songs("c1"), quality: .mp3Low); await m.settled()
        offline.on = true
        m.networkChanged()
        m.download(songs("c1"), reason: .song); await m.settled()
        m.download(songs("c1"), reason: .favourites); await m.settled()   // favourited too
        #expect(await m.store.entry(songId: "c1")?.reasons == [.song, .favourites])
        await m.remove(.favourites, songIds: ["c1"])   // unfavourited
        #expect(m.jobs.contains { $0.songId == "c1" && $0.kind == .replace }, "the upgrade is still queued")
        offline.on = false
        m.networkChanged(); await m.settled()
        #expect(fetches(f, "c1", format: "raw") == 1)
        let entry = try #require(await m.store.entry(songId: "c1"))
        #expect(entry.quality == .original && entry.reasons == [.song])
    }
}
