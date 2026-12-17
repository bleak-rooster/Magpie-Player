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
        case .unknown: return false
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

    /// Aurral's playlists have been read at least once for this account: read this session, or saved by an earlier read.
    var aurralPlaylistsRead: Bool {
        if discover.status != nil || !discover.playlists.isEmpty { return true }
        guard let scope = navidromeScope else { return false }
        return appDefaults.object(forKey: Self.discoverPlaylistsKey(scope)) != nil
    }

    /// The file of playlist `id` from Navidrome's native list (read only); a list that can't be read is unknown.
    func playlistFile(of id: String) async -> PlaylistFile {
        guard let natives = try? await request({ try await $0.nativePlaylists() }),
              let row = natives.first(where: { $0.id == id }), let path = row.path else { return .unknown }
        return path.isEmpty ? PlaylistFile.none : .at(path)
    }

    /// Whether suggestions may be offered under playlist `id`: a Navidrome library, and the proof above.
    func playlistSuggestionsProven(_ id: String) async -> Bool {
        guard session != nil, !isAurralOnly, !isOffline else { return false }
        let file = await playlistFile(of: id)
        return NavidromePlaylistProof.allowed(id: id, file: file, aurralIds: suggestionAurralIds,
                                              aurralConnected: aurralSetUp, aurralRead: aurralPlaylistsRead)
    }
}
