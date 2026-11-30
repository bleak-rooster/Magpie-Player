import Foundation
import Testing
import MagpieCore
@testable import Playback

/// Round 30 B fix round 1 (security I2): erasing a scope never follows a link. A link at `Audio/<scope>` is unlinked
/// with its target intact; when `Magpie` or `Audio` is itself a link nothing is removed.
@Suite final class AudioStoreEraseLinkTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "AudioStoreEraseLinkTests-\(UUID().uuidString)")
    let fm = FileManager.default

    deinit { try? FileManager.default.removeItem(at: tmp) }

    /// A folder outside the store holding a file, the link's target.
    func outside(_ name: String) throws -> URL {
        let dir = tmp.appending(path: "outside-\(name)", directoryHint: .isDirectory)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(count: 64).write(to: dir.appending(path: "keep.flac"))
        return dir
    }

    func root(_ name: String) -> URL { tmp.appending(path: "root-\(name)", directoryHint: .isDirectory) }

    func isLink(_ url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path(percentEncoded: false))[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    func exists(_ url: URL) -> Bool { (try? fm.attributesOfItem(atPath: url.path(percentEncoded: false))) != nil }

    /// `Audio/<scope>` is a link to a folder elsewhere.
    func linkedScope(_ name: String) throws -> (root: URL, link: URL, target: URL) {
        let target = try outside(name), root = root(name)
        let audio = root.appending(path: "Magpie/Audio", directoryHint: .isDirectory)
        try fm.createDirectory(at: audio, withIntermediateDirectories: true)
        let link = audio.appending(path: "abc", directoryHint: .notDirectory)
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        return (root, link, target)
    }

    @Test func staticEraseUnlinksALinkedScope() throws {
        let (root, link, target) = try linkedScope("static")
        try AudioStore.eraseScope(root: root, scope: "abc")
        #expect(!exists(link), "the link goes")
        #expect(fm.fileExists(atPath: target.appending(path: "keep.flac").path), "its target is untouched")
    }

    @Test func storeEraseUnlinksALinkedScope() async throws {
        let (root, link, target) = try linkedScope("store")
        let store = AudioStore(root: root, scope: "abc")
        await store.eraseScope()
        #expect(!exists(link))
        #expect(fm.fileExists(atPath: target.appending(path: "keep.flac").path))
    }

    @Test(arguments: ["Magpie", "Magpie/Audio"])
    func nothingIsRemovedWhenAParentIsALink(_ parent: String) async throws {
        let name = parent.replacing("/", with: "-")
        let target = try outside(name)
        try fm.createDirectory(at: target.appending(path: "abc"), withIntermediateDirectories: true)
        try fm.createDirectory(at: target.appending(path: "Audio/abc"), withIntermediateDirectories: true)
        try Data(count: 8).write(to: target.appending(path: "abc/song.flac"))
        try Data(count: 8).write(to: target.appending(path: "Audio/abc/song.flac"))
        let root = root(name)
        let link = root.appending(path: parent, directoryHint: .notDirectory)
        try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(isLink(link))
        try? AudioStore.eraseScope(root: root, scope: "abc")
        await AudioStore(root: root, scope: "abc").eraseScope()
        #expect(fm.fileExists(atPath: target.appending(path: "abc/song.flac").path), "nothing behind the link goes")
        #expect(fm.fileExists(atPath: target.appending(path: "Audio/abc/song.flac").path))
        #expect(isLink(link), "the parent link itself is left alone")
    }
}
