import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): every way browsing starts music (plan §5.4, §5.5; D471): Play, Shuffle, Play Next,
/// Play Later. The one place T2's screens call the player (`TVNowPlayingModel.player`, which Round 32 T3 owns), so the
/// call sites stay few. A find started here is no longer New on this TV (D470).
/// Round 33 P1 (owner, 2026-12-08; R2, D504): Play and Shuffle (and so a song's Select, a long-press Play or Shuffle,
/// Home, Search, Finds and Discover) open Now Playing full screen at once; Play Next and Play Later don't.
@MainActor
struct TVPlay {
    let model: TVModel

    func play(_ songs: [Song], at index: Int = 0) {
        guard songs.indices.contains(index) else { return }
        model.library.markPlayed([songs[index]])
        model.nowPlaying.player.play(songs, startAt: index)
        model.openNowPlaying()   // Round 33 P1 (D504)
    }

    func shuffle(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        let start = Int.random(in: songs.indices)
        model.library.markPlayed([songs[start]])
        model.nowPlaying.player.play(songs, startAt: start)
        model.nowPlaying.player.setShuffled(true)
        model.openNowPlaying()   // Round 33 P1 (D504)
    }

    func playNext(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        model.addingStartsNothing()   // Round 33 P1 (D504)
        model.nowPlaying.player.playNext(songs)
    }

    func playLater(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        model.addingStartsNothing()   // Round 33 P1 (D504)
        model.nowPlaying.player.addToEnd(songs)
    }

    /// An album's or playlist's songs, read when a long-press asks for them (nothing when the read fails).
    func songs(of item: TVPlayable) async -> [Song] {
        switch item {
        case .album(let album): (try? await model.library.album(id: album.id).songs) ?? []
        case .playlist(let playlist): (try? await model.library.playlist(id: playlist.id).1) ?? []
        case .songs(let songs): songs
        }
    }
}

/// What a long-press can start.
enum TVPlayable {
    case album(Album)
    case playlist(Playlist)
    case songs([Song])
}

/// Round 32 T2 (D471): an album's or playlist's long-press: Play, Shuffle, Play Next, Play Later.
struct TVPlayMenu: View {
    @Environment(TVModel.self) private var model
    let item: TVPlayable

    var body: some View {
        Button(TVBrowseCopy.play, systemImage: "play.fill") { run { $0.play($1) } }
        Button(TVBrowseCopy.shuffle, systemImage: "shuffle") { run { $0.shuffle($1) } }
        Button(TVBrowseCopy.playNext, systemImage: "text.line.first.and.arrowtriangle.forward") { run { $0.playNext($1) } }
        Button(TVBrowseCopy.playLater, systemImage: "text.line.last.and.arrowtriangle.forward") { run { $0.playLater($1) } }
    }

    /// Fix round 1 (M6): when the songs can't be read, the tab says so for a moment instead of doing nothing.
    private func run(_ action: @escaping @MainActor (TVPlay, [Song]) -> Void) {
        let play = TVPlay(model: model), item = item, library = model.library
        Task { @MainActor in
            let songs = await play.songs(of: item)
            if songs.isEmpty { library.notice = TVBrowseCopy.couldNotPlay } else { action(play, songs) }
        }
    }
}
