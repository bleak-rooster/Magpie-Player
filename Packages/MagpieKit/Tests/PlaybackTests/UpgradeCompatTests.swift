import Foundation
import MagpieCore
import Testing
@testable import Playback

/// Round 30 C (owner, 2026-11-30, item 3: "When the app is updated, none of the downloaded music, cached music or
/// artworks should be lost"): build 31's files, written by f317b13's encoders into `Tests/Fixtures/compat-b31` (see
/// `UpgradeKeepsEverythingAppTests.writeFixtures` in the app's tests), still read in this build: the index, every
/// sidecar alone (an index that doesn't read is rebuilt from them), the playlists, the offline records, the lyrics, the
/// saved covers and the preference areas (D409). A format change ships a migration and a new fixture folder; this one
/// is never rewritten to make a later build pass.
@Suite final class UpgradeCompatTests {
    static let scope = "26c7e64d5f9fb2b890f2ca18"
    static let fixedDate = Date(timeIntervalSince1970: 1_795_000_000)
    static var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/compat-b31", directoryHint: .isDirectory)
    }

    let tmp = FileManager.default.temporaryDirectory.appending(path: "UpgradeCompatTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.fixtures.appending(path: "Magpie"), to: tmp.appending(path: "Magpie"))
    }

    deinit { try? FileManager.default.removeItem(at: tmp) }

    var scopeFolder: URL { tmp.appending(path: "Magpie/Audio/\(Self.scope)") }

    func opened() async -> AudioStore {
        let store = AudioStore(root: tmp, scope: Self.scope)
        await store.load()
        return store
    }

    func expectBuild31Entries(_ store: AudioStore) async throws {
        let entries = Dictionary(uniqueKeysWithValues: await store.entries().map { ($0.songId, $0) })
        #expect(entries.keys.sorted() == ["s-1", "s-2", "s-3", "s-4", "s-5"])
        let first = try #require(entries["s-1"])
        #expect(first.kind == .download && first.quality == .original)
        #expect(first.reasons == [.album("al-1"), .playlist("p-1")])
        #expect(first.downloadedAt == Self.fixedDate)
        #expect(first.metadata.title == "Song 1" && first.metadata.artist == "Sam" && first.metadata.albumId == "al-1")
        #expect(first.metadata.albumSongCount == 3 && first.metadata.albumCoverArtId == "al-1")
        #expect(first.metadata.replayGain?.trackGain == -6.5 && first.metadata.samplingRate == 44_100 && first.metadata.bitDepth == 16)
        let single = try #require(entries["s-4"])
        #expect(single.quality == .aacHigh && single.reasons == [.song, .favourites, .playlist("p-1")])
        let cached = try #require(entries["s-5"])
        #expect(cached.kind == .cache && cached.quality == .mp3Medium && cached.reasons.isEmpty && cached.lastPlayed == Self.fixedDate)
        let files = await store.localFiles()
        #expect(files.count == 5)
        for (id, url) in files { #expect(FileManager.default.fileExists(atPath: url.path), "\(id)'s file is found by its name") }
    }

    @Test func indexReads() async throws {
        let store = await opened()
        try await expectBuild31Entries(store)
        let usage = await store.usage()
        #expect(usage.downloadBytes > 0 && usage.cacheBytes > 0)
    }

    /// The index lost (or unreadable): every song comes back from its sidecar alone.
    @Test func sidecarsAloneRead() async throws {
        try FileManager.default.removeItem(at: scopeFolder.appending(path: "index.json"))
        let store = await opened()
        try await expectBuild31Entries(store)
        #expect(await store.playlists().map(\.id) == ["p-1"], "the playlist files read without the index too")
    }

    @Test func playlistsRecordsLyricsAndCoversRead() async throws {
        let store = await opened()
        let playlist = try #require(await store.playlists().first)
        #expect(playlist.id == "p-1" && playlist.name == "Late nights" && playlist.songIds == ["s-1", "s-4"])
        #expect(playlist.owner == "jordan" && playlist.kind == .playlist && playlist.changed == Self.fixedDate)
        let records = await store.records()
        #expect(records.albums["al-1"]?.songIds == ["s-1", "s-2", "s-3"] && records.albums["al-1"]?.year == 2024)
        #expect(records.artists["ar-1"]?.albumIds == ["al-1"])
        #expect(records.playlists["p-1"]?.owner == "jordan")
        let lyrics = try #require(await store.savedLyrics(songId: "s-1"))
        #expect(lyrics.source == .library && lyrics.lyrics?.synced == true)
        #expect(lyrics.lyrics?.lines.map(\.text) == ["Morning", "comes"])
        let cover = try #require(await store.coverURL(coverArtId: "al-1"))
        #expect(FileManager.default.fileExists(atPath: cover.path))
    }

    @Test func preferencesRead() throws {
        func data(_ key: String) throws -> Data {
            try Data(contentsOf: Self.fixtures.appending(path: "Preferences/\(key).json"))
        }
        let downloads = DownloadPreferences.decode(try data(DownloadPreferences.key))
        #expect(downloads.concurrent == 4 && downloads.quality == .aacHigh && downloads.keepFavourites)
        let playback = PlaybackPreferences.decode(try data(PlaybackPreferences.key))
        #expect(playback.cellular == .opusMedium && playback.wifi == PlaybackPreferences.defaultValue.wifi)
        #expect(LayoutPreferences.decode(try data(LayoutPreferences.key)).albumArtistsOnly)
        #expect(ScrobblePreferences.decode(try data(ScrobblePreferences.key)).viaListenBrainz)
        #expect(GenrePreferences.decode(try data(GenrePreferences.key)) == GenrePreferences.defaultValue.normalised())
        #expect(CarPlayPreferences.decode(try data(CarPlayPreferences.key)) == CarPlayPreferences.defaultValue.normalised())
    }

    /// Every file the fixture holds is still there after the store opens and reconciles: nothing is taken for stray.
    @Test func openingRemovesNothing() async throws {
        func names() -> Set<String> {
            Set((FileManager.default.enumerator(atPath: scopeFolder.path)?.allObjects as? [String]) ?? [])
        }
        let before = names()
        let store = await opened()
        _ = await store.entries()
        #expect(before.subtracting(names()).isEmpty)
    }
}
