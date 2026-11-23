import Foundation
import MagpieCore

/// Round 29 A (owner, 2026-11-23): the app contract this Aurral speaks, as far as Magpie vouches for it (D352).
/// `AurralSpelling` reads it to name the paths Aurral 3 renamed, and `AurralRoute` refuses a path spelled for the other
/// contract. Anything Magpie never checked is `.none`, which keeps 2.13's spelling (none of those features is on then).
public enum AurralContract: Sendable, Equatable, Hashable {
    /// Aurral 2.13 or a later 2.x on app contract 1.
    case v1_213
    /// Aurral 3.x on app contract 2.
    case v2_3x
    /// 2.10–2.12, a contract 2 before Aurral 3, contract 3 or later, or nothing read yet.
    case none
}

/// Round 14 A1 (D79): what this Aurral can do, from `GET /api/health/bootstrap`'s API contract
/// (`api.version`, `api.features`, Aurral 2.13 `config/apiContract.ts`) and its version. Every round-14 route was
/// checked against 2.13.0's source, so each capability needs 2.13 or later, API contract version 1, and its feature
/// flag. Round 29 A (D352): Aurral 3.x on contract 2 has every one of them (implied there). Anything else (2.10,
/// which has no contract; 2.11 and 2.12, whose shapes Magpie never checked; contract 2 before 3.0; contract 3 or
/// later) gets `.none`: today's behaviour.
public struct AurralCapabilities: Sendable, Equatable {
    /// `GET /api/discover` (per-user recommended artists).
    public var recommendations = false
    /// `GET /api/discover/trending` and the genre charts.
    public var trending = false
    /// `GET /api/discover/editorial` and `/:id`, and Add flow (`POST /api/discover/editorial/:id/library`).
    public var editorialPlaylists = false
    /// `GET /api/discover/editorial/links` (artist and album MBIDs for a Deezer song).
    public var editorialLinks = false
    /// `GET /api/artists/:mbid/preview` (an artist's top songs with previews).
    public var artistPreview = false
    /// `GET /api/search/unified` and `GET /api/search`.
    public var search = false
    /// `GET /api/artists/release-group/:mbid/tracks`.
    public var releaseGroupTracks = false
    /// `POST /api/discover/feedback` (Not for me).
    public var discoverFeedback = false
    /// `POST /api/playlists/flows/:flowId/download` (Download songs, for a flow made with auto-download off).
    public var flowDownload = false
    /// `POST /api/playlists/shared-playlists/:playlistId/tracks/:jobId/research` (Retry a song that didn't download).
    public var trackResearch = false
    /// `GET /api/playlists/jobs/:playlistId` (one flow's songs and their progress).
    public var playlistJobsById = false
    /// Round 24 B (D207): Delete flow / Delete playlist (`DELETE /api/playlists/flows/:id`,
    /// `DELETE /api/playlists/shared-playlists/:id`) and a held song's Approve / Try another source
    /// (`POST /api/playlists/jobs/:jobId/approve`, `/deny`), all checked against 2.13's flows.
    public var manage = false

    /// Round 29 A (D352): which contract the routes are spelled for (`.none` with every capability off).
    public var contract = AurralContract.none

    /// Nothing new: Aurral 2.10 (and anything Magpie can't vouch for).
    public static let none = AurralCapabilities()

    /// The minimum version every round-14 route was checked against.
    public static let checkedAgainst = (major: 2, minor: 13)
    /// Round 29 A (D352): the first Aurral on app contract 2, checked against 3.0.1.
    public static let contract2Since = (major: 3, minor: 0)

    init() {}

    public init(appVersion: String?, apiVersion: Int?, features: Set<String>) {
        // Round 29 A (owner, 2026-11-23, D352): contract 2 implies every capability contract 1 listed (Aurral 3.0.1's
        // app contract: `features` names only what came after). Each route was re-checked against 3.0.1 (plan §2.3):
        // the renamed ones are spelled by `AurralSpelling`, the rest are unchanged. Contract 2 before Aurral 3, and
        // contract 3 or later, are shapes Magpie never checked: `.none`.
        if apiVersion == 2, let version = AurralVersion.numbers(appVersion),
           version >= (Self.contract2Since.major, Self.contract2Since.minor) {
            contract = .v2_3x
            recommendations = true; editorialPlaylists = true; editorialLinks = true; artistPreview = true
            search = true; releaseGroupTracks = true; discoverFeedback = true; trending = true
            flowDownload = true; trackResearch = true; playlistJobsById = true; manage = true
            return
        }
        guard apiVersion == 1, let version = AurralVersion.numbers(appVersion),
              version >= (Self.checkedAgainst.major, Self.checkedAgainst.minor) else { return }
        contract = .v1_213
        let discover = features.contains("discover")
        let flows = features.contains("flows")
        recommendations = discover
        editorialPlaylists = discover
        editorialLinks = discover
        artistPreview = discover
        search = discover
        releaseGroupTracks = discover
        discoverFeedback = discover
        trending = features.contains("trending")
        flowDownload = flows && features.contains("flowAutoDownload")
        trackResearch = flows
        playlistJobsById = flows
        manage = flows
    }

