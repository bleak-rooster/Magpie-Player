import Foundation
import LidarrKit
import MagpieCore

/// Round 37 R37B (D580): what a lost `POST /artist` may adopt (kept out of RequestRunner.swift: only hook lines there).
///
/// The add was sent but its answer was lost (a timeout, offline, a relaunch): Lidarr may or may not have made the
/// artist. An artist with the MBID found afterwards may be the owner's own add made in the meantime (untagged, their
/// root, their profile), or another add with Magpie's set-up (another device, an earlier Try). Taking it as this
/// request's would poison the ledger fact every confinement rests on (`createdArtist`): Stop looking or a failure could
/// unmonitor an album the owner monitored (G6). So it is adopted only when it proves itself the add this request sent;
/// otherwise it is the owner's ("when in doubt, don't write").
extension RequestRunner {
    /// How far Magpie's estimate of Lidarr's clock (`serverNow`, read at most once a minute) may be out.
    static let lostAddClockSkew: TimeInterval = 120
    /// How long the add could still land after it was sent: the transport's request timeout (`URLSessionTransport`).
    static let lostAddLanding: TimeInterval = 15

    /// Fix round 1 M4: this request's own artist-level ledger entry for the artist (the POST was answered and ledgered,
    /// then the request's save was lost) proves it on its own. A failed ledger read throws: the request waits.
    func ledgerProvesOwnAdd(_ id: RequestID, _ artist: LidarrArtist) async throws -> Bool {
        try await ledger.entries.contains { $0.requestId == id.description && $0.created(artist) }
    }

    /// The artist is the add this request sent, by what was saved on the request before the POST (fix round 1 M1:
    /// never today's set-up): it carries every tag the add carried (`magpie`, plus `magpie-find` for a Finds-mode add),
    /// has the quality profile it set (Fast Start for a Try; "Magpie Lossless Preferred" for Add to library, D136), sits
    /// in the root it named, has an id above every artist Lidarr had before it, and Lidarr's `added` falls within
    /// `[sent − skew, sent + landing + skew]` in Lidarr's time (fix round 1 I1). Anything unknown (a request saved
    /// before this round, no `added`) is no proof.
    static func provesOwnAdd(_ artist: LidarrArtist, _ r: MagpieRequest) -> Bool {
        guard let tags = r.addTagIds, !tags.isEmpty, Set(tags).isSubset(of: artist.tags) else { return false }
        guard let profile = r.addQualityProfileId, artist.qualityProfileId == profile else { return false }
        guard let baseline = r.addArtistBaseline, artist.id > baseline else { return false }
        guard let sentAt = r.addSentAtServer, let added = artist.added,
              added >= sentAt.addingTimeInterval(-lostAddClockSkew),
              added <= sentAt.addingTimeInterval(lostAddLanding + lostAddClockSkew) else { return false }
        guard let sent = r.root.flatMap(PathGuard.standardize),
              let found = artist.rootFolderPath.flatMap(PathGuard.standardize) else { return false }
        return Array(sent.utf8) == Array(found.utf8)
    }

    /// Saved with `addSent` before `POST /artist` (M6): what `provesOwnAdd` checks after a lost answer.
    func recordAddSent(_ r: inout MagpieRequest, tags: [Int], profile: Int, artistBaseline: Int) {
        r.addSentAtServer = serverNow()
        r.addArtistBaseline = artistBaseline
        r.addTagIds = tags
        r.addQualityProfileId = profile
    }

    /// Forgets a lost add: nothing later treats an artist as this request's add (`discoverAlbum`, settling, Add to
    /// library's discography search).
    static func forgetAdd(_ r: inout MagpieRequest) {
        r.addSent = false
        r.addedAt = nil
        r.addCommandBaseline = nil
        r.addRefreshDone = nil
        r.addSentAtServer = nil
        r.addArtistBaseline = nil
        r.addTagIds = nil
        r.addQualityProfileId = nil
    }

    /// The artist didn't prove itself this request's add: it is the owner's. The lost add is forgotten (saved).
    func forgetUnprovenAdd(_ id: RequestID) async {
        Log.logger("requests").error("an artist found after a lost add isn't provably Magpie's; treated as the owner's")
        await mutate(id) { Self.forgetAdd(&$0) }
    }
}
