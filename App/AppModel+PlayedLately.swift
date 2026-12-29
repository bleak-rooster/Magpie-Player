import Foundation
import MagpieCore
import NavidromeKit

/// Round 47 C2 (owner item 4, 2026-12-29): "In car play, at the home screen, you should be able to see all of the latest
/// played in the first view, depending on how something was played. For instance, if a playlist was last played, that
/// playlist should be shown rather than the albums in it. This also includes flows, aurral playlists and normal
/// playlists." One played lately for the phone and the car (Q4): the history the phone's quick grid keeps
/// (`QuickAccessStore`), now with the car's plays too, and Jump back in built from it and the server's recently played
/// albums by one rule (`PlayedLately`, D737–D739).
extension AppModel {
    /// D737: what the car's next play starts from, armed for the queue it starts (the next `queueGeneration`); its first
    /// counted song notes it, as a phone page's play (D401). nil (an artist, genre or search play) calls off a car play
    /// still waiting.
    func noteCarPlay(_ play: RecentPlay?) {
        guard let play else {
            if quickAccessArm?.fromCar == true { quickAccessArm = nil }
            return
        }
        quickAccessArm = QuickAccessArm(play: play, songIds: nil, generation: player.queueGeneration &+ 1, fromCar: true)
    }

    /// The car tells only an id and the list's title: an album takes what is missing from its counted song, a playlist
    /// from the playlist Home already holds.
    nonisolated static func filled(_ play: RecentPlay, from song: Song, playlist: Playlist?) -> RecentPlay {
        var play = play
        switch play.kind {
        case .album:
            if play.title.isEmpty { play.title = song.album }
            if play.subtitle == nil { play.subtitle = song.artist }
            if play.coverArtId == nil { play.coverArtId = song.coverArtId }
        case .playlist:
            guard let playlist else { break }
            if play.title.isEmpty { play.title = playlist.name }
            if play.coverArtId == nil { play.coverArtId = playlist.coverArtId }
            if play.songCount == nil { play.songCount = playlist.songCount }
        }
        return play
    }

    /// A playlist Home's shelves already hold (Playlists, Your flows, Jump back in); nil when none does. Asks nothing.
    func playlistInHand(id: String) -> Playlist? {
        for shelf in (homeFeedSlot?.load?.found ?? [:]).values {
            for item in shelf.items {
                if case .playlist(let playlist) = item, playlist.id == id { return playlist }
            }
        }
        return nil
    }

    /// Jump back in (phone and car, D738, D739): the server's recently played albums (the read it always was) merged
    /// with what was played here or in the car, as played. A playlist whose song count isn't known yet (a car play of one
    /// Home doesn't hold) is looked up in the server's playlist list, the quick grid's own read (D571: a playlist gone
    /// from the server leaves); if that can't be read it waits for the next read rather than show a wrong count.
    func jumpBackInItems() async throws -> [HomeShelf.Item] {
        guard !isOffline else { return [] }   // Task 14: nothing is asked of the server offline
        let size = Self.homeShelfSize
        let albums = try await request { try await $0.albumList(.recent, size: size, offset: 0) }
        var listed: [String: Playlist] = [:]
        let unknown = jumpBackInHistory.contains { $0.kind == .playlist && $0.songCount == nil && playlistInHand(id: $0.itemId) == nil }
        if unknown, let all = try? await request({ try await $0.playlists() }) {
            forgetGoneHomePlays(all)
            listed = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        return Self.jumpBackIn(history: jumpBackInHistory, albums: albums, count: size) { [listed] id in
            listed[id] ?? self.playlistInHand(id: id)
        }
    }

    /// The history Jump back in reads: a playlist whose delete is under way isn't shown (R37A fix round 1, M2, D575).
    private var jumpBackInHistory: [RecentPlay] {
        let removing = removingDiscoverPlaylistIds
        return homeFeed.recentPlays.filter { !($0.kind == .playlist && removing.contains($0.itemId)) }
    }

    /// The tiles, at most `count`: a played album as the server's copy when it lists it; a played playlist (yours, a flow,
    /// an Aurral playlist) as itself, from `playlist` or the history's own count.
    nonisolated static func jumpBackIn(history: [RecentPlay], albums: [Album], count: Int,
                                       playlist: (String) -> Playlist?) -> [HomeShelf.Item] {
        let server = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let items = PlayedLately.merge(history: history, serverAlbums: albums, count: .max, entry: \.playedLately)
            .compactMap { item -> HomeShelf.Item? in
                switch item {
                case .album(let album):
                    return .album(album)
                case .history(let play) where play.kind == .album:
                    return .album(server[play.itemId] ?? Album(id: play.itemId, name: play.title, artist: play.subtitle ?? "",
                                                               songCount: 0, duration: 0, coverArtId: play.coverArtId))
                case .history(let play):
                    if let found = playlist(play.itemId) { return .playlist(found) }
                    guard let songs = play.songCount else { return nil }
                    return .playlist(Playlist(id: play.itemId, name: play.title, songCount: songs, duration: 0,
                                              coverArtId: play.coverArtId))
                }
            }
        return Array(items.prefix(max(0, count)))
    }
}
