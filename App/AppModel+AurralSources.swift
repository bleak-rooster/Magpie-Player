import AurralKit
import Foundation
import MagpieCore
import Observation
import Search

/// Round 29 E4 (owner, 2026-11-23, Q10, Q11; D391, D392): in Aurral only, getting music is always asked of Aurral, which
/// hands albums to Lidarr through its plugin when that is set up and uses its own sources (Soulseek, Usenet, torrents…)
/// otherwise. Magpie never reads Aurral's plugin list (admin only, and it answers Lidarr's API key, D355): it reads only
/// whether Aurral has any source at all, and learns "albums come through Lidarr" from the user's activity.
enum AurralSourceAnswer: Equatable, Sendable {
    /// Nothing said either way: treated as yes (offer, and let the first answer decide).
    case unknown
    case yes
    case no
}

/// Getting music through Aurral: what Magpie knows and what this phone asked for (AppModel+AurralRequests.swift).
@MainActor @Observable final class AurralGettingState {
    /// D392: whether Aurral can get music, and when that was read (a newer read always wins).
    var sources = AurralSourceAnswer.unknown
    @ObservationIgnored var sourcesReadAt: Date?
    /// The user's activity as last read (`GET /api/requests`), newest first; nil before the first read.
    var activity: [AurralActivity]?
    /// The last activity read failed (the list says so; it keeps the last answer).
    var activityFailed = false
    /// Activity items stopped from this phone this session (Aurral may list them as on their way a while longer).
    var stopped: Set<String> = []
    /// Albums asked for this session, by release group: their library id and progress (the album page's line).
    var albums: [MBID: AurralAlbumAskState] = [:]
    /// Things being sent now (an album's or song's key, or an activity id): a second tap sends nothing.
    var sending: Set<String> = []
    /// The account the saved requests below were read for.
    @ObservationIgnored var ownAccount: String?
    /// The requests this phone sent for that account (AppModel+AurralRequests.swift).
    @ObservationIgnored var own = AurralOwnRequests()

    /// Fix round 1 (task M2): only what belongs to one account (the sources and anything sending are left alone).
    func resetAccount() {
        activity = nil; activityFailed = false; stopped = []; albums = [:]; ownAccount = nil; own = AurralOwnRequests()
    }
}

extension AppModel {
    /// D392: "albums come through Lidarr" lasts this long after Aurral last named its Lidarr plugin on an activity item.
    nonisolated static let aurralLidarrSeenWindow: TimeInterval = 30 * 86_400
    nonisolated static let aurralLidarrSeenKeyPrefix = "magpie.aurralLidarrSeen."

    // MARK: - Lidarr and Soulseek step aside (D391)

    /// Lidarr's own screens in Magpie (Add artist and album through Lidarr, Requests from Lidarr, Missing albums,
    /// monitoring, Downloads in Lidarr) are in use: Lidarr connected, and the library isn't Aurral only.
    var lidarrInUse: Bool { lidarr != nil && !isAurralOnly }

    /// In Aurral only Magpie sends nothing to Lidarr (its client is nil) or to slskd, even with them still connected;
    /// they come back unchanged with Navidrome (with Aurral).
    /// Fix round 1 (task M9): also before the session is back (a launch waiting for unlock or finishing a switch), from
    /// the library source saved for the Aurral account.
    var lidarrStepsAside: Bool { isAurralOnly || (session == nil && savedLibrarySource == .aurralOnly) }
    var slskdStepsAside: Bool { lidarrStepsAside }

    // MARK: - Aurral's sources (D392)

    /// Whether Get this album and Get this song are offered: only a "no" read from Aurral hides them.
    var aurralCanGetMusic: Bool { aurralGetting.sources != .no }

    /// Notes what a read said about Aurral's sources, unless a newer read already spoke.
    func noteAurralSources(_ answer: AurralSourceAnswer, at date: Date? = nil) {
        let at = date ?? discover.now()
        if let last = aurralGetting.sourcesReadAt, last > at { return }
        aurralGetting.sources = answer
        aurralGetting.sourcesReadAt = at
    }

