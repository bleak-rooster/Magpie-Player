import Foundation
import MagpieCore

// Round 29 E4 (owner, 2026-11-23, Q10; D391–D395): what Magpie asks of Aurral 3 to get music in Aurral only, and what
// Aurral answers. Shapes from Aurral 3.0.1 (`routes/library/handlers/albums.ts` and `downloads.ts`, `routes/requests.ts`,
// `services/albumJobs.ts` `summarizeAlbum`, `services/aurralHistoryRequests.ts` `RequestItem`). Read leniently, bounded.

/// Get this album: exactly the four fields Aurral's album request takes (D393). Names are at most 500 UTF-8 bytes;
/// both MusicBrainz ids are required, so an album without them is never offered.
public struct AurralAlbumAsk: Sendable, Equatable {
    public var albumMbid: MBID
    public var albumName: String
    public var artistMbid: MBID
    public var artistName: String

    public init(albumMbid: MBID, albumName: String, artistMbid: MBID, artistName: String) {
        self.albumMbid = albumMbid; self.albumName = albumName; self.artistMbid = artistMbid; self.artistName = artistName
    }

    /// The body, sorted keys, or nil when a name is empty or longer than 500 UTF-8 bytes.
    var body: Data? {
        guard let album = AurralAsk.name(albumName), let artist = AurralAsk.name(artistName) else { return nil }
        return AurralAsk.json(["albumMbid": albumMbid.rawValue, "albumName": album, "artistMbid": artistMbid.rawValue,
                               "artistName": artist])
    }
}

/// Get this song: `{artistName, trackName}` plus, when known, the album's name, the three MusicBrainz ids and the length
/// (D393). Nothing else is ever sent.
public struct AurralSongAsk: Sendable, Equatable {
    public var artistName: String
    public var trackName: String
    public var albumName: String?
    public var artistMbid: MBID?
    public var albumMbid: MBID?
    public var trackMbid: MBID?
    /// Milliseconds; left out unless 1 ms to 24 hours.
    public var durationMs: Int?

    public init(artistName: String, trackName: String, albumName: String? = nil, artistMbid: MBID? = nil,
                albumMbid: MBID? = nil, trackMbid: MBID? = nil, durationMs: Int? = nil) {
        self.artistName = artistName; self.trackName = trackName; self.albumName = albumName
        self.artistMbid = artistMbid; self.albumMbid = albumMbid; self.trackMbid = trackMbid; self.durationMs = durationMs
    }

    var body: Data? {
        guard let artist = AurralAsk.name(artistName), let track = AurralAsk.name(trackName) else { return nil }
        var o: [String: Any] = ["artistName": artist, "trackName": track]
        if let album = albumName.flatMap(AurralAsk.name) { o["albumName"] = album }
        if let artistMbid { o["artistMbid"] = artistMbid.rawValue }
        if let albumMbid { o["albumMbid"] = albumMbid.rawValue }
        if let trackMbid { o["trackMbid"] = trackMbid.rawValue }
        if let durationMs, (1...86_400_000).contains(durationMs) { o["durationMs"] = durationMs }
        return AurralAsk.json(o)
    }
}

enum AurralAsk {
    static let maxNameBytes = 500

    static func name(_ s: String) -> String? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.utf8.count > maxNameBytes ? nil : trimmed
    }

    static func json(_ o: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// A library album id as Aurral's routes take it: 1 to 12 digits.
    static func albumId(_ any: Any?) -> String? {
        let text: String? = switch any {
        case let n as NSNumber where CFGetTypeID(n) != CFBooleanGetTypeID():
            n.doubleValue.isFinite && n.doubleValue >= 0 && n.doubleValue < 1e12 && n.doubleValue == n.doubleValue.rounded()
                ? String(Int(n.doubleValue)) : nil
        case let s as String: s
        default: nil
        }
        guard let text, AurralRoute.isDigits(Substring(text), max: 12) else { return nil }
        return text
    }

    /// A job id as Aurral's routes take it (a plain id; Aurral's are UUIDs).
    static func jobId(_ any: Any?) -> String? {
        guard let s = any as? String, AurralRoute.isPlainId(Substring(s)) else { return nil }
        return s
    }
}

