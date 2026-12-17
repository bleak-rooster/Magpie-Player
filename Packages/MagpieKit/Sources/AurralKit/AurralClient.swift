import Foundation
import MagpieCore

/// Why an Aurral call didn't go through.
public enum AurralError: Error, Sendable, Equatable {
    /// Not one of `AurralRoute`'s allowed calls: refused in code, nothing sent.
    case forbidden(String)
    /// Refused: a 401 a fresh login didn't cure.
    case unauthorized
    /// Fix M2: Aurral knows the user but doesn't let them do this (403: a permission, such as accessFlow, is off).
    /// Not a lost session: never a new login, never "sign in again".
    case notPermitted
    /// Round 13: the username or password is wrong (the login answered 400 or 401).
    case badLogin
    /// Round 13: the session ended and Magpie can't log in again by itself (no saved password, or Aurral refused it):
    /// the owner signs in again in Settings.
    case signInNeeded
    /// Round 13: too many logins (Aurral allows 10 in 15 minutes).
    case rateLimited
    /// The route or the flow isn't there (404).
    case notFound
    /// Another HTTP status.
    case http(status: Int)
    /// The answer isn't Aurral's JSON.
    case decoding
    /// Refresh Flow while a run is under way: refused, nothing sent.
    case runActive
    /// Round 14: the server has no download source set up (Download songs answered 409).
    case noDownloader
    /// Round 24 B (D209): approve or deny found the song no longer held for review (Aurral's 404 "Blocked job not
    /// found" or 409 "Download job was removed"): someone or something else decided first. Nothing changed.
    case notHeldAnyMore
    /// Round 29 A fix round 1 (task I2, security M1, task M3; D354): a renamed route answered 404, but Aurral may have
    /// changed under Magpie (a fresh bootstrap names another contract, or a fresh status still lists the item). Not
    /// "gone": nothing is forgotten, and trying again sends the right spelling.
    case aurralChanged
}

