import Foundation
import MagpieCore
import NavidromeKit

/// What Navidrome's own playlist list says about a playlist's file.
enum PlaylistFile: Equatable {
    /// Not read, not sent, or too long: no evidence either way.
    case unknown
    /// Made in Navidrome or through its API: no file.
    case none
    case at(String)
    /// The list couldn't be read (an outage): not the same as "not proven" (Review fix round 1, I3).
    case unreadable
}

/// Round 41 A3 (owner, 2026-12-16; plan decision 25; D608): a playlist gets suggestions only when it is KNOWN not to be
/// Aurral's. All must hold: its file path was read and has no `_playlists` or `aurral-weekly-flow` folder (this also
/// catches Aurral's playlists when Aurral isn't connected in Magpie); its id isn't among Aurral's, the FULL set
/// (`discoverPlaylistIds`, old copies and others' items), not the placed one, which leaves out the user's own Aurral
/// playlists shown in Playlists; and, with Aurral connected, its playlists have been read at least once for this account.
/// Anything unknown is off.
enum NavidromePlaylistProof {
    static let aurralFolders: Set<String> = ["_playlists", "aurral-weekly-flow"]

    /// Whether the file lives in one of Aurral's folders (a whole folder name, any case, `/` or `\`).
    static func isAurralPath(_ path: String) -> Bool {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains { aurralFolders.contains($0.lowercased()) }
    }

    static func allowed(id: String, file: PlaylistFile, aurralIds: Set<String>, aurralConnected: Bool,
                        aurralRead: Bool) -> Bool {
        switch file {
        case .unknown, .unreadable: return false
        case .at(let path) where isAurralPath(path): return false
        case .none, .at: break
        }
        if aurralIds.contains(id) { return false }
        return !aurralConnected || aurralRead
    }
}

extension AppModel {
    /// Every playlist id that is Aurral's, as far as the app knows: Discover's full set (not the placed one), the old
    /// copies and other users' items.
    var suggestionAurralIds: Set<String> {
        discoverPlaylistIds.union(discoverLeftoverIds).union(othersDiscoverPlaylistIds).union(ownAurralPlaylistIds)
    }

    /// Aurral's playlists have been read AND matched with the library's at least once for this account, this session or
    /// before. Aurral's status alone isn't enough: it arrives first, while which playlists are Aurral's is still unknown
    /// (security review M2).
    var aurralPlaylistsRead: Bool {
        if !discover.playlists.isEmpty { return true }
        guard let scope = navidromeScope else { return false }
        return appDefaults.object(forKey: Self.discoverPlaylistsKey(scope)) != nil
    }

    /// The file of playlist `id` from Navidrome's native list (read only); a list that can't be read is unknown.
    func playlistFile(of id: String) async -> PlaylistFile {
        let natives: [NativePlaylist]
        do { natives = try await request({ try await $0.nativePlaylists() }) } catch { return .unreadable }
        guard let row = natives.first(where: { $0.id == id }), let path = row.path else { return .unknown }
        return path.isEmpty ? PlaylistFile.none : .at(path)
    }

    /// What the proof says: proven, not proven (stays hidden), or the file couldn't be read (Try again).
    enum PlaylistProof: Equatable { case proven, notProven, unreadable }

    func playlistProof(_ id: String) async -> PlaylistProof {
        guard session != nil, !isAurralOnly, !isOffline else { return .notProven }
        let file = await playlistFile(of: id)
        if file == .unreadable { return .unreadable }
        if case .at = file { suggestionsState.fileSynced.insert(id) } else { suggestionsState.fileSynced.remove(id) }
        return NavidromePlaylistProof.allowed(id: id, file: file, aurralIds: suggestionAurralIds,
                                              aurralConnected: aurralSetUp, aurralRead: aurralPlaylistsRead) ? .proven : .notProven
    }

    /// Whether suggestions may be offered under playlist `id`: a Navidrome library, and the proof above.
    func playlistSuggestionsProven(_ id: String) async -> Bool { await playlistProof(id) == .proven }
}