/// Aurral took the album request (201): the library album's id (for its progress and Stop), the songs it set looking,
/// and the album's progress as it stood.
public struct AurralAlbumAsked: Sendable, Equatable {
    public var albumId: String?
    public var jobIds: [String]
    public var progress: AurralAlbumProgress?
    /// Fix round 1 (task I1): Aurral made the album for this request (`createdAlbum`). An album Aurral already had may be
    /// someone else's request, so only a made one is kept as the user's own (only a JSON `true`).
    public var createdAlbum: Bool

    public init(albumId: String?, jobIds: [String], progress: AurralAlbumProgress?, createdAlbum: Bool = false) {
        self.albumId = albumId; self.jobIds = jobIds; self.progress = progress; self.createdAlbum = createdAlbum
    }

    static func decode(_ data: Data) throws -> AurralAlbumAsked {
        guard let o = object(data) as? [String: Any] else { throw AurralError.decoding }
        let album = o.dict("album")
        let id = AurralAsk.albumId(album?["id"]) ?? AurralAsk.albumId(o["albumId"])
        let jobs = (o["jobIds"] as? [Any] ?? []).prefix(aurralListCap).compactMap(AurralAsk.jobId)
        let progress = (o.dict("albumStatus") ?? album?.dict("albumStatus")).map(AurralAlbumProgress.init(json:))
        return AurralAlbumAsked(albumId: id, jobIds: Array(jobs), progress: progress, createdAlbum: o.bool("createdAlbum") == true)
    }
}

/// What Aurral answered Get this song: already in the library (200), already on its way (202 `alreadyQueued`), or
/// asked for (202; the job's id may be null).
public enum AurralSongAsked: Sendable, Equatable {
    case alreadyOwned
    case alreadyOnTheWay(jobId: String?)
    case asked(jobId: String?)

    static func decode(_ data: Data) throws -> AurralSongAsked {
        guard let o = object(data) as? [String: Any] else { throw AurralError.decoding }
        if o.bool("alreadyOwned") == true { return .alreadyOwned }
        let job = AurralAsk.jobId(o["jobId"])
        return o.bool("alreadyQueued") == true ? .alreadyOnTheWay(jobId: job) : .asked(jobId: job)
    }
}

/// Where an album Magpie asked for stands, as the page says it (plan §8).
public enum AurralAlbumPhase: Sendable, Equatable {
    /// "Asked for": nothing has started yet.
    case asked
    /// "Getting songs: d of t".
    case gettingSongs(done: Int, of: Int)
    /// "In your library".
    case inLibrary
    /// "Couldn't get n songs" (with Try again).
    case couldntGet(Int)
    /// "Stopped".
    case stopped
    /// Fix round 1 (task M1): "Can't get this album yet": Aurral has no download source (blocked, `download_source_missing`).
    case cantGetYet
}

/// `GET /api/library/albums/:id/status` (3.0.1 `summarizeAlbum`): `{status, counts, recovery, requestGroupId}`.
public struct AurralAlbumProgress: Sendable, Equatable {
    public var status: String
    public var total: Int
    public var available: Int
    public var failed: Int
    /// Whether Aurral has any download source: a `sourceConfigured` key when sent; else from the recovery Aurral
    /// suggests (`download_source_missing` is no; `source_failed`, a source that tried, is yes); else unknown.
    public var sourceConfigured: Bool?

    init(json o: [String: Any]) {
        let counts = o.dict("counts") ?? [:]
        func count(_ key: String) -> Int { counts.int(key).flatMap { (0...100_000).contains($0) ? $0 : nil } ?? 0 }
        status = o.text("status").map { String($0.prefix(40)) } ?? ""
        total = count("total")
        available = min(count("available"), total)
        failed = count("failed")
        let recovery = o.dict("recovery")?.string("code")
        sourceConfigured = o.bool("sourceConfigured")
            ?? (recovery == "download_source_missing" ? false : recovery == "source_failed" ? true : nil)
    }

    public static func decode(_ data: Data) throws -> AurralAlbumProgress {
        guard let o = object(data) as? [String: Any] else { throw AurralError.decoding }
        return AurralAlbumProgress(json: o)
    }

    public var phase: AurralAlbumPhase {
        if status == "complete" || (total > 0 && available >= total) { return .inLibrary }
        switch status {
        case "cancelled": return .stopped
        case "failed", "partial": return .couldntGet(max(1, total - available))
        case "blocked" where sourceConfigured == false: return .cantGetYet
        case "downloading", "queued", "blocked": return total > 0 ? .gettingSongs(done: available, of: total) : .asked
        default: return .asked
        }
    }
}

