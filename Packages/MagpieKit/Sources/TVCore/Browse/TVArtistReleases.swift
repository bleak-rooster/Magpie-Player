import Foundation
import MagpieCore

/// Round 32 T2 (owner, 2026-12-06): an artist page's Albums, then Singles & EPs (plan §5.6; D469). The server's albums
/// don't say which they are, so a release of at most six songs under 30 minutes counts as a single or EP (the usual
/// line). Each newest first (the original year first, as Navidrome orders by year).
public struct TVArtistReleases: Equatable, Sendable {
    public var albums: [Album]
    public var singlesAndEPs: [Album]

    public static let maxShortSongs = 6
    public static let maxShortLength: TimeInterval = 30 * 60

    public init(_ releases: [Album]) {
        let newest = releases.sorted { ($0.sortYear ?? 0) > ($1.sortYear ?? 0) }
        let isShort = { (a: Album) in a.songCount <= Self.maxShortSongs && a.duration < Self.maxShortLength }
        albums = newest.filter { !isShort($0) }
        singlesAndEPs = newest.filter(isShort)
    }
}