/// Round 12 Y6, round 13, round 14 A1 (D81): the only calls Magpie may send to Aurral; everything else is refused in
/// code (`AurralClient.send`) and `scripts/check-writes.sh` pins the routes and the writes. Each route is its own case.
/// - Round 12/13: `GET /api/health` (version check), `GET /api/playlists/status` (flows, the worker's progress),
///   `GET /api/playlists/jobs` (each flow song), `GET /api/library/lookup/:mbid`, `POST /api/playlists/start/:flowId`
///   (Refresh Flow, only on the owner's tap), `POST /api/auth/login` and `POST /api/auth/logout`.
/// - Round 14 reads (Aurral 2.13): `GET /api/health/bootstrap` (features, permissions, download sources),
///   `GET /api/auth/me`, `GET /api/discover` (Recommended), `GET /api/discover/trending` and `.../genres/:id`,
///   `GET /api/discover/editorial`, `.../editorial/links` and `.../editorial/:id`, `GET /api/artists/:mbid/preview`,
///   `GET /api/artists/release-group/:mbid/tracks`, `GET /api/search` and `GET /api/search/unified`,
///   `GET /api/playlists/jobs/:playlistId`, and `GET /api/deezer/preview/<id>.mp3?download` (open: only
///   `PreviewResolver` sends it, never with the token; A7: Aurral sends the clip itself, never a redirect).
/// - Round 14 A7 (D111): Aurral's image proxy. `POST /api/image-proxy` with exactly `{"src": <url>}` (signed in; only
///   a picture link Aurral itself returned this session: `AurralImageProxy`) caches the picture on Aurral and answers
///   its local path; `GET /api/image-proxy/<sha256>[.ext]` (open) serves it. So the phone never loads Deezer's or
///   Apple's pictures itself.
/// - Round 14 writes, each only on the owner's tap: `POST /api/discover/editorial/:id/library` (Add flow),
///   `POST /api/discover/feedback` (Not for me), `POST /api/playlists/flows/:flowId/download` (Download songs) and
///   `POST /api/playlists/shared-playlists/:playlistId/tracks/:jobId/research` (Retry a song).
/// - Round 15 C2 (D131, fix round), each only on the owner's tap: a chart flow (a chart's top N songs) is the user's own
///   Aurral playlist: `POST /api/playlists/shared-playlists` (Create flow), `POST …/:id/tracks` (songs that come in),
///   `POST …/:id/track-removals` (songs that leave, with their files) and `DELETE …/:id` (Remove flow).
/// - Round 16: the user's own recipe flows: `POST /api/playlists/flows` (New flow), `PUT …/:id/enabled`, `PUT …/:id`
///   (Edit flow) and `DELETE …/:id` (Delete flow).
/// - Round 24 B (D207–D209), each only on the owner's tap and only on the user's own items: the two deletes above also
///   delete any of the user's own flows and shared playlists (`AurralClient+Manage.swift`: `deleteFlow`,
///   `deleteSharedPlaylist`), and `POST /api/playlists/jobs/:jobId/approve` and `/deny` decide a song Aurral held for
///   review. Never `jobs/:jobId/retry`, `/cancel`, `manual-search` or `research-missing`, and no other DELETE.
/// - Round 29 A (owner, 2026-11-23, D354): Aurral 3 (app contract 2) renamed nine of them; each new spelling is its
///   own case, sent only while the bootstrap says contract 2 (and 2.13's only while it doesn't:
///   `isAllowed(method:path:contract:)`), built only through `AurralSpelling`, with the verb of the route it renames:
///   `POST /api/playlists/static-playlists`, `POST …/:id/tracks`, `POST …/:id/track-removals`, `DELETE …/:id`,
///   `POST …/:id/tracks/:jobId/research`, `GET /api/discover/playlists`, `GET …/:provider/:id`,
///   `POST …/:provider/:id/library` (provider `deezer`, `mix` or `discovery`, never `community`) and
///   `GET /api/discover/playlists/links`. 46 routes.
/// - Round 29 E4 (owner, 2026-11-23, Q10; D393): getting music through Aurral 3 in Aurral only, each sent only while
///   the bootstrap says contract 2: `POST /api/library/albums/request` (Get this album), `POST
///   /api/library/downloads/track` (Get this song), `GET /api/library/albums/:id/status` (1–12 digits), `GET
///   /api/requests` (the user's activity, no query), and only on the user's own requests `POST
///   /api/playlists/jobs/:jobId/cancel` and `/retry` (supersedes round 24's "never retry or cancel" for these two) and
///   `POST /api/library/albums/:id/cancel`. The writes are sent once, on the owner's tap
///   (`AurralClient+Requests.swift`). 53 routes.
/// - Round 40 A1 (owner, 2026-12-15, Q3; D586): Update now on a live chart Aurral keeps, `POST
///   /api/playlists/static-playlists/:id/sync` (no body, no query; Aurral 3 only; lifts D131's refusal for this one
///   shape), sent once on the owner's tap from `AurralClient+LiveCharts.swift`. 54 routes.
/// Never `/api/settings` (every secret in clear), `/api/auth/api-key`, `/api/users`, `/api/discover/refresh` (admin),
/// `/api/discover/blocked-tags`, `/api/library/artists` (Aurral's artist add follows the admin's monitoring defaults:
/// D395), any other `/api/library/downloads/*` or album route, or `DELETE /api/library/tracks/*` (deletes Lidarr's
/// file). Round 29 A (D355): nor Aurral 3's community playlists, friends, people, blends, pairing, sessions, members,
/// plugins (admin only, and it answers Lidarr's key: D392), MCP, play queue, radio, API keys or the JSON library list.
public enum AurralRoute: CaseIterable, Sendable {
    case health, playlistsStatus, playlistsJobs, libraryLookup, startFlow, login, logout
    case bootstrap, authMe, recommendations, trending, trendingGenre, editorialShelf, editorialLinks, editorialPlaylist
    case editorialAdd, discoverFeedback, artistPreview, releaseGroupTracks, search, searchUnified, playlistJobsById
    case flowDownload, trackResearch, deezerPreview, imageProxy, imageProxyFile
    case chartFlowCreate, chartFlowAppend, chartFlowRemoveSongs, chartFlowDelete
    case recipeFlowCreate, recipeFlowTurnOn, recipeFlowUpdate, recipeFlowDelete
    case jobApprove, jobDeny
    case staticPlaylistCreate, staticPlaylistAppend, staticPlaylistRemoveSongs, staticPlaylistDelete, staticTrackResearch
    case browseShelf, browseDetail, browseAdd, browseLinks
    // Round 29 E4
    case aurralAlbumRequest, aurralTrackRequest, aurralAlbumStatus, aurralRequests, aurralJobCancel, aurralJobRetry
    case aurralAlbumCancel
    // Round 29 E4 end
    case staticPlaylistSync   // Round 40 A1 (D586)

