import Foundation
import MagpieCore
import Testing
import TVCore
@testable import Magpie

/// Round 33 P1 (owner, 2026-12-08; R2, D504): every way browsing *starts* music asks for Now Playing full screen at
/// once; Play Next and Play Later (which start nothing) don't. No network: the songs are made here, and the player's
/// streams have no client to read from.
@MainActor
@Suite struct TVStartOpensNowPlayingTests {
    private func model() -> TVModel {
        let name = "tv-start-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return TVModel(store: TVSessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tv.tests.\(UUID().uuidString)")),
                       defaults: defaults)
    }

    private let songs = [Song(id: "s1", title: "One", artist: "Sam", album: "North", duration: 200),
                         Song(id: "s2", title: "Two", artist: "Sam", album: "North", duration: 200)]

    @Test func playOpensNowPlaying() {
        let model = model()
        #expect(!model.showsNowPlaying)
        TVPlay(model: model).play(songs, at: 1)
        #expect(model.nowPlaying.player.queue.current?.song.id == "s2")
        #expect(model.showsNowPlaying)
        model.nowPlaying.player.play([], startAt: 0)
    }

    @Test func shuffleOpensNowPlayingWithShuffleOn() {
        let model = model()
        TVPlay(model: model).shuffle(songs)
        #expect(model.nowPlaying.player.isShuffled)
        #expect(model.showsNowPlaying)
        model.nowPlaying.player.play([], startAt: 0)
    }

    /// Round 42 (D632): the TV's Play follows the remembered Shuffle and saves it from the control; Shuffle is one-off.
    @Test func theTVObeysTheRememberedShuffleAndShuffleButtonIsOneOff() {
        let model = model()
        let many = (0..<10).map { Song(id: "m\($0)", title: "T", artist: "Sam", album: "North", duration: 200) }
        let player = model.nowPlaying.player
        player.setShuffled(true)
        TVPlay(model: model).play(many, at: 4)
        #expect(player.isShuffled && player.queue.current?.song.id == "m4")
        player.setShuffled(false)
        TVPlay(model: model).shuffle(many)
        #expect(player.isShuffled && !player.rememberedModes.shuffle, "the Shuffle button changes nothing remembered")
        TVPlay(model: model).play(many, at: 2)
        #expect(!player.isShuffled && player.queue.main.map(\.song.id) == many.map(\.id))
        player.play([], startAt: 0)
    }

    /// Play Next and Play Later add to what is queued; they never take the screen away from the page.
    @Test func playNextAndLaterDontOpenNowPlaying() {
        let model = model()
        TVPlay(model: model).playNext(songs)
        TVPlay(model: model).playLater(songs)
        #expect(model.nowPlaying.hasQueue)
        #expect(!model.showsNowPlaying)
        model.nowPlaying.player.play([], startAt: 0)
    }

    /// Nothing to play, nothing opens (no Now Playing for a queue that never started).
    @Test func nothingStartedOpensNothing() {
        let model = model()
        TVPlay(model: model).play([], at: 0)
        TVPlay(model: model).play(songs, at: 5)
        TVPlay(model: model).shuffle([])
        #expect(!model.showsNowPlaying)
    }

    /// Closing (Menu) clears the request; a queue that empties shows nothing even while the request stands.
    @Test func closingAndAnEmptyQueueHideIt() {
        let model = model()
        TVPlay(model: model).play(songs)
        model.closeNowPlaying()
        #expect(!model.showsNowPlaying)
        TVPlay(model: model).play(songs)
        #expect(model.showsNowPlaying)
        model.nowPlaying.player.play([], startAt: 0)
        #expect(!model.nowPlaying.hasQueue)
        #expect(!model.showsNowPlaying)
    }

    /// An ask left over from a queue that ran out never opens Now Playing for a later Play Next or Play Later.
    @Test func aStaleAskDoesntOpenForPlayNext() {
        let model = model()
        TVPlay(model: model).play(songs)
        model.nowPlaying.player.play([], startAt: 0)
        TVPlay(model: model).playNext(songs)
        #expect(model.nowPlaying.hasQueue)
        #expect(!model.showsNowPlaying)
        model.nowPlaying.player.play([], startAt: 0)
        TVPlay(model: model).play(songs)
        model.nowPlaying.player.play([], startAt: 0)
        TVPlay(model: model).playLater(songs)
        #expect(!model.showsNowPlaying)
        model.nowPlaying.player.play([], startAt: 0)
    }
}
