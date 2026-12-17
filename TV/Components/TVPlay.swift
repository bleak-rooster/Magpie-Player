import MagpieCore
import Playback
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

    /// Round 42 (D632): a tapped song passes its `index`; a Play button passes none. The player applies the remembered
    /// Shuffle (a tapped song first, a Play button at a random song when it is on), so the song that starts is read from
    /// the queue it built.
    func play(_ songs: [Song], at index: Int? = nil) {
        guard !songs.isEmpty, index.map(songs.indices.contains) ?? true else { return }
        start(songs, at: index, shuffle: .remembered)
    }

    /// A Shuffle button: this play only; nothing remembered changes (D632).
    func shuffle(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        start(songs, at: nil, shuffle: .once)
    }

    private func start(_ songs: [Song], at index: Int?, shuffle: PlayShuffle) {
        let player = model.nowPlaying.player
        player.play(songs, startAt: index, shuffle: shuffle)
        if let started = player.queue.current?.song { model.library.markPlayed([started]) }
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

/// Round 33 A1 fix round 1 (P1 review M1): whether the page (or tile) music was asked for from is still on screen. A
/// Play or Shuffle whose songs arrive after it has gone (Menu pressed, another tab chosen) starts nothing, so Now
/// Playing never opens over a page the owner has left.
@MainActor final class TVStartLife {
    private(set) var isAlive = true

    func appear() { isAlive = true }
    func disappear() { isAlive = false }

    /// The one rule: no songs says so; songs that would start music (Play, Shuffle) start only while alive; adding to
    /// the queue (Play Next, Play Later) opens nothing, so it goes ahead.
    static func finish(_ songs: [Song], startsMusic: Bool, alive: Bool, notice: () -> Void, action: ([Song]) -> Void) {
        if songs.isEmpty { notice(); return }
        guard alive || !startsMusic else { return }
        action(songs)
    }
}

/// Round 32 T2 (D471): an album's or playlist's long-press: Play, Shuffle, Play Next, Play Later.
struct TVPlayMenu: View {
    @Environment(TVModel.self) private var model
    let item: TVPlayable
    /// Round 33 A1 fix round 1 (P1 review M1): the tile's life; nil: always alive.
    var life: TVStartLife?

    var body: some View {
        Button(TVBrowseCopy.play, systemImage: "play.fill") { run(starts: true) { $0.play($1) } }
        Button(TVBrowseCopy.shuffle, systemImage: "shuffle") { run(starts: true) { $0.shuffle($1) } }
        Button(TVBrowseCopy.playNext, systemImage: "text.line.first.and.arrowtriangle.forward") { run(starts: false) { $0.playNext($1) } }
        Button(TVBrowseCopy.playLater, systemImage: "text.line.last.and.arrowtriangle.forward") { run(starts: false) { $0.playLater($1) } }
    }

    /// Fix round 1 (M6): when the songs can't be read, the tab says so for a moment instead of doing nothing.
    private func run(starts: Bool, _ action: @escaping @MainActor (TVPlay, [Song]) -> Void) {
        let play = TVPlay(model: model), item = item, library = model.library, life = life
        Task { @MainActor in
            let songs = await play.songs(of: item)
            TVStartLife.finish(songs, startsMusic: starts, alive: life?.isAlive ?? true,
                               notice: { library.notice = TVBrowseCopy.couldNotPlay }, action: { action(play, $0) })
        }
    }
}