    var method: String {
        switch self {
        case .health, .playlistsStatus, .playlistsJobs, .libraryLookup: "GET"
        case .startFlow: Self.startMethod
        case .login, .logout: Self.sessionMethod
        case .bootstrap, .authMe, .recommendations, .trending, .trendingGenre, .editorialShelf, .editorialLinks,
             .editorialPlaylist, .artistPreview, .releaseGroupTracks, .search, .searchUnified, .playlistJobsById,
             .deezerPreview, .imageProxyFile, .browseShelf, .browseDetail, .browseLinks: "GET"
        case .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch, .browseAdd, .staticTrackResearch: Self.discoverWriteMethod
        case .imageProxy: Self.imageProxyMethod
        case .chartFlowCreate, .staticPlaylistCreate: Self.chartFlowCreateMethod
        case .chartFlowAppend, .staticPlaylistAppend: Self.chartFlowAppendMethod
        case .chartFlowRemoveSongs, .staticPlaylistRemoveSongs: Self.chartFlowRemoveSongsMethod
        case .chartFlowDelete, .staticPlaylistDelete: Self.chartFlowDeleteMethod
        case .recipeFlowCreate: Self.recipeFlowCreateMethod
        case .recipeFlowTurnOn: Self.recipeFlowTurnOnMethod
        case .recipeFlowUpdate: Self.recipeFlowUpdateMethod
        case .recipeFlowDelete: Self.recipeFlowDeleteMethod
        case .jobApprove, .jobDeny: Self.heldSongMethod
        case .aurralAlbumStatus, .aurralRequests: "GET"   // Round 29 E4 (D393)
        case .aurralAlbumRequest: Self.albumRequestMethod
        case .aurralTrackRequest: Self.trackRequestMethod
        case .aurralJobCancel: Self.jobCancelMethod
        case .aurralJobRetry: Self.jobRetryMethod
        case .aurralAlbumCancel: Self.albumCancelMethod
        case .staticPlaylistSync: Self.staticPlaylistSyncMethod   // Round 40 A1 (D586)
        }
    }

    /// Round 29 A (D353, D354): the contract a route's spelling belongs to; nil for a route both contracts spell alike.
    var spelling: AurralContract? {
        switch self {
        case .editorialShelf, .editorialLinks, .editorialPlaylist, .editorialAdd, .trackResearch, .chartFlowCreate,
             .chartFlowAppend, .chartFlowRemoveSongs, .chartFlowDelete: .v1_213
        case .staticPlaylistCreate, .staticPlaylistAppend, .staticPlaylistRemoveSongs, .staticPlaylistDelete,
             .staticTrackResearch, .browseShelf, .browseDetail, .browseAdd, .browseLinks: .v2_3x
        case .aurralAlbumRequest, .aurralTrackRequest, .aurralAlbumStatus, .aurralRequests, .aurralJobCancel,
             .aurralJobRetry, .aurralAlbumCancel: .v2_3x   // Round 29 E4 (D393): Aurral 3 only
        case .staticPlaylistSync: .v2_3x   // Round 40 A1 (D586): Aurral 3 only
        default: nil
        }
    }

