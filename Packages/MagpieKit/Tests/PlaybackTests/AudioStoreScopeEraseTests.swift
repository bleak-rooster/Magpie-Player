import Foundation
import Testing
import MagpieCore
@testable import Playback

/// Round 29 E1 (owner, 2026-11-23, Q3): a library switch deletes the old library's downloads and everything kept for
/// them (`Audio/<scope>/`: songs, pre-downloads, covers, records, lyrics), for one scope, by name only, so a switch
/// killed midway can finish it at the next launch without the old session (D379). Each run is idempotent.
@Suite final class AudioStoreScopeEraseTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "AudioStoreScopeEraseTests-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: tmp) }

    func folder(_ scope: String) -> URL { tmp.appending(path: "Magpie/Audio").appending(path: scope, directoryHint: .isDirectory) }

    func fill(_ scope: String) throws {
        let dir = folder(scope)
        try FileManager.default.createDirectory(at: dir.appending(path: "covers"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appending(path: "lyrics"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appending(path: "records.json"))
        try Data("x".utf8).write(to: dir.appending(path: "covers/a.jpg"))
        try Data(count: 64).write(to: dir.appending(path: "song.flac"))
    }

    @Test func eraseScope_removesOnlyThatScope() throws {
        try fill("aaa111")
        try fill("bbb222")
        try AudioStore.eraseScope(root: tmp, scope: "aaa111")
        #expect(!FileManager.default.fileExists(atPath: folder("aaa111").path))
        #expect(FileManager.default.fileExists(atPath: folder("bbb222").appending(path: "song.flac").path))
    }

    @Test func eraseScope_alreadyGoneCountsAsDone() throws {
        try AudioStore.eraseScope(root: tmp, scope: "never-made")
        try fill("aaa111")
        try AudioStore.eraseScope(root: tmp, scope: "aaa111")
        try AudioStore.eraseScope(root: tmp, scope: "aaa111")   // a resumed switch runs it again
        #expect(!FileManager.default.fileExists(atPath: folder("aaa111").path))
    }

    @Test(arguments: ["", "..", "../Audio", "a/b", ".", String(repeating: "a", count: 65)])
    func eraseScope_refusesWhatIsNotAScopeName(_ scope: String) throws {
        try fill("aaa111")
        #expect(throws: AudioStoreError.self) { try AudioStore.eraseScope(root: tmp, scope: scope) }
        #expect(FileManager.default.fileExists(atPath: folder("aaa111").appending(path: "song.flac").path))
    }

    /// A store already open on the scope reads it as empty afterwards (the switch stops the manager first).
    @Test func eraseScope_storeReadsEmptyAfterwards() async throws {
        let store = AudioStore(root: tmp, scope: "aaa111")
        await store.load()
        let incoming = tmp.appending(path: "incoming")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let file = incoming.appending(path: "a.tmp")
        try Data(count: 128).write(to: file)
        _ = try await store.add(file, metadata: AudioMetadata(Song(id: "s1", title: "T", artist: "A", album: "Al", duration: 200)),
                                quality: .original, kind: .download, reason: .song, fileExtension: "flac",
                                downloadsLimit: nil)
        try AudioStore.eraseScope(root: tmp, scope: "aaa111")
        let reopened = AudioStore(root: tmp, scope: "aaa111")
        await reopened.load()
        #expect(await reopened.entries().isEmpty)
    }
}
