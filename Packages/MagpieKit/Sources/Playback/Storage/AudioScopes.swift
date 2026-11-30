import Foundation

/// The scope folders under `<root>/Magpie`: `Audio/<scope>` (downloads and cached songs, `AudioStore`) and
/// `Artwork/<scope>` (the artwork disk cache, `ArtworkDiskCache`). `<scope>` is the app's own hex id for an account,
/// never a server string.
///
/// Round 30 C (owner, 2026-11-30, item 3: "When the app is updated, none of the downloaded music, cached music or
/// artworks should be lost"): a scope folder is removed only when a tombstone names it (D408). A sign-out and a library
/// switch write `Audio/.erase-<scope>` (flushed to disk) before they erase anything; the launch sweep removes only the
/// scopes a tombstone names, then the tombstone. A folder of another scope with no tombstone (an earlier account, or
/// this account under a scope a later build or another sign-in order would compute differently) is never touched: it
/// comes back if that account signs in again. Supersedes R1's sweep of "every scope but this one".
///
/// Only names a scope can have (`[A-Za-z0-9_-]{1,64}`) are touched, and symbolic links are never followed: a link in a
/// scope's place is unlinked, never what it points to; a linked `Magpie`, `Audio` or `Artwork` folder is left alone.
public enum AudioScopes {
    static let tombstonePrefix = ".erase-"

    /// Writes `Audio/.erase-<scope>` and flushes it, so a kill after this point still erases the scope at the next start.
    /// Throws for a name that isn't a scope's, or when the file can't be written (the caller decides whether to go on).
    public static func tombstone(root: URL, scope: String) throws {
        guard isScopeName(scope) else { throw CocoaError(.fileWriteInvalidFileName) }
        let fm = FileManager.default
        let magpie = root.appending(path: "Magpie", directoryHint: .isDirectory)
        let audio = audioFolder(root: root)
        for folder in [magpie, audio] where !fm.fileExists(atPath: folder.path) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        guard isRealDirectory(magpie), isRealDirectory(audio) else { throw CocoaError(.fileWriteNoPermission) }
        let file = tombstoneURL(root: root, scope: scope)
        try Data(scope.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        try handle.synchronize()   // on disk before any erase starts
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = file
        try? url.setResourceValues(values)
    }

    /// Removes the scope's audio and artwork folders (already gone counts as done), then its tombstone. Throws when a
    /// folder is there and can't be removed (the tombstone then stays, and the next start tries again).
    public static func erase(root: URL, scope: String) throws {
        guard isScopeName(scope) else { throw CocoaError(.fileWriteInvalidFileName) }
        try removeScopeFolder(audioFolder(root: root), scope: scope)
        try removeScopeFolder(artworkFolder(root: root), scope: scope)
        try removeIfPresent(tombstoneURL(root: root, scope: scope))
    }

    /// The launch sweep (before the downloads store opens): every scope a tombstone names is erased, `keeping` included
    /// (a sign-out cut short, then a sign-in to the same account: the owner asked for that music to go). Nothing else
    /// is touched. `keeping` is kept for the callers' sake: it is never removed without a tombstone.
    public static func sweep(root: URL, keeping scope: String) {
        let fm = FileManager.default
        let audio = audioFolder(root: root)
        guard isRealDirectory(root.appending(path: "Magpie", directoryHint: .isDirectory)), isRealDirectory(audio),
              let names = try? fm.contentsOfDirectory(atPath: audio.path) else { return }
        for name in names where name.hasPrefix(tombstonePrefix) {
            let named = String(name.dropFirst(tombstonePrefix.count))
            guard isScopeName(named), isRegularFile(audio.appending(path: name)) else { continue }
            do {
                try erase(root: root, scope: named)
            } catch {
                continue   // the tombstone stays; the next start tries again
            }
        }
    }

    static func tombstoneURL(root: URL, scope: String) -> URL {
        audioFolder(root: root).appending(path: tombstonePrefix + scope)
    }

    static func audioFolder(root: URL) -> URL {
        root.appending(path: "Magpie", directoryHint: .isDirectory).appending(path: "Audio", directoryHint: .isDirectory)
    }

    /// Mirrors `ArtworkDiskCache.folder(root:)` in the app (pinned by `ArtworkDiskCacheTests`).
    static func artworkFolder(root: URL) -> URL {
        root.appending(path: "Magpie", directoryHint: .isDirectory).appending(path: "Artwork", directoryHint: .isDirectory)
    }

    /// `<parent>/<scope>`, only below a real `parent` (a linked parent is left alone); a link in the scope's place is
    /// unlinked, not followed.
    private static func removeScopeFolder(_ parent: URL, scope: String) throws {
        guard isRealDirectory(parent) else { return }
        try removeIfPresent(parent.appending(path: scope, directoryHint: .notDirectory))   // no trailing "/": a link is never resolved
    }

    private static func removeIfPresent(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)   // removes links inside it, never what they point to
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return   // already gone
        }
    }

    static func isScopeName(_ name: String) -> Bool { name.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) != nil }

    static func isRealDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]) else { return false }
        return values.isSymbolicLink != true && values.isDirectory == true
    }

    static func isRegularFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]) else { return false }
        return values.isSymbolicLink != true && values.isRegularFile == true
    }
}