    /// Whether the call carries the session token (`/api/health` is public; the login has nothing to carry yet; the
    /// preview is open, and asked with `?download` only: A7).
    var isAuthorised: Bool {
        switch self {
        case .health, .login, .deezerPreview, .imageProxyFile: false
        default: true
        }
    }

    /// The only query names the route may carry (round 14): anything else is refused.
    public var queryNames: [String] {
        switch self {
        case .recommendations: ["limit", "offset"]
        case .search: ["q", "scope", "limit", "offset"]
        case .searchUnified: ["q", "mode", "limit"]
        case .editorialLinks: ["artist", "album", "albumId"]
        case .browseLinks: ["artist", "album", "albumId", "track"]
        case .artistPreview: ["artistName"]
        case .releaseGroupTracks: ["artistMbid", "artistName", "albumTitle", "deezerAlbumId"]
        case .deezerPreview: ["download"]
        default: []
        }
    }

    // G1 allowlist: aurral start flow (Refresh Flow, the one write Magpie sends to Aurral's data).
    static let startMethod = "POST"
    // G1 allowlist: aurral session (round 13: the login and logout, which change only Aurral's own sessions).
    static let sessionMethod = "POST"
    // G1 allowlist: aurral discover writes (round 14: Add flow, Not for me, Download songs, Retry a song).
    static let discoverWriteMethod = "POST"
    // G1 allowlist: aurral image proxy (round 14 A7: Aurral caches a picture it named, in its own image cache).
    static let imageProxyMethod = "POST"
    // G1 allowlist: aurral chart flows (round 15 C2, D131: a chart's top N as the user's own Aurral playlist; made,
    // given its songs again and removed only on the owner's tap).
    static let chartFlowCreateMethod = "POST"
    // G1 allowlist: aurral chart flows (Songs: N and Refresh now add the songs that come in).
    static let chartFlowAppendMethod = "POST"
    // G1 allowlist: aurral chart flows (Songs: N and Refresh now take out the songs that leave, with their files).
    static let chartFlowRemoveSongsMethod = "POST"
    // G1 allowlist: aurral chart flows (Remove flow).
    static let chartFlowDeleteMethod = "DELETE"
    // G1 allowlist: aurral recipe flows (round 16: the user's own flows, made from a recipe on their tap).
    static let recipeFlowCreateMethod = "POST"
    // G1 allowlist: aurral recipe flows (a flow just made is turned on, so its songs download at once; never off).
    static let recipeFlowTurnOnMethod = "PUT"
    // G1 allowlist: aurral recipe flows (Edit flow: only the recipe fields that changed).
    static let recipeFlowUpdateMethod = "PUT"
    // G1 allowlist: aurral recipe flows (Delete flow).
    static let recipeFlowDeleteMethod = "DELETE"
    // G1 allowlist: aurral held songs (round 24 B, D209: approve or deny a song Aurral held for review, own items only,
    // on the owner's tap).
    static let heldSongMethod = "POST"
    // Round 29 E4
    // G1 allowlist: aurral requests (round 29 E4, D393: Get this album, Aurral 3 only, once on the owner's tap).
    static let albumRequestMethod = "POST"
    // G1 allowlist: aurral requests (Get this song).
    static let trackRequestMethod = "POST"
    // G1 allowlist: aurral requests (Stop a song the user asked for, after "Stop getting this song?").
    static let jobCancelMethod = "POST"
    // G1 allowlist: aurral requests (Try again on a song the user asked for that failed or was stopped).
    static let jobRetryMethod = "POST"
    // G1 allowlist: aurral requests (Stop an album the user asked for, after "Stop getting this album?").
    static let albumCancelMethod = "POST"
    // Round 29 E4 end
    // G1 allowlist: aurral live charts (round 40 A1, D586: Update now on a live chart Aurral keeps, Aurral 3 only,
    // once on the owner's tap).
    static let staticPlaylistSyncMethod = "POST"

