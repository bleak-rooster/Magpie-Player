import Foundation
import Testing
@testable import Playback

/// Round 30 C (owner, 2026-11-30, item 3: "none of the downloaded music, cached music or artworks should be lost"): a
/// scope folder (`Audio/<scope>`, `Artwork/<scope>`) is removed only when a tombstone written by a sign-out or a library
/// switch names it; the launch sweep never removes a folder nobody asked to remove (D408).
@Suite final class AudioScopesTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "AudioScopesTests-\(UUID().uuidString)")
    let fm = FileManager.default

    deinit { try? FileManager.default.removeItem(at: tmp) }

    func audio(_ scope: String) -> URL { tmp.appending(path: "Magpie/Audio").appending(path: scope, directoryHint: .isDirectory) }
    func artwork(_ scope: String) -> URL { tmp.appending(path: "Magpie/Artwork").appending(path: scope, directoryHint: .isDirectory) }
    func tombstone(_ scope: String) -> URL { tmp.appending(path: "Magpie/Audio/.erase-\(scope)") }

    func fill(_ scope: String) throws {
        try fm.createDirectory(at: audio(scope).appending(path: "covers"), withIntermediateDirectories: true)
        try Data(count: 64).write(to: audio(scope).appending(path: "song.flac"))
        try Data("{}".utf8).write(to: audio(scope).appending(path: "index.json"))
        try fm.createDirectory(at: artwork(scope), withIntermediateDirectories: true)
        try Data(count: 32).write(to: artwork(scope).appending(path: "cover"))
    }

    func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    /// RED before D408: the sweep removed every scope but the one signing in (a sign-in with the addresses in another
    /// order, or an earlier account's music, was deleted).
    @Test func untombstonedScopeSurvivesAStart() throws {
        try fill("aaa111")
        try fill("bbb222")
        AudioScopes.sweep(root: tmp, keeping: "bbb222")
        #expect(exists(audio("aaa111").appending(path: "song.flac")), "another account's songs stay")
        #expect(exists(artwork("aaa111").appending(path: "cover")), "and its artwork")
        #expect(exists(audio("bbb222").appending(path: "song.flac")))
    }

    @Test func tombstonedScopeIsRemovedWithItsTombstone() throws {
        try fill("aaa111")
        try fill("bbb222")
        try AudioScopes.tombstone(root: tmp, scope: "aaa111")
        #expect(exists(tombstone("aaa111")))
        AudioScopes.sweep(root: tmp, keeping: "bbb222")
        #expect(!exists(audio("aaa111")))
        #expect(!exists(artwork("aaa111")))
        #expect(!exists(tombstone("aaa111")))
        #expect(exists(audio("bbb222").appending(path: "song.flac")), "the account signing in keeps everything")
        #expect(exists(artwork("bbb222").appending(path: "cover")))
    }

    /// Fix round 1 (security CM1, CM2): the sweep never erases the scope it keeps (its store is open by then); the app
    /// finishes that scope's tombstone before building its store (`AppModel.startDownloads`).
    @Test func sweepNeverErasesTheKeptScope() throws {
        try fill("aaa111")
        try AudioScopes.tombstone(root: tmp, scope: "aaa111")
        #expect(AudioScopes.isTombstoned(root: tmp, scope: "aaa111"))
        AudioScopes.sweep(root: tmp, keeping: "aaa111")
        #expect(exists(audio("aaa111").appending(path: "song.flac")))
        #expect(AudioScopes.isTombstoned(root: tmp, scope: "aaa111"), "left for startDownloads to finish first")
        try AudioScopes.erase(root: tmp, scope: "aaa111")
        #expect(!AudioScopes.isTombstoned(root: tmp, scope: "aaa111"))
        #expect(!exists(audio("aaa111")))
    }

    /// Fix round 1: the artwork-only erase takes the scope's artwork and nothing else, and never follows a link.
    @Test func eraseArtworkTakesOnlyThatScopesArtwork() throws {
        try fill("aaa111")
        try fill("bbb222")
        try AudioScopes.eraseArtwork(root: tmp, scope: "aaa111")
        #expect(!exists(artwork("aaa111")))
        #expect(exists(audio("aaa111").appending(path: "song.flac")), "the audio is the downloads teardown's")
        #expect(exists(artwork("bbb222").appending(path: "cover")))
        let outside = tmp.appending(path: "outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(count: 4).write(to: outside.appending(path: "keep.me"))
        try fm.createSymbolicLink(at: artwork("ccc333"), withDestinationURL: outside)
        try AudioScopes.eraseArtwork(root: tmp, scope: "ccc333")
        #expect(exists(outside.appending(path: "keep.me")))
        #expect(throws: (any Error).self) { try AudioScopes.eraseArtwork(root: tmp, scope: "../Audio") }
    }

    @Test func eraseRemovesBothFoldersThenTheTombstone() throws {
        try fill("aaa111")
        try fill("bbb222")
        try AudioScopes.tombstone(root: tmp, scope: "aaa111")
        try AudioScopes.erase(root: tmp, scope: "aaa111")
        #expect(!exists(audio("aaa111")))
        #expect(!exists(artwork("aaa111")))
        #expect(!exists(tombstone("aaa111")))
        #expect(exists(audio("bbb222").appending(path: "song.flac")))
        try AudioScopes.erase(root: tmp, scope: "aaa111")   // already gone counts as done
    }

    @Test(arguments: ["", "..", "../Audio", "a/b", ".", String(repeating: "a", count: 65), "ABC123", "a_b", "a-b", "g1"])
    func tombstoneRefusesWhatIsNotAScopeName(_ scope: String) throws {
        try fill("aaa111")
        #expect(throws: (any Error).self) { try AudioScopes.tombstone(root: tmp, scope: scope) }
        AudioScopes.sweep(root: tmp, keeping: "zzz")
        #expect(exists(audio("aaa111").appending(path: "song.flac")))
    }

    /// Only `.erase-<scope name>` is a tombstone; anything else beside the scopes is left alone, and a tombstone that is
    /// a folder or a link names nothing.
    @Test func strangeNamesAreNotTombstones() throws {
        try fill("aaa111")
        try fill("bbb222")
        try fm.createDirectory(at: tmp.appending(path: "Magpie/Audio/.erase-bbb222"), withIntermediateDirectories: true)
        try Data().write(to: tmp.appending(path: "Magpie/Audio/.erase-"))
        try Data().write(to: tmp.appending(path: "Magpie/Audio/erase-aaa111"))
        AudioScopes.sweep(root: tmp, keeping: "zzz")
        #expect(exists(audio("aaa111").appending(path: "song.flac")))
        #expect(exists(audio("bbb222").appending(path: "song.flac")))
    }

    /// Links are never followed: a linked scope folder named by a tombstone is unlinked, never what it points to.
    @Test func linkedFoldersAreNeverFollowed() throws {
        let outside = tmp.appending(path: "outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(count: 8).write(to: outside.appending(path: "keep.me"))
        try fm.createDirectory(at: tmp.appending(path: "Magpie/Audio"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: audio("aaa111"), withDestinationURL: outside)
        try AudioScopes.tombstone(root: tmp, scope: "aaa111")
        AudioScopes.sweep(root: tmp, keeping: "zzz")
        #expect(exists(outside.appending(path: "keep.me")))
        #expect((try? fm.destinationOfSymbolicLink(atPath: audio("aaa111").path)) == nil, "the link itself is gone")
        // A linked Artwork folder is left alone whole.
        try fm.createSymbolicLink(at: tmp.appending(path: "Magpie/Artwork"), withDestinationURL: outside)
        try fm.createDirectory(at: outside.appending(path: "bbb222"), withIntermediateDirectories: true)
        try AudioScopes.tombstone(root: tmp, scope: "bbb222")
        AudioScopes.sweep(root: tmp, keeping: "zzz")
        #expect(exists(outside.appending(path: "bbb222")))
    }

    /// A tombstone with its scope already gone (an erase that finished, killed before the tombstone went) is cleared.
    @Test func tombstoneWithNothingLeftIsCleared() throws {
        try AudioScopes.tombstone(root: tmp, scope: "aaa111")
        AudioScopes.sweep(root: tmp, keeping: "zzz")
        #expect(!exists(tombstone("aaa111")))
    }
}
