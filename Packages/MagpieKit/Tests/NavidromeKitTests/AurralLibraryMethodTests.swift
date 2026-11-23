import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
@testable import NavidromeKit

/// Round 29 D (owner, 2026-11-23): `AurralLibraryMethod`, the exact `/rest` methods Magpie may send to Aurral (D374).
@Suite struct AurralLibraryMethodTests {
    static let reads = ["ping", "getUser", "getMusicFolders", "getScanStatus", "getOpenSubsonicExtensions", "getArtists",
                        "getArtist", "getArtistInfo2", "getAlbum", "getAlbumList2", "getSong", "getRandomSongs", "getGenres",
                        "getSongsByGenre", "search3", "getPlaylists", "getPlaylist", "getStarred2", "getTopSongs",
                        "getSimilarSongs2", "getLyricsBySongId", "getCoverArt", "stream", "download"]
    static let writes = ["scrobble", "star", "unstar", "createPlaylist", "updatePlaylist", "deletePlaylist"]

    @Test func theListIsExact() {
        #expect(AurralLibraryMethod.allCases.map(\.rawValue) == Self.reads + Self.writes)
        #expect(AurralLibraryMethod.writes.map(\.rawValue).sorted() == Self.writes.sorted())
        for method in Self.reads where method != "ping" {
            #expect(AurralLibraryMethod.allows(method: method, query: [URLQueryItem(name: "id", value: "song:s1")]))
        }
    }

    @Test(arguments: ["setRating", "savePlayQueue", "savePlayQueueByIndex", "getPlayQueue", "startScan", "createShare",
                      "jukeboxControl", "getBookmarks", "createBookmark", "getNowPlaying", "getAvatar", "getAlbumInfo2",
                      "getIndexes", "getMusicDirectory", "search2", "getStarred", "getLyrics", "getSimilarSongs",
                      "createUser", "deleteUser", "changePassword", "getLicense", "ping.view", "Ping", "stream.view",
                      "", "rest/ping", "../ping", "ping?x=1"])
    func aurral_methodOutsideListRefused(_ method: String) {
        #expect(!AurralLibraryMethod.allows(method: method, query: []))
    }

    @Test func aurral_setRatingRefused() {
        #expect(!AurralLibraryMethod.allows(method: "setRating", query: [URLQueryItem(name: "id", value: "song:s1"),
                                                                        URLQueryItem(name: "rating", value: "5")]))
    }

    @Test(arguments: ["p", "P", "apiKey", "apikey", "APIKEY"])
    func aurral_passwordAndKeyRefused(_ name: String) {
        #expect(!AurralLibraryMethod.allows(method: "ping", query: [URLQueryItem(name: name, value: "x")]))
        #expect(!AurralLibraryMethod.allows(method: "getAlbum", query: [URLQueryItem(name: "id", value: "album:al1"),
                                                                       URLQueryItem(name: name, value: nil)]))
    }

    @Test func aurral_deleteFlowIdRefused() {
        func delete(_ ids: [String]) -> Bool {
            AurralLibraryMethod.allows(method: "deletePlaylist", query: ids.map { URLQueryItem(name: "id", value: $0) })
        }
        func update(_ ids: [String]) -> Bool {
            AurralLibraryMethod.allows(method: "updatePlaylist", query: ids.map { URLQueryItem(name: "playlistId", value: $0) })
        }
        #expect(delete(["shared:p1"]))
        #expect(update(["shared:p1"]))
        for refused in [["flow:f1"], ["flow-song:x"], ["album:al1"], ["shared:"], ["Shared:p1"], [" shared:p1"], [],
                        ["shared:p1", "shared:p2"], ["shared:p1", "flow:f1"]] {
            #expect(!delete(refused), "delete \(refused)")
            #expect(!update(refused), "update \(refused)")
        }
        // The id rides only under its own name.
        #expect(!AurralLibraryMethod.allows(method: "deletePlaylist", query: [URLQueryItem(name: "id", value: "shared:p1"),
                                                                             URLQueryItem(name: "playlistId", value: "flow:f1")]))
    }

    @Test func ids_longIdRefusedOnTheWayOut() {
        let ok = "song:" + String(repeating: "a", count: 1_019)
        let long = ok + "a"
        #expect(ok.utf8.count == 1_024)
        #expect(AurralLibraryMethod.allows(method: "getSong", query: [URLQueryItem(name: "id", value: ok)]))
        for name in ["id", "albumId", "artistId", "songId", "songIdToAdd", "playlistId"] {
            #expect(!AurralLibraryMethod.allows(method: "star", query: [URLQueryItem(name: name, value: long)]), "\(name)")
        }
        // Counted in bytes, not characters.
        let wide = "song:" + String(repeating: "é", count: 510)
        #expect(wide.utf8.count == 1_025)
        #expect(!AurralLibraryMethod.allows(method: "getSong", query: [URLQueryItem(name: "id", value: wide)]))
    }
}