    /// `<sha256 hex>` or `<sha256 hex>.<ext>`, as Aurral's image proxy names its cached pictures.
    static func isImageProxyKey(_ s: Substring) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, parts[0].count == 64,
              parts[0].unicodeScalars.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else { return false }
        guard parts.count == 2 else { return true }
        return (1...5).contains(parts[1].count)
            && parts[1].unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
    }

    /// Plain ids only: letters, digits, `-` and `_` (an id with anything else would name another route).
    static func isPlainId(_ s: Substring) -> Bool {
        !s.isEmpty && s.count <= 100 && s.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_"
        }
    }

    /// 1 to `max` ASCII digits (Deezer ids, Aurral's genre ids).
    static func isDigits(_ s: Substring, max: Int) -> Bool {
        !s.isEmpty && s.count <= max && s.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
    }

    /// A MusicBrainz id, as Aurral checks it.
    static func isMBID(_ s: Substring) -> Bool { MBID(String(s)) != nil && UUID(uuidString: String(s)) != nil }

    /// `<deezer track id>.mp3`, as Aurral's preview route takes it.
    static func isPreviewFile(_ s: Substring) -> Bool {
        s.hasSuffix(".mp3") && isDigits(s.dropLast(4), max: 20)
    }

    /// The route `method path` is, if it is an allowed one; `path` is relative to the Aurral base, exactly as sent
    /// (no leading slash, no query, no encoding).
    static func route(method: String, path: String) -> AurralRoute? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }), parts[0] == "api" else { return nil }
        let rest = Array(parts.dropFirst())
        let route: AurralRoute? = switch rest.count {
        case 1 where rest[0] == "health": .health
        case 2 where rest == ["playlists", "status"]: .playlistsStatus
        case 2 where rest == ["playlists", "jobs"]: .playlistsJobs
        case 3 where rest[0] == "library" && rest[1] == "lookup" && MBID(String(rest[2])) != nil
            && UUID(uuidString: String(rest[2])) != nil: .libraryLookup
        case 3 where rest[0] == "playlists" && rest[1] == "start" && isPlainId(rest[2]): .startFlow
        case 2 where rest == ["auth", "login"]: .login
        case 2 where rest == ["auth", "logout"]: .logout
        case 2 where rest == ["health", "bootstrap"]: .bootstrap
        case 2 where rest == ["auth", "me"]: .authMe
        case 1 where rest[0] == "discover": .recommendations
        case 2 where rest == ["discover", "trending"]: .trending
        case 4 where rest[0] == "discover" && rest[1] == "trending" && rest[2] == "genres" && isDigits(rest[3], max: 6): .trendingGenre
        case 2 where rest == ["discover", "editorial"]: .editorialShelf
        case 3 where rest == ["discover", "editorial", "links"]: .editorialLinks
        case 3 where rest[0] == "discover" && rest[1] == "editorial" && isDigits(rest[2], max: 20): .editorialPlaylist
        case 4 where rest[0] == "discover" && rest[1] == "editorial" && isDigits(rest[2], max: 20) && rest[3] == "library": .editorialAdd
        case 2 where rest == ["discover", "feedback"]: .discoverFeedback
        case 3 where rest[0] == "artists" && isMBID(rest[1]) && rest[2] == "preview": .artistPreview
        case 4 where rest[0] == "artists" && rest[1] == "release-group" && isMBID(rest[2]) && rest[3] == "tracks": .releaseGroupTracks
        case 1 where rest[0] == "search": .search
        case 2 where rest == ["search", "unified"]: .searchUnified
        case 3 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]): .playlistJobsById
        case 4 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && rest[3] == "download": .flowDownload
        case 6 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && rest[3] == "tracks"
            && isPlainId(rest[4]) && rest[5] == "research": .trackResearch
        case 3 where rest[0] == "deezer" && rest[1] == "preview" && isPreviewFile(rest[2]): .deezerPreview
        case 1 where rest[0] == "image-proxy": .imageProxy
        case 2 where rest[0] == "image-proxy" && isImageProxyKey(rest[1]): .imageProxyFile
        case 2 where rest == ["playlists", "shared-playlists"]: .chartFlowCreate
        case 4 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && rest[3] == "tracks": .chartFlowAppend
        case 4 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && rest[3] == "track-removals": .chartFlowRemoveSongs
        case 3 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && method == chartFlowDeleteMethod: .chartFlowDelete
        case 2 where rest == ["playlists", "flows"]: .recipeFlowCreate
        case 4 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && rest[3] == "enabled": .recipeFlowTurnOn
        case 3 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && method == recipeFlowUpdateMethod: .recipeFlowUpdate
        case 3 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && method == recipeFlowDeleteMethod: .recipeFlowDelete
        case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "approve": .jobApprove
        case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "deny": .jobDeny
        case 2 where rest == ["playlists", "static-playlists"]: .staticPlaylistCreate
        case 4 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "tracks": .staticPlaylistAppend
        case 4 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "track-removals": .staticPlaylistRemoveSongs
        case 3 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && method == chartFlowDeleteMethod: .staticPlaylistDelete
        case 6 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "tracks"
            && isPlainId(rest[4]) && rest[5] == "research": .staticTrackResearch
        case 2 where rest == ["discover", "playlists"]: .browseShelf
        case 3 where rest == ["discover", "playlists", "links"]: .browseLinks
        case 4 where rest[0] == "discover" && rest[1] == "playlists" && AurralSpelling.isBrowseId(provider: String(rest[2]), id: String(rest[3])): .browseDetail
        case 5 where rest[0] == "discover" && rest[1] == "playlists" && rest[2] == "deezer" && isDigits(rest[3], max: 20)
            && rest[4] == "library": .browseAdd
        // Round 29 E4 (D393): getting music through Aurral 3 (Aurral only).
        case 3 where rest == ["library", "albums", "request"]: .aurralAlbumRequest
        case 3 where rest == ["library", "downloads", "track"]: .aurralTrackRequest
        case 4 where rest[0] == "library" && rest[1] == "albums" && isDigits(rest[2], max: 12) && rest[3] == "status": .aurralAlbumStatus
        case 1 where rest[0] == "requests": .aurralRequests
        case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "cancel": .aurralJobCancel
        case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "retry": .aurralJobRetry
        case 4 where rest[0] == "library" && rest[1] == "albums" && isDigits(rest[2], max: 12) && rest[3] == "cancel": .aurralAlbumCancel
        // Round 29 E4 end
        // Round 40 A1 (D586): Update now on a live chart Aurral keeps (Aurral 3 only).
        case 4 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "sync": .staticPlaylistSync
        default: nil
        }
        guard let route, route.method == method else { return nil }
        return route
    }

    public static func isAllowed(method: String, path: String) -> Bool { route(method: method, path: path) != nil }

    /// Round 29 A (D354): the call is allowed and spelled for `contract` (a renamed route only to its own contract).
    /// Fix round 1 (task I2, security M1): `.none` (no contract known) refuses every renamed route, in both spellings.
    static func isAllowed(method: String, path: String, contract: AurralContract) -> Bool {
        guard let spelling = route(method: method, path: path)?.spelling else { return isAllowed(method: method, path: path) }
        return spelling == contract
    }

    /// The call is allowed with exactly these query names (each at most once, each one the route takes).
    static func isAllowed(method: String, path: String, query: [URLQueryItem]) -> Bool {
        guard let route = route(method: method, path: path) else { return false }
        let names = query.map(\.name)
        return Set(names).count == names.count && names.allSatisfy(route.queryNames.contains)
    }
}

