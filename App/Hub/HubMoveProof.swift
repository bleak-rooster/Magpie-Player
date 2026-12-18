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

    /// Every sample read fresh; all must match. With no sample, the library list must equal the saved one (the phone
    /// keeps the libraries' ids, `musicFoldersKey`; both non-empty). With neither, nothing can be proven: not the same.
    static func proveLibrary(samples: [Sample], read: @Sendable (String) async throws -> Song,
                             savedFolderIds: [Int]?, readFolders: @Sendable () async throws -> [MusicFolder]) async -> Outcome {
        if samples.isEmpty {
            guard let savedFolderIds, !savedFolderIds.isEmpty else { return .notTheSame }
            guard let folders = try? await readFolders() else { return .couldntCheck }
            return Set(folders.map(\.id)) == Set(savedFolderIds) ? .same : .notTheSame
        }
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
    /// ledger needs the recorded Finds root among Lidarr's root folders. Anything else carries nothing.
    static func proveLidarr(entries: [LedgerEntry], findsRoot: String?, reads: LidarrReads) async -> Outcome {
        guard entries.count <= maxLedgerEntries else { return .notTheSame }
        if entries.isEmpty {
            guard let findsRoot, !findsRoot.isEmpty else { return .notTheSame }
            guard let roots = try? await reads.rootFolders() else { return .couldntCheck }
            return roots.contains { trimmed($0) == trimmed(findsRoot) } ? .same : .notTheSame
        }
        var artists: [Int: LidarrArtist] = [:]
        for entry in entries {
            if Task.isCancelled { return .couldntCheck }
            do {
                if let albumId = entry.albumId {
                    let album = try await reads.album(albumId)
                    guard album.id == albumId, album.foreignAlbumId == entry.rgMbid else { return .notTheSame }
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
