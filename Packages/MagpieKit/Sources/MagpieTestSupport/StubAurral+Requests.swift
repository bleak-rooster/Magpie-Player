import AurralKit
import Foundation

/// Round 29 E4 (owner, 2026-11-23, Q10; D391–D395): StubAurral's Aurral 3.0.1 routes for getting music, in process,
/// shapes from 3.0.1's source (`routes/library/handlers/albums.ts`, `downloads.ts`, `routes/requests.ts`,
/// `routes/playlists/handlers/jobs.ts`, `services/albumJobs.ts`, `routes/health.ts` bootstrap flags):
/// - `POST /api/library/albums/request` (addAlbum; an admin passes): 201 with the library album (`album.id` 7, then 8…),
///   `jobIds` and `albumStatus`; 400 without the four fields;
/// - `POST /api/library/downloads/track` (addAlbum): 202 `{queued, jobId}`, or 200 `alreadyOwned`, or 202 `alreadyQueued`;
/// - `GET /api/library/albums/:id/status`: the album's `{status, counts, recovery}` (404 for an album it doesn't have);
/// - `GET /api/requests`: the activity as set (`setActivity`);
/// - `POST /api/playlists/jobs/:id/cancel` and `/retry`, `POST /api/library/albums/:id/cancel`: 200, or the status set.
/// The bootstrap's `prowlarrConfigured`, `ytdlpConfigured`, `deemixConfigured` (signed in, contract 2) and the status'
/// `slskd.configured` follow `setSourceFlags` and `setSlskdConfigured`. Never `/api/plugins`: it answers 404 here, as
/// does anything else.
public struct StubAurralRequests: Sendable {
    public enum SongAnswer: Sendable { case asked, alreadyOwned, alreadyQueued }

    var songAnswer = SongAnswer.asked
    var nextAlbumId = 7
    /// Each album's status body (JSON), by library id.
    var albums: [String: Data] = [:]
    /// The activity list (JSON).
    var activity = Data("[]".utf8)
    var jobControlStatus = 200
    var prowlarr = false, ytdlp = false, deemix = false
    var slskdConfigured = true
    /// The album request answers this status instead (nil: as usual).
    var albumRequestStatus: Int?
    /// Fix round 1 (task I1): the album was already in Aurral (someone asked first): `createdAlbum` false, and its
    /// songs' jobs are the earlier request's.
    var albumAlreadyRequested = false
    /// Fix round 1 (task M3): each answer of these routes waits this long first.
    var delay: Duration = .zero

    public init() {}
}

public extension StubAurral {
    func setSongAnswer(_ answer: StubAurralRequests.SongAnswer) { requestsStub.withLock { $0.songAnswer = answer } }
    func setJobControlStatus(_ status: Int) { requestsStub.withLock { $0.jobControlStatus = status } }
    func setAlbumRequestStatus(_ status: Int?) { requestsStub.withLock { $0.albumRequestStatus = status } }
    func setAlbumAlreadyRequested(_ on: Bool) { requestsStub.withLock { $0.albumAlreadyRequested = on } }
    func setRequestsDelay(_ delay: Duration) { requestsStub.withLock { $0.delay = delay } }
    func setSourceFlags(prowlarr: Bool, ytdlp: Bool, deemix: Bool) {
        requestsStub.withLock { $0.prowlarr = prowlarr; $0.ytdlp = ytdlp; $0.deemix = deemix }
    }
    func setSlskdConfigured(_ on: Bool) { requestsStub.withLock { $0.slskdConfigured = on } }

