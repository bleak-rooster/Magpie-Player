import Foundation
import MagpieCore
import NavidromeKit
import os

/// Round 14 A6: an album, playlist or flow played from its page, for Home's quick-access grid. Plain values: no URL.
struct RecentPlay: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case album, playlist }

    var kind: Kind
    var itemId: String
    var title: String
    var subtitle: String?
    var coverArtId: String?
    /// When it was played; nil for an album from the server's recently played list.
    var playedAt: Date?
    /// Round 47 C2 (D738): when a song of its queue last counted, and the albums of the songs that counted (oldest
    /// first, at most `PlayedLately.heardAlbumLimit`), so the server's albums heard inside it are left out after it.
    /// nil in a history written before round 47 (it reads as before).
    var lastHeardAt: Date? = nil
    var heardAlbumIds: [String]? = nil
    /// Round 47 C2: a playlist's song count when known (its page's play), for its Jump back in tile.
    var songCount: Int? = nil

    var id: String { "\(kind.rawValue)-\(itemId)" }

    static func album(_ album: Album, at date: Date? = nil) -> RecentPlay {
        RecentPlay(kind: .album, itemId: album.id, title: album.name, subtitle: album.artist, coverArtId: album.coverArtId,
                   playedAt: date)
    }

    static func playlist(_ playlist: Playlist, at date: Date? = nil) -> RecentPlay {
        RecentPlay(kind: .playlist, itemId: playlist.id, title: playlist.name, subtitle: nil,
                   coverArtId: playlist.coverArtId, playedAt: date, songCount: playlist.songCount)
    }

    /// Round 47 C2: the entry as Jump back in's rule sees it (`PlayedLately`).
    var playedLately: PlayedLately.Entry {
        PlayedLately.Entry(kind: kind == .album ? .album : .playlist, id: itemId, playedAt: playedAt,
                           lastHeardAt: lastHeardAt, heardAlbumIds: heardAlbumIds ?? [])
    }
}

enum QuickAccess {
    /// What the history file keeps.
    static let historyLimit = 16

    /// The grid (D108): what was played on this phone most recently first (albums, playlists, flows), then the server's
    /// recently played albums not already there, at most `count`.
    /// Round 47 C2 (owner item 4, Q4; D738, D739, amends D108): one played lately with the car's Jump back in: what was
    /// played here or in the car, as played, and the server's albums, in time order; the albums heard inside a playlist
    /// played are left out after it (`PlayedLately.merge`). Albums without a time follow, in the server's order.
    static func tiles(history: [RecentPlay], recentAlbums: [Album], count: Int) -> [RecentPlay] {
        PlayedLately.merge(history: history, serverAlbums: recentAlbums, count: count, entry: \.playedLately).map { item in
            switch item {
            case .history(let play): play
            case .album(let album): RecentPlay.album(album)
            }
        }
    }

    /// `play` added to the front of `history`, any older copy of it removed, capped at `historyLimit`.
    static func noting(_ play: RecentPlay, in history: [RecentPlay]) -> [RecentPlay] {
        Array(([play] + history.filter { $0.id != play.id }).prefix(historyLimit))
    }
}

/// The quick grid's history on disk, one small file per account next to Home's saved shelves (so sign-out removes it
/// with them). Ids, titles and cover ids only.
struct QuickAccessStore {
    let url: URL

    init(root: URL, scope: String) {
        url = HomeShelfCache.directory(root: root).appending(path: "\(scope).recent.json")
    }

    /// The saved history; none when there is no file or it doesn't read. Bounded whatever the file says.
    func load() -> [RecentPlay] {
        guard let data = try? Data(contentsOf: url), data.count <= HomeShelfCache.maxBytes,
              let plays = try? JSONDecoder().decode([RecentPlay].self, from: data) else { return [] }
        var seen = Set<String>()
        return Array(plays.filter { seen.insert($0.id).inserted }.prefix(QuickAccess.historyLimit))
    }

    func save(_ plays: [RecentPlay]) {
        do {
            try AtomicFile.write(plays, to: url)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var saved = url
            try saved.setResourceValues(values)
        } catch {
            Log.logger("home").error("cannot save the quick grid: \(Log.category(of: error), privacy: .public)")
        }
    }
}

extension AppModel {
    /// Played from an album's, playlist's or flow's page. Round 27 H (owner, 2026-11-14): a Discover playlist's play is
    /// also kept for Your flows' and the car's last played order (D297), at once. Round 30 A (owner item 10, 2026-11-30;
    /// D401): it heads Home's quick grid only once a song this tap queues counts as played (`AppModel+QuickAccessPlays`):
    /// called just before `play`/`shuffle`, which arms it for the songs it queues.
    func noteRecentlyPlayed(_ play: RecentPlay?) {
        guard let play else { return }
        pendingQuickAccessPlay = play
        if play.kind == .playlist { noteFlowPlayed(playlistId: play.itemId) }
    }

    /// The quick grid's tiles now: the history and the Quick access shelf's albums.
    func quickAccessTiles(recentAlbums: [Album]) -> [RecentPlay] {
        quickAccessTiles(recentAlbums: recentAlbums, onPhone: nil)
    }

    /// Round 28 O3 (owner, 2026-11-15; D340): offline (`onPhone` from `offlineQuickIds`), only the tiles that open on
    /// the phone (an album or playlist the catalogue has, a flow on the phone), and none of the server's recently played
    /// albums. `onPhone` nil: every tile, as before.
    func quickAccessTiles(recentAlbums: [Album], onPhone: Set<String>?) -> [RecentPlay] {
        let count = preferences.layout.style(for: .quickAccess).count
        // R37A fix round 1 (M2, D575): a playlist whose delete is under way isn't shown (kept until it completes).
        let removing = removingDiscoverPlaylistIds
        let history = homeFeed.recentPlays.filter { !($0.kind == .playlist && removing.contains($0.itemId)) }
        guard let onPhone else {
            return QuickAccess.tiles(history: history, recentAlbums: recentAlbums, count: count)
        }
        return QuickAccess.tiles(history: history.filter { onPhone.contains($0.id) }, recentAlbums: [], count: count)
    }

    /// Round 28 O3 (D340): offline, the ids of the quick grid's history that open on the phone; nil online.
    func offlineQuickIds() async -> Set<String>? {
        guard isOffline else { return nil }
        let catalog = await offlineCatalog
        let flows = Set(await offlineFlows().map(\.id))
        return Set(homeFeed.recentPlays.filter { play in
            switch play.kind {
            case .album: catalog.albumPage(id: play.itemId) != nil
            case .playlist: flows.contains(play.itemId) || catalog.playlistPage(id: play.itemId) != nil
            }
        }.map(\.id))
    }
}