    /// Round 24 B (D207): whether `user` may delete their flows and playlists and decide their held songs here: this
    /// Aurral has the routes and the user has Aurral's accessFlow (an admin passes; permissions Aurral didn't send fail
    /// closed, as `canAddFlow`). The caller still offers them on the user's own items only.
    public func canManage(as user: AurralUser?) -> Bool { manage && user?.canAddFlow == true }

    /// Any of Discover, Recommended or Trending.
    public var anyDiscover: Bool { recommendations || trending || editorialPlaylists }
}

/// One of Aurral's download sources (`downloadSources.<id>`: Soulseek, Usenet, yt-dlp, Deemix...).
public struct AurralDownloadSource: Sendable, Equatable, Hashable {
    public var id: String
    public var label: String?
    public var enabled: Bool
    public var configured: Bool
    /// Lower first (Aurral tries sources in this order).
    public var priority: Int?

    public init(id: String, label: String? = nil, enabled: Bool, configured: Bool, priority: Int? = nil) {
        self.id = id; self.label = label; self.enabled = enabled; self.configured = configured; self.priority = priority
    }
}

/// Round 14 A1 (D79): `GET /api/health/bootstrap`. Open on Aurral, but its `user` and `downloadSources` come only to a
/// signed-in caller, so Magpie sends it with the session (an authorised route, like every other read).
public struct AurralBootstrap: Sendable, Equatable {
    public var appVersion: String?
    /// The API contract's version (`api.version`); nil before 2.11.
    public var apiVersion: Int?
    public var features: Set<String>
    /// The signed-in user with their permissions (absent when the call wasn't signed in).
    public var user: AurralUser?
    /// The download sources in Aurral's priority order; nil when Aurral didn't say (signed out, or 2.10).
    public var downloadSources: [AurralDownloadSource]?

    public init(appVersion: String?, apiVersion: Int?, features: Set<String>, user: AurralUser? = nil,
                downloadSources: [AurralDownloadSource]? = nil) {
        self.appVersion = appVersion; self.apiVersion = apiVersion; self.features = features; self.user = user
        self.downloadSources = downloadSources
    }

    public var capabilities: AurralCapabilities {
        AurralCapabilities(appVersion: appVersion, apiVersion: apiVersion, features: features)
    }

    /// The sources that are set up and switched on, in priority order.
    public var configuredDownloaders: [AurralDownloadSource] { (downloadSources ?? []).filter { $0.configured && $0.enabled } }

    /// Whether Aurral can download songs for a flow: nil when it didn't say (Add flow then doesn't warn). Round 29 A
    /// (D352): always nil on contract 2 (Aurral 3 sends no `downloadSources`; its download sources are plugins).
    public var hasDownloader: Bool? {
        guard capabilities.contract != .v2_3x else { return nil }
        return downloadSources.map { _ in !configuredDownloaders.isEmpty }
    }

    public static func decode(_ data: Data) throws -> AurralBootstrap {
        guard let o = object(data) as? [String: Any] else { throw AurralError.decoding }
        let api = o.dict("api")
        let features = Set((api?["features"] as? [Any] ?? []).prefix(200).compactMap { $0 as? String }.filter { $0.count <= 100 })
        var sources: [AurralDownloadSource]?
        if let raw = o.dict("downloadSources") {
            sources = raw.compactMap { key, value -> AurralDownloadSource? in
                guard let s = value as? [String: Any], key.count <= 100 else { return nil }
                return AurralDownloadSource(id: s.text("id") ?? key, label: s.text("label"), enabled: s.bool("enabled") == true,
                                            configured: s.bool("configured") == true, priority: s.int("priority"))
            }
            .sorted { ($0.priority ?? .max, $0.id) < ($1.priority ?? .max, $1.id) }
        }
        return AurralBootstrap(appVersion: o.string("appVersion"), apiVersion: api?.int("version"), features: features,
                               user: AurralUser.decode(o["user"]), downloadSources: sources)
    }
}

extension AurralVersion {
    /// `major.minor` of a version like "2.13.0" or "v2.13.0"; nil when it isn't one.
    static func numbers(_ version: String?) -> (Int, Int)? {
        guard var text = version?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let numbers = text.split(separator: ".").prefix(2).map { Int($0.prefix { $0.isNumber }) }
        guard numbers.count == 2, let major = numbers[0], let minor = numbers[1] else { return nil }
        return (major, minor)
    }
}