    /// From a bootstrap read (sign-in, launch, the foreground at most every 5 minutes, D79): a flag that says yes is a
    /// yes; otherwise, in Aurral only, Soulseek's status in Aurral's playlist status (read leniently); else unknown, so a
    /// "no" never outlives the next bootstrap.
    func noteAurralSourceSignals(_ signals: AurralSourceSignals) async {
        installUITestOutsideCatalogIfAsked()   // fix round 1 (I4): UI tests only
        let at = discover.now()
        guard !signals.anySource else { return noteAurralSources(.yes, at: at) }
        if isAurralOnly, !isOffline, let client = aurralClient, (try? await client.soulseekConfigured()) == true {
            return noteAurralSources(.yes, at: at)
        }
        noteAurralSources(.unknown, at: at)
    }

    /// From an album's status: Aurral 3 says whether any source is set up (D392).
    func noteAurralSources(from progress: AurralAlbumProgress?) {
        guard let configured = progress?.sourceConfigured else { return }
        noteAurralSources(configured ? .yes : .no)
    }

    /// Download songs answered 409: Aurral has no download source (D392).
    func noteAurralHasNoSource() { noteAurralSources(.no) }

    /// Fix round 1 (task I4), UI tests only (`-MagpieUITesting YES -MagpieUITestNoMusicBrainz YES`, Aurral only on a
    /// loopback Aurral): the outside pages read no tracklist, so the Get this album UI test never reaches MusicBrainz
    /// (tests never reach the public internet). A production launch never passes these arguments.
    func installUITestOutsideCatalogIfAsked() {
        guard appDefaults.string(forKey: "MagpieUITesting") == "YES", appDefaults.bool(forKey: "MagpieUITestNoMusicBrainz"),
              isAurralOnly, let host = discover.connection?.base.host()?.lowercased(), ["127.0.0.1", "localhost"].contains(host)
        else { return }
        outsideCatalogStore = OutsideCatalog(releaseGroups: { _ in [] }, releases: { _ in [] })
    }

    // MARK: - Albums come through Lidarr (D392)

    private var aurralLidarrSeenKey: String? {
        discover.connection.map { Self.aurralLidarrSeenKeyPrefix + Self.aurralAccountKey($0) }
    }

    /// When Aurral last named its Lidarr plugin on one of this account's activity items.
    var aurralLidarrSeenAt: Date? {
        guard let key = aurralLidarrSeenKey, let seconds = appDefaults.object(forKey: key) as? Double, seconds.isFinite else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// Settings' line only (it changes nothing else): Lidarr named within the last 30 days.
    var albumsThroughLidarr: Bool {
        guard let seen = aurralLidarrSeenAt else { return false }
        return discover.now().timeIntervalSince(seen) < Self.aurralLidarrSeenWindow
    }

    /// From an activity read: the newest item Aurral's Lidarr plugin fetched, if within the window, moves the date on.
    func noteAurralLidarr(in activity: [AurralActivity]) {
        let now = discover.now()
        let seen = activity.filter(\.cameThroughLidarr).map { min($0.requestedAt ?? now, now) }.max()
        guard let seen, now.timeIntervalSince(seen) < Self.aurralLidarrSeenWindow, let key = aurralLidarrSeenKey else { return }
        if let last = aurralLidarrSeenAt, last >= seen { return }
        appDefaults.set(seen.timeIntervalSince1970, forKey: key)
    }

    // MARK: - Settings › Aurral › Getting new music (D395)

    /// Which footer Settings shows, in Aurral only (nil otherwise).
    var aurralGettingFooter: AurralGettingFooter? {
        guard isAurralOnly, let bootstrap = discover.bootstrap else { return nil }   // fix round 1 (M5): unread: say nothing
        if bootstrap.user?.canAddAlbum != true { return .noPermission }
        if !aurralCanGetMusic { return .noSource }
        return albumsThroughLidarr ? .throughLidarr : .ownSources
    }
}

/// Settings › Aurral › Getting new music: which line it says (plan §8; Settings may name services).
enum AurralGettingFooter: Equatable {
    case throughLidarr, ownSources, noSource, noPermission

    var text: String {
        switch self {
        case .throughLidarr: AurralRequestCopy.footerLidarr
        case .ownSources: AurralRequestCopy.footerSources
        case .noSource: AurralRequestCopy.footerNoSource
        case .noPermission: AurralRequestCopy.footerNoPermission
        }
    }
}
