import Foundation
import MagpieCore
import SwiftUI
import Testing
@testable import Magpie

/// Round 32 I1 (owner, 2026-12-06; PD6): an iPad with a keyboard plays and pauses with Space, skips with ⌘→ and ⌘←,
/// and goes to Search with ⌘F, wherever you are in the app (Now Playing included). The titles are what the ⌘ overlay
/// lists; playback keys do nothing (and are greyed) while nothing is queued, so none is a dead key.
@MainActor @Suite(.serialized) struct IPadKeyCommandsTests {
    private func makeModel(_ defaults: UserDefaults) -> AppModel {
        AppModel(store: SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)")),
                 matchIndexDirectory: nil, dataDirectory: nil, engine: FakeEngine(), defaults: defaults,
                 systemNowPlaying: false, notifications: false)
    }

    @Test func keysAndTitles() {
        #expect(IPadKeyCommand.allCases == [.playPause, .next, .previous, .search])
        #expect(IPadKeyCommand.playPause.key == .space && IPadKeyCommand.playPause.modifiers == [])
        #expect(IPadKeyCommand.next.key == .rightArrow && IPadKeyCommand.next.modifiers == .command)
        #expect(IPadKeyCommand.previous.key == .leftArrow && IPadKeyCommand.previous.modifiers == .command)
        #expect(IPadKeyCommand.search.key == "f" && IPadKeyCommand.search.modifiers == .command)
        #expect(IPadKeyCommand.playPause.title(isPlaying: true) == "Pause")
        #expect(IPadKeyCommand.playPause.title(isPlaying: false) == "Play")
        #expect(IPadKeyCommand.next.title(isPlaying: false) == "Next")
        #expect(IPadKeyCommand.previous.title(isPlaying: false) == "Previous")
        #expect(IPadKeyCommand.search.title(isPlaying: false) == "Search")
    }

    @Test func playbackKeysDriveTheOnePlayerAndSearchSwitchesTab() throws {
        let name = "ipad-keys-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = makeModel(defaults)
        let navigator = TabNavigator()

        // Nothing queued: the playback keys are unavailable and do nothing; Search always works.
        #expect(!IPadKeyCommand.playPause.isAvailable(model))
        #expect(!IPadKeyCommand.next.isAvailable(model))
        #expect(IPadKeyCommand.search.isAvailable(model))
        IPadKeyCommand.playPause.perform(model, navigator: navigator)
        #expect(model.player.queue.current == nil && !model.player.isPlaying)

        model.player.play([
            Song(id: "s1", title: "North by Northwest", artist: "The Midnight Cartographers", album: "Atlas", duration: 200),
            Song(id: "s2", title: "Compass Rose", artist: "The Midnight Cartographers", album: "Atlas", duration: 180),
        ], startAt: 0)
        #expect(IPadKeyCommand.playPause.isAvailable(model))
        let wasPlaying = model.player.isPlaying
        IPadKeyCommand.playPause.perform(model, navigator: navigator)
        #expect(model.player.isPlaying == !wasPlaying)
        IPadKeyCommand.playPause.perform(model, navigator: navigator)
        #expect(model.player.isPlaying == wasPlaying)

        IPadKeyCommand.next.perform(model, navigator: navigator)
        #expect(model.player.queue.current?.song.id == "s2")
        IPadKeyCommand.previous.perform(model, navigator: navigator)
        #expect(model.player.queue.current?.song.id == "s1")

        #expect(navigator.tab == .home)
        IPadKeyCommand.search.perform(model, navigator: navigator)
        #expect(navigator.tab == .search)
    }

    /// PD5: several windows share one player; the app counts as in front while any window is active, and in the
    /// background only once every window is. One window behaves exactly as before.
    @Test func windowPhasesCombine() {
        #expect(WindowPhases.combined([]) == nil)
        #expect(WindowPhases.combined([.active]) == .active)
        #expect(WindowPhases.combined([.inactive]) == .inactive)
        #expect(WindowPhases.combined([.background]) == .background)
        #expect(WindowPhases.combined([.background, .active]) == .active)
        #expect(WindowPhases.combined([.background, .inactive]) == .inactive)
        #expect(WindowPhases.combined([.background, .background]) == .background)

        var phases = WindowPhases()
        let a = UUID(), b = UUID()
        #expect(phases.set(.active, for: a) == .active, "the first window's phase is the app's")
        #expect(phases.set(.active, for: b) == nil, "a second active window changes nothing")
        #expect(phases.set(.background, for: b) == nil, "one window going to the background leaves the app in front")
        #expect(phases.set(.background, for: a) == .background, "the last one going takes the app with it")
        #expect(phases.set(.active, for: a) == .active)
        #expect(phases.remove(a) == .background, "closing the active window leaves the other's phase")
        #expect(phases.remove(b) == nil, "no windows: nothing to say")
    }
}