    /// An album's progress as Aurral 3.0.1's `summarizeAlbum` answers it. `noSource`: the recovery says no download
    /// source is set up.
    func setAlbumProgress(_ albumId: String, status: String, total: Int, available: Int, failed: Int = 0,
                          noSource: Bool = false) {
        var o: [String: Any] = ["libraryId": Int(albumId) ?? 0, "status": status,
                                "counts": ["total": total, "available": available, "failed": failed,
                                           "pending": max(0, total - available - failed)],
                                "requestGroupId": "group-\(albumId)"]
        if noSource {
            o["recovery"] = ["code": "download_source_missing", "message": "No download source is configured.",
                             "action": "configure-download-source"]
        } else if failed > 0 {
            o["recovery"] = ["code": "source_failed", "message": "No download source could provide the missing tracks.",
                             "action": "retry-album"]
        }
        let data = (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
        requestsStub.withLock { $0.albums[albumId] = data }
    }

    /// The user's activity (`GET /api/requests`), newest first.
    func setActivity(_ items: [[String: Any]]) {
        let data = (try? JSONSerialization.data(withJSONObject: items)) ?? Data("[]".utf8)
        requestsStub.withLock { $0.activity = data }
    }

    /// One activity item in 3.0.1's `RequestItem` shape.
    static func activity(id: String, kind: String, status: String, track: String?, artist: String = "Jordan & the Hum",
                         jobId: String? = nil, albumId: String? = nil, requestedBy: Int? = nil,
                         albumGrabSource: String? = nil, actualSource: String? = nil,
                         requestedAt: String = "2026-11-22T09:00:00.000Z") -> [String: Any] {
        var o: [String: Any] = ["id": id, "type": "activity", "kind": kind, "requestedAt": requestedAt,
                                "status": kind == "album_requested" ? "completed" : status,
                                "title": track.map { "Queued \($0)" } ?? "Requested Blue Hour", "source": "aurral",
                                "artistName": artist, "inQueue": status == "pending" || status == "processing",
                                "statusLabel": kind == "album_requested" ? (status == "downloaded" ? "Downloaded" : "Requested") : status.capitalized]
        o["trackName"] = track ?? NSNull()
        o["jobId"] = jobId ?? NSNull()
        o["albumId"] = albumId ?? NSNull()
        o["albumName"] = "Blue Hour"
        o["requestedBy"] = requestedBy.map { ["id": $0, "username": $0 == 1 ? StubAurral.defaultUsername : "sam"] as [String: Any] } ?? NSNull()
        if let albumGrabSource { o["albumGrab"] = ["id": "grab-\(id)", "source": albumGrabSource, "phase": "done"] }
        if let actualSource { o["actualDownloadSource"] = actualSource }
        return o
    }
}

extension StubAurral {
    /// The routes above, for a signed-in `user` (nil: not one of these).
    func requestsAnswer(method: String, path: String, request: URLRequest, user: User) async throws -> (Int, Any)? {
        let parts = path.split(separator: "/").map(String.init)
        let mine = (parts.count >= 2 && parts[1] == "requests") || path.hasPrefix("/api/library/albums") || path.hasPrefix("/api/library/downloads")
            || (parts.count == 5 && parts[2] == "jobs" && (parts[4] == "cancel" || parts[4] == "retry"))
        let delay = requestsStub.withLock { $0.delay }
        if mine, delay > .zero { try await Task.sleep(for: delay) }
        let canAdd = user.role == "admin" || (user.permissions?["addAlbum"] ?? true)
        let s = requestsStub.withLock { $0 }
        func json(_ data: Data) -> Any { (try? JSONSerialization.jsonObject(with: data)) ?? [:] }
        // Aurral's verb for each write is checked by the client's allow-list; here any non-GET is the write.
        switch (method == "GET", parts) {
        case (false, ["api", "library", "albums", "request"]):
            guard canAdd else { return (403, ["error": "Forbidden", "message": "Missing permission: addAlbum"]) }
            if let status = s.albumRequestStatus { return (status, ["error": "Stub failure"]) }
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            guard ["albumMbid", "albumName", "artistMbid", "artistName"].allSatisfy({ (body[$0] as? String)?.isEmpty == false }) else {
                return (400, ["error": "albumMbid, albumName, artistMbid, and artistName are required"])
            }
            let id = requestsStub.withLock { r -> Int in defer { r.nextAlbumId += 1 }; return r.nextAlbumId }
            setAlbumProgress(String(id), status: "queued", total: 2, available: 0)
            let status = requestsStub.withLock { $0.albums[String(id)] } ?? Data()
            return (201, ["success": true, "createdArtist": false, "createdAlbum": !s.albumAlreadyRequested, "triggeredSearch": true,
                          "queued": true, "status": "queued", "requestGroupId": "group-\(id)",
                          "artist": ["id": 3, "artistName": body["artistName"] ?? "", "mbid": body["artistMbid"] ?? ""],
                          "album": ["id": id, "albumName": body["albumName"] ?? ""],
                          "jobIds": s.albumAlreadyRequested ? ["job-sam1", "job-sam2"] : ["job-a1", "job-a2"],
                          "albumStatus": json(status)])
        case (false, ["api", "library", "downloads", "track"]):
            guard canAdd else { return (403, ["error": "Forbidden", "message": "Missing permission: addAlbum"]) }
            switch s.songAnswer {
            case .alreadyOwned: return (200, ["success": true, "alreadyOwned": true, "queued": false])
            case .alreadyQueued: return (202, ["success": true, "queued": true, "jobId": "job-q1", "alreadyQueued": true])
            case .asked: return (202, ["success": true, "queued": true, "jobId": "job-s1"])
            }
        case (true, let p) where p.count == 5 && p[1] == "library" && p[2] == "albums" && p[4] == "status":
            guard let data = s.albums[p[3]] else { return (404, ["error": "Album was not found in the library"]) }
            return (200, json(data))
        case (true, ["api", "requests"]):
            return (200, json(s.activity))
        case (false, let p) where p.count == 5 && p[1] == "playlists" && p[2] == "jobs" && (p[4] == "cancel" || p[4] == "retry"):
            let ok: [String: Any] = ["success": true], refused: [String: Any] = ["error": "Stub job control"]
            return (s.jobControlStatus, s.jobControlStatus == 200 ? ok : refused)
        case (false, let p) where p.count == 5 && p[1] == "library" && p[2] == "albums" && p[4] == "cancel":
            guard canAdd else { return (403, ["error": "Forbidden"]) }
            let ok: [String: Any] = ["success": true, "cancelledJobIds": ["job-a1"]], refused: [String: Any] = ["error": "Stub"]
            return (s.jobControlStatus, s.jobControlStatus == 200 ? ok : refused)
        default:
            return nil
        }
    }

    /// The bootstrap's download-source flags (Aurral 3: signed in only).
    func withSourceFlags(_ body: [String: Any], signedIn: Bool, contract: Int) -> [String: Any] {
        guard signedIn, contract == 2 else { return body }
        let s = requestsStub.withLock { $0 }
        var o = body
        o["prowlarrConfigured"] = s.prowlarr
        o["ytdlpConfigured"] = s.ytdlp
        o["deemixConfigured"] = s.deemix
        return o
    }

    var stubSlskdConfigured: Bool { requestsStub.withLock { $0.slskdConfigured } }
}
