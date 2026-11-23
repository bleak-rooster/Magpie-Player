import Foundation

/// Round 29 D (owner, 2026-11-23): the exact `/rest` methods Magpie may send to Aurral's Subsonic library (D374, plan
/// §4). In `.aurral`, `NavidromeClient.subsonic(_:_:)`, `streamURL` and `coverArtURL` ask `allows(method:query:)` before
/// a URL is built; anything it refuses is never sent. Pinned whole by `scripts/check-writes.sh` (the case lines below
/// and the body of `allows`).
/// - Reads: the 24 below. Writes: `scrobble`, `star`, `unstar`, `createPlaylist`, `updatePlaylist`, `deletePlaylist`.
/// - Never `setRating`, `savePlayQueue`, `startScan` or any other method; never a `p` or `apiKey` item (Aurral accepts
///   `p`; Magpie never sends it); no id over 1,024 UTF-8 bytes.
/// - `updatePlaylist` and `deletePlaylist` take exactly one id, and only a static playlist's (`shared:`), never a flow's
///   (`flow:`). Whose it is (an Aurral admin may delete anyone's) is the app's X3 own-playlist check, by Aurral username.
/// - The one `/rest` address not built here (fix round 1, M1): `rest/artistImage`, Aurral's signed artist picture. It is
///   never asked for as a method: `LibraryArtOrigin.rebuild` remakes the link Aurral named on the saved address, with
///   exactly its `id` and `sig` and no token (no `u`, `t` or `s`), or drops it (D373).
public enum AurralLibraryMethod: String, CaseIterable, Sendable {
    case ping, getUser, getMusicFolders, getScanStatus, getOpenSubsonicExtensions, getArtists, getArtist, getArtistInfo2
    case getAlbum, getAlbumList2, getSong, getRandomSongs, getGenres, getSongsByGenre, search3, getPlaylists, getPlaylist
    case getStarred2, getTopSongs, getSimilarSongs2, getLyricsBySongId, getCoverArt, stream, download
    case scrobble, star, unstar, createPlaylist, updatePlaylist, deletePlaylist

    /// The six that change something in Aurral.
    public static let writes: Set<AurralLibraryMethod> = [.scrobble, .star, .unstar, .createPlaylist, .updatePlaylist,
                                                          .deletePlaylist]
    /// The most an id may be, in UTF-8 bytes (D369).
    public static let maxIdBytes = 1_024
    /// Query names never sent (compared case-insensitively): the plain password and an API key.
    static let refusedNames: Set<String> = ["p", "apikey"]
    /// Query names that carry an id.
    static let idNames: Set<String> = ["id", "albumId", "artistId", "songId", "songIdToAdd", "playlistId"]
    /// The only playlist id an edit or delete may name: one of the user's static playlists.
    static let editablePrefix = "shared:"

    /// Whether `method` with `query` (every item the URL will carry) may be sent to Aurral.
    public static func allows(method: String, query: [URLQueryItem]) -> Bool {
        guard let known = AurralLibraryMethod(rawValue: method) else { return false }
        guard !query.contains(where: { refusedNames.contains($0.name.lowercased()) }) else { return false }
        guard query.allSatisfy({ !idNames.contains($0.name) || ($0.value ?? "").utf8.count <= maxIdBytes }) else { return false }
        switch known {
        case .deletePlaylist: return onlyStaticPlaylist(query, named: "id")
        case .updatePlaylist: return onlyStaticPlaylist(query, named: "playlistId")
        default: return true
        }
    }

    /// Exactly one playlist id, under `name` only, a static playlist's with something after the prefix.
    private static func onlyStaticPlaylist(_ query: [URLQueryItem], named name: String) -> Bool {
        let ids = query.filter { $0.name == "id" || $0.name == "playlistId" }
        guard ids.count == 1, ids[0].name == name, let id = ids[0].value else { return false }
        return id.hasPrefix(editablePrefix) && id.count > editablePrefix.count
    }
}
