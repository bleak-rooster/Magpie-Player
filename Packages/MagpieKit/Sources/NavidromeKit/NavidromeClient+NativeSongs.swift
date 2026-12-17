import Foundation
import MagpieCore

/// Round 41 A3 (coordinator ruling, 2026-12-18; D610): a song as Navidrome's native list says where it lies. Subsonic's
/// `getSong` and `getPlaylist` rows carry no library id or path, so a rule that depends on either would bar every song, or
/// let every one through, on an account with several libraries.
public struct SongPlace: Sendable, Equatable {
    public var song: Song
    /// Relative to the library's folder; nil when not sent.
    public var path: String?
    /// The library's own folder; nil when not sent.
    public var libraryPath: String?

    public init(song: Song, path: String? = nil, libraryPath: String? = nil) {
        self.song = song; self.path = path; self.libraryPath = libraryPath
    }

    /// Whether the library folder or the song's path has a folder called one of `names` (a whole name, any case, `/` or
    /// `\`): where Aurral keeps its own copies, wherever the library's root is.
    public func lies(inFolderNamed names: Set<String>) -> Bool {
        [libraryPath, path].contains { path in
            path?.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains { names.contains($0.lowercased()) } == true
        }
    }
}

extension SongPlace {
    /// Whether the song may lie in one of Aurral's folders: when it does, or when its place isn't known well enough to say
    /// it doesn't (no path, or a relative one with no library folder), which counts as Aurral's. An absolute path with no
    /// library folder is what older servers send, and is fine.
    public func mayLie(inFolderNamed names: Set<String>) -> Bool {
        func blank(_ text: String?) -> Bool { text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true }
        guard let path, !blank(path) else { return true }
        let absolute = path.hasPrefix("/") || path.hasPrefix("\\")
            || (path.count >= 3 && path.dropFirst().hasPrefix(":") && (path.dropFirst(2).first == "\\" || path.dropFirst(2).first == "/"))
        if !absolute, blank(libraryPath) { return true }
        return lies(inFolderNamed: names)
    }
}

extension NavidromeClient {
    /// Several songs in one read (`GET api/song?id=A&id=B…`, ordinary users included): each with its library id and path.
    /// A song the server doesn't know, or marks `missing`, is left out: the caller reads that as gone. A failure throws:
    /// that is an outage, never a missing song. `libraries` are named explicitly (`library_id`), so a library the scope
    /// leaves out of lists is still found. At most 100 ids at a time, in the order asked; every id once.
    public func songPlaces(ids: [String], libraries: [Int] = []) async throws -> [SongPlace] {
        var seen = Set<String>()
        let wanted = ids.filter { !$0.isEmpty && $0.utf8.count <= 1024 && seen.insert($0).inserted }
        var found: [String: SongPlace] = [:]
        for start in stride(from: 0, to: wanted.count, by: 100) {
            let chunk = Array(wanted[start..<min(start + 100, wanted.count)])
            let query = chunk.map { URLQueryItem(name: "id", value: $0) }
                + libraries.map { URLQueryItem(name: "library_id", value: String($0)) }
                + [URLQueryItem(name: "_start", value: "0"), URLQueryItem(name: "_end", value: String(chunk.count))]
            let (data, _) = try await native("api/song", query)
            let asked = Set(chunk)
            for row in try Self.decode([NativeSong].self, data) where row.missing != true && asked.contains(row.id) {
                found[row.id] = SongPlace(song: Mapping.song(row), path: row.path, libraryPath: row.libraryPath)
            }
        }
        return wanted.compactMap { found[$0] }
    }
}
