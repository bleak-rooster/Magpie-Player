import Foundation
import MagpieCore

/// Round 29 D (owner, 2026-11-23): what the library server can do, so the app gates on capabilities and never on the
/// flavour itself (D369; E1 and E2 read it). Navidrome: everything Magpie uses today. Aurral 3 (plan §2.2, §2.6): one
/// library (`getMusicFolders` answers one folder), no native API (no A–Z paging, no genre sort or filter), no
/// `startScan` (Aurral scans itself), bookmarks always empty; lyrics and conversion offsets as its OpenSubsonic
/// extensions say.
public struct LibraryCapabilities: Sendable, Equatable {
    /// Several libraries to list and scope to (Navidrome's `/api/library`, round 12 Y3).
    public var multipleLibraries: Bool
    /// The native list API: Library › Songs paging and its letter index, genre sort and filter, every artist.
    public var nativeFilters: Bool
    /// `startScan` (Try, Keep, Let go and Finds lean on it).
    public var scan: Bool
    /// Bookmarks that hold something.
    public var bookmarks: Bool
    /// The `getAlbumList2` types the server honours, by Subsonic name.
    public var albumListTypes: Set<String>
    /// `getLyricsBySongId` (`songLyrics`).
    public var lyrics: Bool
    /// A conversion started part-way (`transcodeOffset`, D278).
    public var transcodeOffset: Bool

    public init(multipleLibraries: Bool, nativeFilters: Bool, scan: Bool, bookmarks: Bool, albumListTypes: Set<String>,
                lyrics: Bool, transcodeOffset: Bool) {
        self.multipleLibraries = multipleLibraries; self.nativeFilters = nativeFilters; self.scan = scan
        self.bookmarks = bookmarks; self.albumListTypes = albumListTypes; self.lyrics = lyrics
        self.transcodeOffset = transcodeOffset
    }

    /// Navidrome 0.64's `getAlbumList2` types.
    public static let navidromeAlbumListTypes: Set<String> = ["random", "newest", "highest", "frequent", "recent",
                                                              "alphabeticalByName", "alphabeticalByArtist", "starred",
                                                              "byYear", "byGenre"]
    /// Aurral 3.0.1's: `starred`, `frequent`, `recent` are its own answers, `highest` answers nothing (left out), and
    /// the rest go to its library page. `newest`, `random`, `byGenre` and `byYear` are UNCONFIRMED until
    /// `AurralLibraryIT` runs on the dev stack; a type that comes back empty there is dropped from this set.
    public static let aurralAlbumListTypes: Set<String> = ["alphabeticalByName", "starred", "frequent", "recent", "newest",
                                                           "random", "byGenre", "byYear"]

    public static func navidrome(extensions: Set<String>) -> LibraryCapabilities {
        LibraryCapabilities(multipleLibraries: true, nativeFilters: true, scan: true, bookmarks: true,
                            albumListTypes: navidromeAlbumListTypes, lyrics: extensions.contains("songLyrics"),
                            transcodeOffset: extensions.contains("transcodeOffset"))
    }

    public static func aurral(extensions: Set<String>) -> LibraryCapabilities {
        LibraryCapabilities(multipleLibraries: false, nativeFilters: false, scan: false, bookmarks: false,
                            albumListTypes: aurralAlbumListTypes, lyrics: extensions.contains("songLyrics"),
                            transcodeOffset: extensions.contains("transcodeOffset"))
    }

    public func supports(_ type: AlbumListType) -> Bool { albumListTypes.contains(type.rawValue) }
}

extension NavidromeClient {
    /// The library's capabilities, from its OpenSubsonic extensions and the flavour.
    public func capabilities() async throws -> LibraryCapabilities {
        let names = try await extensions()
        return flavour.isAurral ? .aurral(extensions: names) : .navidrome(extensions: names)
    }
}