/// One item of the user's activity (`GET /api/requests`, newest first; 3.0.1 `RequestItem`). Only what Magpie shows or
/// needs: the ids it may stop or try again (dropped when they aren't sendable), who asked (`requestedBy.id`), and every
/// download source id named on it, its album grab or its children (for "albums come through Lidarr").
public struct AurralActivity: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable { case onTheWay, inLibrary, couldntGet, stopped }

    public var id: String
    public var kind: String?
    public var status: String
    /// Aurral's own label (`statusLabel`): an album request stays `completed` "Requested" until it is "Downloaded".
    public var statusLabel: String?
    public var title: String?
    public var artistName: String?
    public var trackName: String?
    public var albumName: String?
    public var jobId: String?
    public var albumId: String?
    public var requestedBy: Int?
    public var requestedAt: Date?
    public var sourceIds: Set<String>

    public var isAlbum: Bool { kind == "album_requested" }

    public var state: State {
        if isAlbum, status == "completed" { return statusLabel == "Downloaded" ? .inLibrary : .onTheWay }
        return switch status {
        case "completed": .inLibrary
        case "failed": .couldntGet
        case "cancelled": .stopped
        default: .onTheWay
        }
    }

    /// Aurral's Lidarr plugin fetched it: its source id is exactly `plugin:lidarr` (Aurral's legacy "lidarr" label on
    /// every album request is not the plugin).
    public var cameThroughLidarr: Bool { sourceIds.contains("plugin:lidarr") }

    static let sourceKeys = ["source", "actualDownloadSource", "downloadSource"]

    init?(json o: [String: Any]) {
        guard let id = o.idText("id"), let status = o.text("status") else { return nil }
        self.id = id
        self.status = String(status.prefix(40))
        kind = o.text("kind").map { String($0.prefix(60)) }
        statusLabel = o.text("statusLabel").map { String($0.prefix(60)) }
        title = o.text("title")
        artistName = o.text("artistName")
        trackName = o.text("trackName")
        albumName = o.text("albumName")
        jobId = AurralAsk.jobId(o["jobId"])
        albumId = AurralAsk.albumId(o["albumId"]) ?? AurralAsk.albumId(o["libraryAlbumId"])
        requestedBy = o.dict("requestedBy")?.int("id")
        requestedAt = o.date("requestedAt") ?? o.date("createdAt")
        var sources: Set<String> = []
        func note(_ x: [String: Any]?) {
            for key in Self.sourceKeys { if let s = x?.string(key), s.count <= 100 { sources.insert(s) } }
        }
        note(o)
        note(o.dict("albumGrab"))
        for child in o.objects("children", cap: 200) { note(child); note(child.dict("albumGrab")) }
        sourceIds = sources
    }

    static func decodeList(_ data: Data) throws -> [AurralActivity] {
        guard let list = object(data) as? [Any] else { throw AurralError.decoding }
        return Array(list.lazy.compactMap { ($0 as? [String: Any]).flatMap(AurralActivity.init(json:)) }.prefix(aurralListCap))
    }
}

/// What a stop or a try again came to.
public enum AurralJobControl: Sendable, Equatable {
    case done
    /// 409: already finished (stop), or not something that can be tried again.
    case finishedAlready
    /// 404: Aurral doesn't have it (any more).
    case notFound
}

/// What any signed-in user can read about Aurral's download sources (D392): the bootstrap's `prowlarrConfigured`,
/// `ytdlpConfigured` and `deemixConfigured`. Never Aurral's plugin list (admin only, and it carries Lidarr's key).
public struct AurralSourceSignals: Sendable, Equatable {
    public var prowlarr: Bool?
    public var ytdlp: Bool?
    public var deemix: Bool?

    public init(prowlarr: Bool? = nil, ytdlp: Bool? = nil, deemix: Bool? = nil) {
        self.prowlarr = prowlarr; self.ytdlp = ytdlp; self.deemix = deemix
    }

    /// A flag said yes.
    public var anySource: Bool { prowlarr == true || ytdlp == true || deemix == true }

    static func decode(_ data: Data) -> AurralSourceSignals {
        guard let o = object(data) as? [String: Any] else { return AurralSourceSignals() }
        return AurralSourceSignals(prowlarr: o.bool("prowlarrConfigured"), ytdlp: o.bool("ytdlpConfigured"),
                                   deemix: o.bool("deemixConfigured"))
    }
}