/// Aurral's JSON API (`<base>/api`), limited to `AurralRoute`'s calls, signed in as a user (round 13: Aurral's
/// playlists are per user; the API key is gone). The session token is sent only as `Authorization: Bearer` (never in a
/// URL), logged only redacted, and hidden from the client's description; a 401 logs in again once through the
/// `AurralSession` (with the saved password) and sends the call again.
public struct AurralClient: Sendable, CustomDebugStringConvertible, CustomReflectable {
    public let base: URL
    let session: AurralSession
    private let transport: HTTPTransport
    private let log: @Sendable (String) -> Void

    /// `log` receives each request's sanitised line (tests); by default the "aurral" logger, at debug level.
    public init(base: URL, session: AurralSession, transport: HTTPTransport, log: (@Sendable (String) -> Void)? = nil) {
        self.base = base
        self.session = session
        self.transport = transport
        self.log = log ?? Self.defaultLog
    }

    /// S14 M1 (D115): the most of any Aurral answer Magpie reads (its JSON runs to tens of KB; a bigger one is refused
    /// as it streams, before it is parsed).
    public static let maxResponseBytes = 8 * 1024 * 1024

    static let defaultLog: @Sendable (String) -> Void = { line in Log.logger("aurral").debug("\(line, privacy: .public)") }

