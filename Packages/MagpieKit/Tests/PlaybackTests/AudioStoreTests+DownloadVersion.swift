import Foundation
import Testing
import MagpieCore
@testable import Playback

/// Round 30 B (owner item 2b, D405): a download of a song cached at another quality is stored as a download at the
/// download quality: the new file first, the old audio left for the caller to remove once playback lets go of it.
extension AudioStoreTests {
    func cached(_ store: AudioStore, _ id: String, quality: StreamQuality = .opusMedium) async throws -> AudioEntry {
        try await store.add(tempFile(bytes: 100), metadata: meta(id), quality: quality, kind: .cache, reason: nil,
                            fileExtension: "ogg", downloadsLimit: nil)
    }

    @Test func replaceCacheWithDownloadStoresTheNewFirst() async throws {
        let store = AudioStore(root: tmp, scope: "abc")
        let old = try await cached(store, "s1")
        var metadata = meta("s1")
        metadata.albumSongCount = 9
        let incoming = tempFile(bytes: 300)
        let swap = try #require(try await store.replaceCacheWithDownload(
            incoming, metadata: metadata, quality: .original, reason: .album("a1"), fileExtension: "flac",
            downloadsLimit: nil))
        let new = swap.entry
        #expect(new.kind == .download && new.reasons == [.album("a1")] && new.quality == .original && new.size == 300)
        #expect(new.metadata.albumSongCount == 9)
        #expect(await store.entry(songId: "s1") == new)
        #expect(await store.usage() == AudioUsage(downloadBytes: 300, cacheBytes: 0))
        let dir = store.directory
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: new.fileName).path))
        #expect(!FileManager.default.fileExists(atPath: incoming.path))
        #expect(swap.oldFileName == old.fileName, "the old audio stays until playback lets go of it")
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: old.fileName).path))
        await store.removeUnreferencedAudio(fileName: old.fileName)
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: old.fileName).path))
        let reloaded = AudioStore(root: tmp, scope: "abc")
        await reloaded.load()
        #expect(await reloaded.entry(songId: "s1")?.kind == .download)
        #expect(await reloaded.entries().count == 1)
    }

    @Test func replaceCacheWithDownloadOverTheLimitKeepsTheCache() async throws {
        let store = AudioStore(root: tmp, scope: "abc")
        let old = try await cached(store, "s1")
        let incoming = tempFile(bytes: 300)
        await #expect(throws: AudioStoreError.downloadsFull) {
            try await store.replaceCacheWithDownload(incoming, metadata: self.meta("s1"), quality: .original,
                                                     reason: .song, fileExtension: "flac", downloadsLimit: 200)
        }
        #expect(await store.entry(songId: "s1") == old, "refused: the cached copy is untouched")
        #expect(FileManager.default.fileExists(atPath: store.directory.appending(path: old.fileName).path))
        #expect(!FileManager.default.fileExists(atPath: incoming.path))
    }

    @Test func replaceCacheWithDownloadOfASameQualityOrDownloadedSongOnlyAddsTheReason() async throws {
        let store = AudioStore(root: tmp, scope: "abc")
        let cachedCopy = try await cached(store, "s1", quality: .original)
        let incoming = tempFile(bytes: 300)
        let none = try await store.replaceCacheWithDownload(incoming, metadata: meta("s1"), quality: .original,
                                                            reason: .song, fileExtension: "flac", downloadsLimit: nil)
        #expect(none == nil)
        let promoted = try #require(await store.entry(songId: "s1"))
        #expect(promoted.kind == .download && promoted.fileName == cachedCopy.fileName && promoted.size == 100)
        #expect(!FileManager.default.fileExists(atPath: incoming.path), "the new file isn't kept")

        let again = try await store.replaceCacheWithDownload(tempFile(bytes: 500), metadata: meta("s1"),
                                                             quality: .opusLow, reason: .album("a1"),
                                                             fileExtension: "ogg", downloadsLimit: nil)
        #expect(again == nil)
        let entry = try #require(await store.entry(songId: "s1"))
        #expect(entry.quality == .original && entry.reasons == [.song, .album("a1")], "a download only gains the reason")
    }
}
