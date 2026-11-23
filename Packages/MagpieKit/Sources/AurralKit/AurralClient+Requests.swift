import Foundation
import MagpieCore

/// Round 29 E4 (owner, 2026-11-23, Q10; D391–D395): getting music through Aurral 3, in Aurral only. Aurral picks the
/// source itself (its Lidarr plugin for albums when that is on, else Soulseek, Usenet, torrents…), so the request is the
/// same call either way. Every write here is sent once, on the owner's tap (the only resend is the one after a 401 a
/// fresh login cured, as every Aurral call), with exactly its body and no query; ids are checked before anything is
/// built. A 403 is `notPermitted` (the account can't add music), never "sign in again". Stop and Try again are offered
/// by the app only on the user's own requests (Aurral lets an admin control anyone's).
public extension AurralClient {
    /// Get this album: `POST /api/library/albums/request` `{albumMbid, albumName, artistMbid, artistName}`.
    func askForAlbum(_ ask: AurralAlbumAsk) async throws -> AurralAlbumAsked {
        guard let body = ask.body else { throw AurralError.forbidden("album request: names") }
        return try AurralAlbumAsked.decode(try await ok(method: AurralRoute.albumRequestMethod, path: "api/library/albums/request", body: body))
    }

    /// Get this song: `POST /api/library/downloads/track` `{artistName, trackName}` plus what is known.
    func askForSong(_ ask: AurralSongAsk) async throws -> AurralSongAsked {
        guard let body = ask.body else { throw AurralError.forbidden("track request: names") }
        return try AurralSongAsked.decode(try await ok(method: AurralRoute.trackRequestMethod, path: "api/library/downloads/track", body: body))
    }

    /// An album's progress: `GET /api/library/albums/:id/status` (the library album's id, 1–12 digits).
    func albumProgress(albumId: String) async throws -> AurralAlbumProgress {
        guard AurralRoute.isDigits(Substring(albumId), max: 12) else { throw AurralError.forbidden("album status \(albumId.count) chars") }
        return try AurralAlbumProgress.decode(try await ok(method: "GET", path: "api/library/albums/" + albumId + "/status"))
    }

    /// The user's activity, newest first: `GET /api/requests` (no query).
    func activity() async throws -> [AurralActivity] {
        try AurralActivity.decodeList(try await ok(method: "GET", path: "api/requests"))
    }

    /// Stop a song: `POST /api/playlists/jobs/:jobId/cancel`. 409: it had finished; 404: Aurral doesn't have it.
    func stopSong(jobId: String) async throws -> AurralJobControl {
        guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("stop \(jobId.count) chars") }
        return try await Self.control { _ = try await ok(method: AurralRoute.jobCancelMethod, path: "api/playlists/jobs/" + jobId + "/cancel") }
    }

    /// Try a song again: `POST /api/playlists/jobs/:jobId/retry`. 409: it can't be tried again (it finished).
    func trySongAgain(jobId: String) async throws -> AurralJobControl {
        guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("try again \(jobId.count) chars") }
        return try await Self.control { _ = try await ok(method: AurralRoute.jobRetryMethod, path: "api/playlists/jobs/" + jobId + "/retry") }
    }

    /// Stop an album: `POST /api/library/albums/:id/cancel`. 404: Aurral doesn't have it.
    func stopAlbum(albumId: String) async throws -> AurralJobControl {
        guard AurralRoute.isDigits(Substring(albumId), max: 12) else { throw AurralError.forbidden("stop album \(albumId.count) chars") }
        return try await Self.control { _ = try await ok(method: AurralRoute.albumCancelMethod, path: "api/library/albums/" + albumId + "/cancel") }
    }

    /// The bootstrap (as `bootstrap(notingContract:)` reads it) and, from the same answer, the download-source flags any
    /// signed-in user may read (D392). One read.
    func bootstrapWithSources(notingContract: Bool = true) async throws -> (AurralBootstrap, AurralSourceSignals) {
        let data = try await ok(method: "GET", path: "api/health/bootstrap")
        let bootstrap = try AurralBootstrap.decode(data)
        if notingContract { await session.noteContract(bootstrap.capabilities.contract) }
        return (bootstrap, AurralSourceSignals.decode(data))
    }

    /// Whether Aurral's Soulseek client is set up (`/api/playlists/status`' `slskd.configured`); nil when it didn't say.
    func soulseekConfigured() async throws -> Bool? {
        guard let o = object(try await ok(method: "GET", path: "api/playlists/status")) as? [String: Any] else { return nil }
        return o.dict("slskd")?.bool("configured")
    }

    private static func control(_ send: () async throws -> Void) async throws -> AurralJobControl {
        do {
            try await send()
            return .done
        } catch AurralError.http(status: 409) {
            return .finishedAlready
        } catch AurralError.notFound {
            return .notFound
        }
    }
}
