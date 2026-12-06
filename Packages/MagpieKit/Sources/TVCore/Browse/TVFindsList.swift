import Foundation
import MagpieCore

/// Round 32 T2 (owner, 2026-12-06): a find's state on the TV (plan §5.7, PD16; D470), always text plus a symbol.
public enum TVFindStatus: Hashable, Sendable {
    /// Not played on this TV yet.
    case new
    /// Played here: the days left before it goes (the phone's D10 count).
    case daysLeft(Int)

    public var text: String {
        switch self {
        case .new: "New"
        case .daysLeft(let n): n == 1 ? "1 day left" : "\(n) days left"
        }
    }

    public var symbol: String {
        switch self {
        case .new: "sparkle"
        case .daysLeft: "hourglass"
        }
    }
}

/// Round 32 T2 (owner, 2026-12-06): Finds on the TV (plan §2.3, §5.7, PD16; D470). Only what is already in the Finds
/// library, read with one Navidrome read (`songs(inLibrary:)`), play only: no Keep, no Let go, no requests (PD10:
/// the TV links no writer). Shown only with a Finds library and never when the library comes from Aurral (D387).
public enum TVFindsList {
    public struct Row: Hashable, Sendable, Identifiable {
        public var song: Song
        public var status: TVFindStatus
        public var id: String { song.id }
    }

    /// The phone's trial length (`FindsShelf.sampleDays`): a song without a date shows the full week.
    public static let trialDays = 7

    public static func isShown(findsLibraryId: Int?, source: TVLibrarySource?) -> Bool {
        findsLibraryId != nil && source == .navidrome
    }

    /// Newest first (a song without a date last); "New" until played on this TV.
    public static func rows(_ songs: [Song], played: Set<String>, now: Date) -> [Row] {
        songs.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }.map { song in
            Row(song: song, status: played.contains(song.id)
                ? .daysLeft(song.createdAt.map { daysLeft(since: $0, now: now) } ?? trialDays) : .new)
        }
    }

    /// 7 − whole days since `created`, 0 to 7; held to ±1e9 days (NaN as today) before `Int(_:)` (crash hunt 4).
    public static func daysLeft(since created: Date, now: Date) -> Int {
        let elapsed = now.timeIntervalSince(created) / 86_400
        let days = elapsed.isNaN ? 0 : Int(min(max(elapsed, -1e9), 1e9).rounded(.down))
        return min(trialDays, max(0, trialDays - max(0, days)))
    }

    public static func newCount(_ rows: [Row]) -> Int { rows.count(where: { $0.status == .new }) }

    /// Beside Home's New finds: "3 new".
    public static func newLine(_ count: Int) -> String { "\(count) new" }
}

/// Round 32 T2 (D470): the finds played on this TV ("New" is per TV, plan §2.3), newest last, at most `limit` ids.
public struct TVFindsPlayed: Equatable, Sendable {
    public static let limit = 2_000
    public private(set) var ids: [String]

    public init() { ids = [] }

    /// From the TV's UserDefaults (bounded: a longer list keeps its newest `limit`).
    public init(stored: [String]?) {
        ids = Array((stored ?? []).suffix(Self.limit))
    }

    public var stored: [String] { ids }
    public var set: Set<String> { Set(ids) }

    public mutating func insert(_ id: String) {
        ids.removeAll { $0 == id }
        ids.append(id)
        if ids.count > Self.limit { ids.removeFirst(ids.count - Self.limit) }
    }
}

/// Round 32 T2: Finds' words (plan §5.7).
public enum TVFindsCopy {
    public static let title = "Finds"
    public static let playAll = "Play All"
    public static let emptyTitle = "No finds right now"
    public static let emptyLine = "New music you try on your iPhone or iPad lands here, ready to play."   // DeviceCopy: both devices (the TV names the phone and iPad)
    public static let keepLine = "To keep a find or let it go, use Magpie on your iPhone or iPad."   // DeviceCopy: both devices (the TV names the phone and iPad)
}
