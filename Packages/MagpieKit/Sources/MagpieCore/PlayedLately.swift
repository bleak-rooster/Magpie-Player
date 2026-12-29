import Foundation

/// Round 47 C2 (owner item 4, 2026-12-29): "In car play, at the home screen, you should be able to see all of the latest
/// played in the first view, depending on how something was played. For instance, if a playlist was last played, that
/// playlist should be shown rather than the albums in it." Jump back in (the car's and the phone's) and the phone's quick
/// grid, built from one rule: what was played here as it was played (an album, or a playlist: yours, a flow, an Aurral
/// playlist), and the server's recently played albums, newest first (D738, D739). Pure, so the rule is tested on macOS.
public enum PlayedLately {
    /// Most albums one entry remembers hearing (the newest kept).
    public static let heardAlbumLimit = 100
    /// D738: a server album played no later than this after the entry was last heard is taken as heard inside it (the
    /// phone's clock and the server's, and the scrobble's moment, need not agree to the second).
    public static let grace: TimeInterval = 600

    public enum Kind: Sendable, Hashable { case album, playlist }

    /// One play here, as the merge sees it.
    public struct Entry: Sendable, Hashable {
        public var kind: Kind
        public var id: String
        /// When it was first noted (the first counted song, D401).
        public var playedAt: Date?
        /// When a song of its queue last counted (D738); nil for a history written before round 47.
        public var lastHeardAt: Date?
        /// The albums of the songs that counted while its queue played, oldest first.
        public var heardAlbumIds: [String]

        public init(kind: Kind, id: String, playedAt: Date?, lastHeardAt: Date? = nil, heardAlbumIds: [String] = []) {
            self.kind = kind; self.id = id; self.playedAt = playedAt; self.lastHeardAt = lastHeardAt
            self.heardAlbumIds = heardAlbumIds
        }

        /// The entry's time in the order: when it was last heard, else when it was played.
        public var heardUntil: Date? { lastHeardAt ?? playedAt }
    }

    /// One tile: a history entry (as the caller keeps it) or one of the server's albums.
    public enum Merged<H> {
        case history(H)
        case album(Album)
    }

    /// Jump back in, at most `count` (D738, D739):
    /// - a server album that is an album entry's own shows once, at the later of the two times;
    /// - a server album heard inside an entry is left out unless the server played it after that entry was last heard
    ///   plus `grace` (played on its own later, here or elsewhere); one with no time stays left out;
    /// - everything dated newest first (a tie: the history first); then the undated history in its order, then the undated
    ///   server albums in the server's order.
    public static func merge<H>(history: [H], serverAlbums: [Album], count: Int, entry: (H) -> Entry) -> [Merged<H>] {
        var seen = Set<String>()
        let kept = history.filter { seen.insert(key(entry($0))).inserted }
        let entries = kept.map(entry)
        var times = entries.map(\.heardUntil)
        var albumEntry: [String: Int] = [:]
        for (i, e) in entries.enumerated() where e.kind == .album { albumEntry[e.id] = i }
        var albums = Set<String>()
        let server = serverAlbums.filter { album in
            guard albums.insert(album.id).inserted else { return false }
            if let i = albumEntry[album.id] {
                if let played = album.played, times[i].map({ played > $0 }) ?? true { times[i] = played }
                return false
            }
            return !entries.contains { e in
                guard e.heardAlbumIds.contains(album.id) else { return false }
                guard let played = album.played, let until = e.heardUntil else { return true }
                return played <= until.addingTimeInterval(grace)
            }
        }
        var dated: [(time: Date, rank: Int, item: Merged<H>)] = []
        var undatedHistory: [Merged<H>] = [], undatedServer: [Merged<H>] = []
        for (i, h) in kept.enumerated() {
            if let time = times[i] { dated.append((time, i, .history(h))) }
            else { undatedHistory.append(.history(h)) }
        }
        for (i, album) in server.enumerated() {
            if let time = album.played { dated.append((time, kept.count + i, .album(album))) }
            else { undatedServer.append(.album(album)) }
        }
        dated.sort { $0.time != $1.time ? $0.time > $1.time : $0.rank < $1.rank }
        return Array((dated.map(\.item) + undatedHistory + undatedServer).prefix(max(0, count)))
    }

    /// `albumId` heard (again): last in `ids`, once, the oldest dropped past `heardAlbumLimit`.
    public static func hearing(_ albumId: String, in ids: [String]) -> [String] {
        Array((ids.filter { $0 != albumId } + [albumId]).suffix(heardAlbumLimit))
    }

    private static func key(_ entry: Entry) -> String { "\(entry.kind)-\(entry.id)" }
}
