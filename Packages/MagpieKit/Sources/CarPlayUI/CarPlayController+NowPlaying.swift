#if os(iOS) && canImport(CarPlay)
import CarPlay
import MagpieCore
import Playback

// Round 24 G (owner item 11, D234): Now Playing's own buttons, moved out of CarPlayController.swift unchanged in
// behaviour. The car's next and previous are not here: they are the system's remote commands (`NowPlayingBridge`).
extension CarPlayController {
    /// Now Playing shows the system's view of `MPNowPlayingInfoCenter` (the real square cover,
    /// H4). Our buttons: shuffle, Favourite (round 12 item 2b: the star replaced the sleep timer, which stays on the
    /// phone), Keep (the system add-to-library button, for a find that may be kept; D12, M1) and repeat, in that order
    /// (round 30 A, D399).
    func configureNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.isUpNextButtonEnabled = false   // round 13: on while there is a queue (`updateNowPlayingButtons`)
        nowPlaying.upNextTitle = CarPlayRows.upNextTitle
        nowPlaying.isAlbumArtistButtonEnabled = false   // on once the song playing has a page to go to (2d)
        nowPlaying.add(self)
        // R21 (D166): the car's mini player is new in iOS 27; on iOS 26 CarPlay keeps its own Now Playing button.
        if #available(iOS 27, *) { nowPlaying.allowsMiniPlayer = true }
        updateNowPlayingButtons()
    }

    /// Same Player calls as the lock screen's shuffle/repeat commands (`NowPlayingBridge`),
    /// which also keeps the commands' current types (the glyphs) in sync.
    func updateNowPlayingButtons() {
        CPNowPlayingTemplate.shared.updateNowPlayingButtons(nowPlayingButtons())
        CPNowPlayingTemplate.shared.isUpNextButtonEnabled = upNextButtonEnabled
    }

    /// Round 24 G fix round 1 (M5): Up Next is on while there is a queue. Read by tests from the controller, not from
    /// the shared template other suites also drive.
    var upNextButtonEnabled: Bool { player.queue.current != nil }

    /// Shuffle far left, the star in the middle, repeat far right, as `updateNowPlayingButtons` sets them; Keep (when
    /// shown, a find) between the star and repeat. Round 30 A (owner item 11, 2026-11-30; D399): CarPlay lays them out
    /// in this order (amends D12's order: Keep, shuffle, repeat, star).
    func nowPlayingButtons() -> [CPNowPlayingButton] {
        var keepButtons: [CPNowPlayingButton] = []
        let keep = keepButton
        if keep.isShown {
            let add = CPNowPlayingAddToLibraryButton { [weak self] _ in self?.keepCurrent() }
            add.isEnabled = keep.isEnabled
            add.isSelected = keep.isSelected
            keepButtons.append(add)
        }
        let shuffle = CPNowPlayingShuffleButton { [weak self] _ in
            guard let player = self?.player else { return }
            NowPlayingBridge.applyShuffle(player.isShuffled ? .off : .items, to: player)
        }
        let selection = Self.modeSelection(of: player)
        shuffle.isSelected = selection.shuffle
        let repeatButton = CPNowPlayingRepeatButton { [weak self] _ in
            guard let player = self?.player else { return }
            NowPlayingBridge.applyRepeat(NowPlayingBridge.repeatType(player.repeatMode.next), to: player)
        }
        repeatButton.isSelected = selection.repeating
        return [shuffle, favouriteButton()] + keepButtons + [repeatButton]
    }

    private var keepButton: CPKeepButton {
        let id = player.queue.current?.song.id
        return CPKeepButton.state(songId: id, mayKeep: id.map { library.mayKeep(songId: $0) } ?? false,
                                  keeping: keeping, kept: kept)
    }

    /// Keep from the car: the find's release only, through the phone's Keep; says how it went.
    private func keepCurrent() {
        guard keepButton == .offered, let id = player.queue.current?.song.id else { return }
        keeping.insert(id)
        updateNowPlayingButtons()
        Task {
            let result = await library.keep(songId: id)
            keeping.remove(id)
            if result.isKept { kept.insert(id) }
            updateNowPlayingButtons()
            showMessage(result.message)
        }
    }
}
#endif