    public var debugDescription: String { "AurralClient(\(Redactor.sanitize(base)))" }
    public var customMirror: Mirror { Mirror(self, children: ["base": Redactor.sanitize(base)]) }

    // MARK: - Signing in (round 13)

    /// Logs in as `username` (`POST /api/auth/login`, the password only in the JSON body). Throws `badLogin` for a
    /// wrong username or password, `rateLimited` after too many tries.
    public static func signIn(base: URL, username: String, password: String, transport: HTTPTransport,
                              log: (@Sendable (String) -> Void)? = nil) async throws -> AurralLogin {
        try await logIn(base: base, username: username, password: password, transport: transport, log: log ?? defaultLog)
    }

    private static func logIn(base: URL, username: String, password: String, transport: HTTPTransport,
                              log: @escaping @Sendable (String) -> Void) async throws -> AurralLogin {
        let body = try JSONSerialization.data(withJSONObject: ["username": username, "password": password])
        let (data, response) = try await send(base: base, method: AurralRoute.sessionMethod, path: "api/auth/login",
                                              token: nil, body: body, contract: .none, transport: transport, log: log)
        switch response.statusCode {
        case 200..<300: return try AurralLogin.decode(data)
        // S14 L1 (D117): only 400/401 say the username or password is wrong. A 403 (a proxy or firewall in front of
        // Aurral, a blocked address) is another failure: the saved password is kept and the session backs off.
        case 400, 401: throw AurralError.badLogin
        case 429: throw AurralError.rateLimited
        case 404: throw AurralError.notFound
        default: throw AurralError.http(status: response.statusCode)
        }
    }

    /// Ends the session in Aurral (`POST /api/auth/logout`). Never logs in again for it: a session Aurral already
    /// forgot is as good as ended.
    public func logout() async throws {
        guard let token = await session.currentToken else { return }
        let (_, response) = try await send(method: AurralRoute.sessionMethod, path: "api/auth/logout", token: token)
        guard (200..<300).contains(response.statusCode) || response.statusCode == 401 else {
            throw AurralError.http(status: response.statusCode)
        }
    }

    // MARK: - The calls

    /// Aurral's version (`appVersion`) and how it compares with 2.10.0, which this is built for. Public on 2.10: sent
    /// without the token.
    public func health() async throws -> AurralHealth {
        AurralHealth.decode(try await ok(method: "GET", path: "api/health"))
    }

    /// The flows and the worker's progress, kept to the signed-in user's flows (Aurral shows an admin everyone's).
    public func status() async throws -> AurralStatus {
        let status = try AurralStatus.decode(try await ok(method: "GET", path: "api/playlists/status"))
        return status.scoped(to: await session.user)   // Z1 fix M3: no user, no flows
    }

    /// Every flow song Aurral knows. Nil when this Aurral has no such route (404): tolerated.
    public func jobs() async throws -> [AurralJob]? {
        do { return try AurralJob.decodeList(try await ok(method: "GET", path: "api/playlists/jobs")) }
        catch AurralError.notFound { return nil }
    }

