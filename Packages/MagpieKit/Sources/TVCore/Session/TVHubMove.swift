import Foundation
import MagpieCore
import NavidromeKit

/// Round 43 I4 (owner, 2026-12-18, owner answer 7: "I should be able to transition from a traditional login to a Magpie
/// webapp login without losing my settings and my downloaded content"; plan §4.9, D-P24; D678): the Apple TV's "same
/// library" proof before its direct account's key is carried to a Magpie server. The TV's own thin version of the
/// phone's proof (I2's `HubMoveProof`): the TV keeps no downloads, catalogue or played-lately list, so its samples are
/// its recently played, read through its direct sign-in (still on the TV), and its kept libraries the fallback.
///
/// All must pass, reads only:
/// 1. the server's library is the same source as the direct one, and its upstream username equals the direct username
///    (any case); a username alone is never enough:
/// 2. up to 20 songs from the direct library's recently played albums, each read fresh through the Magpie server
///    (`getSong`): every one there, with the same title, album and length; with nothing to sample, the server's
///    libraries (`getMusicFolders` ids and names) equal the ones the TV kept for this account.
/// A mismatch (a song the server doesn't have included) is "not the same"; a read that fails is "couldn't check".
public enum TVHubMoveProof {
    public enum Verdict: Equatable, Sendable { case same, notTheSame, couldntCheck }

    /// What a sample must read back as.
    public struct Sample: Equatable, Sendable {
        public var id: String
        public var title: String
        public var albumId: String?
        /// Whole seconds, so a server's rounding can't fail it.
        public var seconds: Int

        public init(_ song: Song) {
            id = song.id; title = song.title; albumId = song.albumId
            seconds = song.duration.isFinite ? Int(song.duration.rounded()) : -1
        }
    }

    public static let maxSamples = 20
    /// Recently played albums read for samples.
    public static let recentAlbums = 10

    /// Up to 20 songs from the direct library's recently played albums; none when they can't be read (then the kept
    /// libraries decide).
    public static func samples(direct: NavidromeClient) async -> [Sample] {
        guard let albums = try? await direct.albumList(.recent, size: recentAlbums, offset: 0) else { return [] }
        var samples: [Sample] = []
        for album in albums.prefix(recentAlbums) where samples.count < maxSamples {
            guard let songs = try? await direct.album(id: album.id).songs else { continue }
            for song in songs where samples.count < maxSamples && !samples.contains(where: { $0.id == song.id }) {
                samples.append(Sample(song))
            }
        }
        return samples
    }

    public static func check(direct: TVSavedSession, library: TVHubLibrary?, samples: [Sample],
                             savedLibraries: [MusicFolder]?, hub: NavidromeClient) async -> Verdict {
        guard let library, library.source == direct.source, let upstream = library.username,
              upstream.compare(direct.credentials.username, options: .caseInsensitive) == .orderedSame else { return .notTheSame }
        if samples.isEmpty {
            guard let saved = savedLibraries, !saved.isEmpty else { return .couldntCheck }
            guard let read = try? await hub.musicFolders() else { return .couldntCheck }
            return Set(read) == Set(saved) && read.count == saved.count ? .same : .notTheSame
        }
        for sample in samples.prefix(maxSamples) {
            do {
                let song = try await hub.song(id: sample.id)
                guard Sample(song) == sample else { return .notTheSame }
            } catch NavidromeError.api(code: 70, _) {
                return .notTheSame   // the server has no such song: another library
            } catch {
                return .couldntCheck
            }
        }
        return .same
    }

    /// The key to carry after `.same`: the direct account's, bound to the library's source and instance.
    public static func carried(direct: TVSavedSession, library: TVHubLibrary?, now: Date) -> TVHubCarried? {
        guard let library, library.source == direct.source, let scope = TVAccountScope.scope(direct) else { return nil }
        return TVHubCarried(accountScope: scope, source: library.source, instance: library.instance, provedAt: now)
    }
}
