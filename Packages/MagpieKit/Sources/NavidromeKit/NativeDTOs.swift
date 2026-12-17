import Foundation

struct LoginDTO: Decodable {
    let id: String
    let isAdmin: Bool?
    let name: String?
    let username: String?
    let token: String
    let subsonicToken: String?
    let subsonicSalt: String?
}

/// `/api/song` row. Field names verified against Navidrome 0.64.2.
struct NativeSong: Decodable {
    struct Tags: Decodable { let isrc: [String]? }
    let id: String
    let title: String?
    let artist: String?
    let artistId: String?
    let album: String?
    let albumId: String?
    let trackNumber: Int?
    let discNumber: Int?
    let duration: Double?
    let suffix: String?
    let bitRate: Int?
    let hasCoverArt: Bool?
    struct Participant: Decodable { let mbzArtistId: String? }
    struct Participants: Decodable { let artist: [Participant]? }
    let mbzRecordingID: String?   // validated in mapping, never decoded as MBID
    let mbzArtistId: String?
    let participants: Participants?
    let tags: Tags?
    let libraryId: Int?
    /// Relative to the library's folder.
    let path: String?
    /// The library folder itself (Round 41 A3: for the folders Aurral keeps its copies in); nil when not sent.
    let libraryPath: String?
    let missing: Bool?
    let starred: Bool?
    let createdAt: String?   // parsed in mapping (nine fraction digits on 0.64.2)
    let genre: String?
    let rgTrackGain: Double?
    let rgAlbumGain: Double?
    let rgTrackPeak: Double?
    let rgAlbumPeak: Double?
    let sampleRate: Int?
    let bitDepth: Int?
}

/// `/api/library` row (Navidrome 0.58+; verified against 0.64.2).
struct NativeLibrary: Decodable {
    let id: Int
    let name: String?
    let path: String
}

/// A Navidrome library folder: its id (the `<libraryId>:` of a targeted scan) and its path on the server.
public struct NavidromeLibrary: Sendable, Equatable, Hashable, Codable, Identifiable {
    public var id: Int
    public var name: String
    public var path: String

    public init(id: Int, name: String, path: String) {
        self.id = id; self.name = name; self.path = path
    }
}

/// A library as the Subsonic API lists it (`getMusicFolders`): readable by every account, without its path.
public struct MusicFolder: Sendable, Equatable, Hashable, Codable, Identifiable {
    public var id: Int
    public var name: String

    public init(id: Int, name: String) { self.id = id; self.name = name }
}

/// One row of `/api/album` (round 15 C4; field names verified against Navidrome 0.64.2).
struct NativeAlbum: Decodable {
    let id: String
    let name: String?
    let albumArtist: String?
    let albumArtistId: String?
    let maxYear: Int?
    let songCount: Int?
    let duration: Double?
    let playCount: Int?
    let starred: Bool?
    /// The cover's version: getAlbumList2's `coverArt` is `al-<id>_<imageHash>`.
    let imageHash: String?
    let compilation: Bool?
    let mbzReleaseGroupId: String?
    let createdAt: String?
    let missing: Bool?
    /// "1975-06-01", "1975" or empty: Navidrome's year order uses it first (review I1).
    let originalDate: String?
}

/// One row of `/api/genre`.
struct NativeGenre: Decodable {
    let id: String
    let name: String?
}

/// One row of `/api/artist` (every role: album artists and track-only artists).
struct NativeArtist: Decodable {
    let id: String
    let name: String?
    let albumCount: Int?
    let mbzArtistId: String?
    let imageAbsent: Bool?
    let missing: Bool?
    let starred: Bool?
}

/// Round 29 B (owner, 2026-11-23): one row of `/api/playlist` (field names verified against Navidrome 0.64.2
/// `model/playlist.go`). Lenient: a field of the wrong type reads as absent, so one odd row never loses the list (D360).
struct NativePlaylistRow: Decodable {
    let id: String?
    let name: String?
    let ownerId: String?
    let ownerName: String?
    let path: String?
    let sync: Bool?
    let songCount: Int?
    let createdAt: String?

    private enum CodingKeys: String, CodingKey { case id, name, ownerId, ownerName, path, sync, songCount, createdAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        ownerId = try? c.decodeIfPresent(String.self, forKey: .ownerId)
        ownerName = try? c.decodeIfPresent(String.self, forKey: .ownerName)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        sync = try? c.decodeIfPresent(Bool.self, forKey: .sync)
        songCount = try? c.decodeIfPresent(Int.self, forKey: .songCount)
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
    }
}

/// Round 29 B (D360): a Navidrome playlist as its native list names it, with the file it was imported from. Ids are
/// opaque (at most 1,024 UTF-8 bytes; longer rows are dropped); an empty path is no file (""); one over 4,096 bytes is unknown (nil).
public struct NativePlaylist: Sendable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var ownerId: String?
    public var ownerName: String?
    /// The playlist file's path on the server (an imported `.m3u`); "" for one made in Navidrome or through its API (no file); nil when unknown.
    public var path: String?
    /// Whether Navidrome keeps it in step with its file.
    public var sync: Bool?
    public var songCount: Int?
    public var createdAt: Date?
    /// Fix round 1 (M2): listed with an empty path: made in Navidrome or through its API, no file. A path not sent, of
    /// the wrong type or too long is nil and unknown (no evidence either way).
    public var hasNoFile: Bool { path == "" }

    public init(id: String, name: String, ownerId: String? = nil, ownerName: String? = nil, path: String? = nil,
                sync: Bool? = nil, songCount: Int? = nil, createdAt: Date? = nil) {
        self.id = id; self.name = name; self.ownerId = ownerId; self.ownerName = ownerName; self.path = path
        self.sync = sync; self.songCount = songCount; self.createdAt = createdAt
    }

    init?(_ row: NativePlaylistRow) {
        guard let id = row.id, !id.isEmpty, id.utf8.count <= 1024 else { return nil }
        self.init(id: id, name: String((row.name ?? "").prefix(1000)), ownerId: row.ownerId.map { String($0.prefix(1024)) },
                  ownerName: row.ownerName.map { String($0.prefix(1024)) },
                  path: row.path.flatMap { $0.utf8.count <= 4096 ? $0 : nil }, sync: row.sync,
                  songCount: row.songCount.map { max(0, $0) }, createdAt: Mapping.date(row.createdAt))
    }
}