    /// Whether Aurral's own library has the artist. A missing route reads as "not there".
    public func artistLookup(mbid: MBID) async throws -> AurralArtistLookup? {
        do { return AurralArtistLookup.decode(try await ok(method: "GET", path: "api/library/lookup/" + mbid.rawValue)) }
        catch AurralError.notFound { return AurralArtistLookup(exists: false) }
    }

    /// Refresh Flow: Aurral regenerates the flow and replaces its songs. Only on the owner's confirmed tap; the caller
    /// checks no run is active first (`AurralStatus.isRunActive`).
    public func startFlow(_ flowId: String) async throws -> AurralStartResult {
        guard AurralRoute.isPlainId(Substring(flowId)) else { throw AurralError.forbidden("start \(flowId.count) chars") }
        let body = Data("{}".utf8)
        return AurralStartResult.decode(try await ok(method: AurralRoute.startMethod, path: "api/playlists/start/" + flowId,
                                                     body: body))
    }

    // MARK: - Plumbing (the one place a request is built)

    /// Sends the call with the session's token; on a 401, logs in again once (shared with any other call that met
    /// it) and sends it again.
    func ok(method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        let authorised = AurralRoute.route(method: method, path: path)?.isAuthorised ?? true
        let logIn: @Sendable (String, String) async throws -> AurralLogin = { [base, transport, log] username, password in
            try await Self.logIn(base: base, username: username, password: password, transport: transport, log: log)
        }
        let token = authorised ? try await session.token(logIn: logIn) : nil
        var (data, response) = try await send(method: method, path: path, query: query, token: token, body: body)
        if authorised, response.statusCode == 401 {
            let fresh = try await session.renew(after: token, logIn: logIn)
            (data, response) = try await send(method: method, path: path, query: query, token: fresh, body: body)
        }
        switch response.statusCode {
        case 200..<300:
            // Round 14 A7 (D111): the picture links a read named, the only ones the image proxy may be asked for.
            if method == "GET" { await session.noteImageSources(AurralImageProxy.pictureLinks(in: data)) }
            return data
        case 401: throw AurralError.unauthorized
        case 403: throw AurralError.notPermitted
        case 404: throw AurralError.notFound
        default: throw AurralError.http(status: response.statusCode)
        }
    }

    /// Sends `method path` only when it is one of `AurralRoute`'s calls, with only the query names that route takes;
    /// anything else is refused before a request is even built. Round 29 A (D354): and only spelled for the contract
    /// the session's last bootstrap read named.
    func send(method: String, path: String, query: [URLQueryItem] = [], token: String? = nil,
              body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        try await Self.send(base: base, method: method, path: path, query: query, token: token, body: body,
                            contract: await session.contract, transport: transport, log: log)
    }

    /// Round 29 A (D353): the contract the session's last bootstrap read named (`AurralSpelling` spells by it).
    public var contract: AurralContract { get async { await session.contract } }

    private static func send(base: URL, method: String, path: String, query: [URLQueryItem] = [], token: String?,
                             body: Data?, contract: AurralContract, transport: HTTPTransport,
                             log: @Sendable (String) -> Void) async throws -> (Data, HTTPURLResponse) {
        guard AurralRoute.isAllowed(method: method, path: path),
              AurralRoute.isAllowed(method: method, path: path, contract: contract),
              AurralRoute.isAllowed(method: method, path: path, query: query),
              let url = ServerEndpoint(bases: [base]).url(base, path: path, query: query)
        else { throw AurralError.forbidden("\(method) \(path)") }
        var request = URLRequest(url: url)
        // G1 allowlist: aurral start flow, aurral session, aurral discover writes. The verb is GET, or POST for the
        // start, login, logout and round-14 write routes only (checked just above).
        request.httpMethod = method
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        log(Log.describe(request))
        do {
            return try await transport.send(request, maxBytes: maxResponseBytes)
        } catch is ResponseTooLarge {
            throw AurralError.decoding   // S14 M1 (D115): no Aurral answer Magpie reads is anywhere near this big
        }
    }
}
