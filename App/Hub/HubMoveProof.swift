import Foundation
import LidarrKit
import MagpieCore
import NavidromeKit

/// Round 43 I2 (owner answer 7, 2026-12-18; plan D-P24, D-P25; D691, D692): the proofs a move needs before anything is
/// carried. Pure rules over readers handed in, so the tests drive them directly. Every read is fresh, through the Magpie
/// server, and reads only. A read that fails is "couldn't check" (nothing changes); a mismatch is "not the same" (nothing
/// carried). A username alone is never proof.
enum HubMoveProof {
    enum Outcome: Equatable, Sendable {
        case same
        case notTheSame
        case couldntCheck
    }

    /// The most songs sampled (D-P24).
    static let maxSamples = 20
    /// The most ledger entries proven; a longer ledger is unproven (D-P25).
    static let maxLedgerEntries = 500

    /// A song the phone knows, as it knew it.
    struct Sample: Equatable, Sendable {
        var songId: String
        var title: String
        var albumId: String?
        var duration: TimeInterval
        /// Downloads only (the server's suffix as recorded; compared when the file is the original).
        var suffix: String?
    }

    // MARK: - (1) the username

    /// The Magpie server's saved upstream username equals the direct one, ignoring case.
    static func usernameMatches(direct: String, hub: String?) -> Bool {
        guard let hub, !hub.isEmpty, !direct.isEmpty else { return false }
        return direct.compare(hub, options: [.caseInsensitive]) == .orderedSame
    }

    // MARK: - (2) the songs

    /// Up to 20 distinct songs: downloads first, then the offline catalogue, then played lately, then the scrobble queue.
    static func samples(downloads: [Sample], catalogue: [Sample], playedLately: [Sample], queue: [Sample]) -> [Sample] {
        var seen = Set<String>()
        var picked: [Sample] = []
        for sample in downloads + catalogue + playedLately + queue where !sample.songId.isEmpty {
            guard picked.count < maxSamples else { break }
            if seen.insert(sample.songId).inserted { picked.append(sample) }
        }
        return picked
    }

    /// The server's song is the one the phone knows: same title, album id and duration (to the second), and for a
    /// download the same suffix.
    static func matches(_ sample: Sample, _ song: Song) -> Bool {
        guard song.id == sample.songId, song.title == sample.title, song.albumId == sample.albumId,
              Int(sample.duration.rounded()) == Int(song.duration.rounded()) else { return false }
        if let suffix = sample.suffix { return song.suffix?.lowercased() == suffix.lowercased() }
        return true
    }

    /// A read's failure: the song isn't there (not the same), or the read didn't get an answer (couldn't check).
    enum ReadFailure: Error, Equatable { case missing, unanswered }

    /// Every sample read fresh; all must match, and at least one song must be verified (S43 M3). With no sample nothing
    /// can be proven: not the same. (`savedFolderIds` and `readFolders` are no longer proof, kept for the callers.)
    static func proveLibrary(samples: [Sample], read: @Sendable (String) async throws -> Song,
                             savedFolderIds: [Int]?, readFolders: @Sendable () async throws -> [MusicFolder]) async -> Outcome {
        // Round 43 S43 M3 (D686): the library list alone proves nothing (ids like 1 repeat on every server), so at least
        // one song must be read back and match.
        if samples.isEmpty { return .notTheSame }
        var unanswered = false
        for sample in samples {
            if Task.isCancelled { return .couldntCheck }
            do {
                let song = try await read(sample.songId)
                if !matches(sample, song) { return .notTheSame }
            } catch ReadFailure.missing {
                return .notTheSame
            } catch {
                unanswered = true
            }
        }
        return unanswered ? .couldntCheck : .same
    }

    /// What a library read's error means for the proof: "not found" (Subsonic 70, HTTP 404) is a missing song.
    static func readFailure(_ error: Error) -> ReadFailure {
        switch error {
        case NavidromeError.api(let code, _) where code == 70: return .missing
        case NavidromeError.http(let status) where status == 404: return .missing
        default: return .unanswered
        }
    }

    // MARK: - Lidarr (D-P25)

    /// What the Lidarr proof reads.
    struct LidarrReads: Sendable {
        var album: @Sendable (Int) async throws -> LidarrAlbum
        var artist: @Sendable (Int) async throws -> LidarrArtist
        var rootFolders: @Sendable () async throws -> [String]
    }

    /// Every entry (at most 500) read fresh: its album exists with the recorded MusicBrainz id, its artist with the
    /// recorded artist MBID when one was kept, and an artist with found files still inside the recorded root. An empty
    /// ledger carries nothing (S43 I2). Anything else carries nothing.
    static func proveLidarr(entries: [LedgerEntry], findsRoot: String?, reads: LidarrReads) async -> Outcome {
        guard entries.count <= maxLedgerEntries else { return .notTheSame }
        // Round 43 S43 I2 (D682): an empty ledger proves nothing (a root path like /music is on every Lidarr), so no
        // ledger is carried; the scope is a fresh one and the old one stays untouched.
        if entries.isEmpty { return .notTheSame }
        var artists: [Int: LidarrArtist] = [:]
        for entry in entries {
            if Task.isCancelled { return .couldntCheck }
            do {
                // An entry needs at least one fresh read that verifies it: its album, or its artist's MBID.
                guard entry.albumId != nil || entry.artistMbid != nil else { return .notTheSame }
                if let albumId = entry.albumId {
                    let album = try await reads.album(albumId)
                    guard album.id == albumId, album.foreignAlbumId == entry.rgMbid,
                          album.artistId == entry.lidarrArtistId else { return .notTheSame }
                }
                if entry.artistMbid != nil || !(entry.findFiles ?? []).isEmpty {
                    let artist: LidarrArtist
                    if let known = artists[entry.lidarrArtistId] { artist = known } else {
                        artist = try await reads.artist(entry.lidarrArtistId)
                        artists[entry.lidarrArtistId] = artist
                    }
                    guard artist.id == entry.lidarrArtistId else { return .notTheSame }
                    if let mbid = entry.artistMbid, artist.foreignArtistId != mbid { return .notTheSame }
                    if !(entry.findFiles ?? []).isEmpty {
                        guard let path = artist.path, isInside(path, root: entry.root) else { return .notTheSame }
                    }
                }
            } catch LidarrError.http(let status) where status == 404 {
                return .notTheSame
            } catch {
                return .couldntCheck
            }
        }
        return .same
    }

    static func trimmed(_ path: String) -> String {
        var p = path
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }

    static func isInside(_ path: String, root: String) -> Bool {
        let r = trimmed(root)
        return trimmed(path) == r || path.hasPrefix(r + "/")
    }
}
