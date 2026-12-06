import Foundation
import MagpieCore

/// Round 32 T4 (owner, 2026-12-06): whether the TV counts a play (PD17, D29; D478). Fails closed: a play is counted only
/// when Count plays is on, the server's libraries are known, the Finds library is known whenever there is more than one
/// library, and the song is surely not a find.
public struct TVPlaysRule: Sendable, Equatable {
    /// Settings › Count plays.
    public var countPlays: Bool
    /// How many libraries this account sees; nil: not read yet (nothing is counted).
    public var libraryCount: Int?
    /// The Finds library (chosen under Settings › Libraries, or copied from the iPhone); nil: not known.
    public var findsLibrary: Int?
    /// The Finds library's songs as last read; nil: not known (or partial), so a song without a library id counts as a
    /// find (the phone's fail-closed rule, fix 6.2a-1).
    public var findsSongIds: Set<String>?

    public init(countPlays: Bool, libraryCount: Int?, findsLibrary: Int?, findsSongIds: Set<String>?) {
        self.countPlays = countPlays
        self.libraryCount = libraryCount
        self.findsLibrary = findsLibrary
        self.findsSongIds = findsSongIds
    }

    /// Nothing is counted until told otherwise ("when in doubt, don't").
    public static let none = TVPlaysRule(countPlays: false, libraryCount: nil, findsLibrary: nil, findsSongIds: nil)

    /// Why nothing at all is counted right now; nil when plays that aren't finds are counted.
    public enum Blocked: Equatable, Sendable {
        /// Count plays is off.
        case off
        /// The libraries haven't been read yet.
        case librariesUnknown
        /// Several libraries and the Finds library isn't known: Settings says why (plan §5.10).
        case findsLibraryUnknown
    }

    public var blocked: Blocked? {
        guard countPlays else { return .off }
        guard let libraryCount else { return .librariesUnknown }
        if libraryCount > 1, findsLibrary == nil { return .findsLibraryUnknown }
        return nil
    }

    /// D29: whether `song` is a find. T3's `TVFinds.isFind` is the one rule (the song's library is the Finds library);
    /// for counting, a song whose library isn't known is also a find when it is among the Finds library's songs, or
    /// while those aren't known (fail closed).
    public func isFind(_ song: Song) -> Bool {
        findVerdict(song) != .notFind
    }

    /// Fix round 1 (M1): a find, surely not one, or not known yet (no library id and the Finds library's songs not
    /// read). A waiting play that isn't known yet keeps waiting; only a sure find is dropped.
    public enum FindVerdict: Equatable, Sendable { case find, notFind, unknown }

    public func findVerdict(_ song: Song) -> FindVerdict {
        if TVFinds.isFind(song, findsLibraryId: findsLibrary) { return .find }
        guard findsLibrary != nil, song.libraryId == nil else { return .notFind }
        guard let known = findsSongIds else { return .unknown }
        return known.contains(song.id) ? .find : .notFind
    }

    public func counts(_ song: Song) -> Bool {
        blocked == nil && !isFind(song)
    }
}
