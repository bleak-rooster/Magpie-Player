import Foundation
import LidarrKit
import MagpieCore

/// Round 37 R37B (D580): what a lost `POST /artist` may adopt (kept out of RequestRunner.swift: only hook lines there).
///
/// The add was sent but its answer was lost (a timeout, offline, a relaunch): Lidarr may or may not have made the
/// artist. An artist with the MBID found afterwards may be the owner's own add made in the meantime (untagged, their
/// root, their profile). Taking it as Magpie's would poison the ledger fact every confinement rests on (`createdArtist`):
/// Stop looking or a failure could unmonitor an album the owner monitored (G6). So it is adopted only when it proves
/// itself the add Magpie sent; otherwise it is the owner's ("when in doubt, don't write").
extension RequestRunner {
    /// The artist is the add this request sent: it carries every tag the add carried (`magpie`, plus `magpie-find` for a
    /// Finds-mode add), sits in the root the add named (saved on the request before the POST), and has the quality
    /// profile the add set (Fast Start for a Try; "Magpie Lossless Preferred" for Add to library, D136). Anything
    /// unknown (no root saved, no tags, a profile not provisioned, Finds switched off since) is no proof.
    static func provesOwnAdd(_ artist: LidarrArtist, _ r: MagpieRequest, setup: Setup) -> Bool {
        var tags = Set(setup.tagIds)
        if !r.addToLibrary, r.plan?.mode == .finds {
            guard let finds = setup.finds else { return false }
            tags.formUnion(finds.tagIds)
        }
        guard !tags.isEmpty, tags.isSubset(of: artist.tags) else { return false }
        let profile = r.addToLibrary ? setup.libraryQualityProfileId : setup.qualityProfileId
        guard let profile, artist.qualityProfileId == profile else { return false }
        guard let sent = r.root.flatMap(PathGuard.standardize),
              let found = artist.rootFolderPath.flatMap(PathGuard.standardize) else { return false }
        return Array(sent.utf8) == Array(found.utf8)
    }

    /// The artist didn't prove itself this request's add: it is the owner's. The lost add is forgotten (saved), so
    /// nothing later treats the artist as Magpie's (`discoverAlbum`, settling, Add to library's discography search).
    func forgetUnprovenAdd(_ id: RequestID) async {
        Log.logger("requests").error("an artist found after a lost add isn't provably Magpie's; treated as the owner's")
        await mutate(id) {
            $0.addSent = false
            $0.addedAt = nil
            $0.addCommandBaseline = nil
            $0.addRefreshDone = nil
        }
    }
}
