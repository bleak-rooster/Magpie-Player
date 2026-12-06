import Foundation
import MagpieCore
import MagpieTransfer
import Requests

/// Round 32 C1 (owner, 2026-12-06): the settings snapshot from, and into, the app (plan §7.2, D431, D434).
///
/// - The app-wide choices are read from the app's own defaults (`SettingsSnapshot.capture`), the same keys the
///   settings screens save; the account's choices from the signed-in account's keys (`currentAccountChoices`).
/// - Applying replaces those choices here (PD20): the app-wide ones are written back to their keys and every feature
///   reacts as to any change (`reloadTransferredSettings`); CarPlay's only on an iPhone; the account's only when this
///   device is signed in to the same account (the key's hash matches). The library roles are only ever set, never
///   cleared (a Finds library known here stays known: D29).
/// - Applying never sends anything to a server and never touches a per-device choice: downloads and their settings,
///   offline mode, Local Network, plain-http consent, any Allow changes switch, Lidarr and Finds set-up, the library
///   source (PD23). The main library is adopted only where Finds set-up already exists here, after a read of the
///   server's libraries (a read, never a write).
extension AppModel {
    /// The key of the signed-in account's choices; nil signed out.
    var settingsAccountKey: SnapshotAccountKey? { navidromeScope.map(SnapshotAccountKey.init(accountScope:)) }

    /// This device's settings as a snapshot (what `SettingsTransfer` publishes).
    func settingsSnapshot() -> SettingsSnapshot {
        SettingsSnapshot.capture(from: appDefaults, account: currentAccountChoices())
    }

    /// The signed-in account's choices: Playlists All or Yours, Show everyone's flows, where Aurral playlists show,
    /// Discover's hidden playlists (as saved), the main library when the owner chose it, and the Finds library.
    func currentAccountChoices() -> AccountChoices? {
        guard let scope = navidromeScope, let key = settingsAccountKey else { return nil }
        return AccountChoices(key: key, playlistShow: playlistShow.rawValue, everyonesFlows: showEveryonesFlows,
                              aurralPlaylists: aurralPlaylistPlacement.rawValue,
                              hiddenDiscoverPlaylists: appDefaults.stringArray(forKey: Self.discoverHiddenPlaylistsKey(scope)),
                              mainLibrary: mainLibraryPick == .chosen ? findsSetup?.mainLibrary?.id : nil,
                              findsLibrary: findsLibraryId)
    }

    /// Applies another device's snapshot here (D434).
    func applySettings(_ snapshot: SettingsSnapshot, includingCarPlay: Bool) {
        reloadPreferences()   // a launch before first unlock: what was saved first, so nothing older is written over
        let old = preferences
        snapshot.applyAppWide(to: appDefaults, includingCarPlay: includingCarPlay)
        reloadTransferredSettings(from: old, includingCarPlay: includingCarPlay)
        if let choices = snapshot.accountChoices(for: settingsAccountKey) { applyAccountChoices(choices) }
    }

    /// Everything in memory follows the defaults just written, and reacts as to any change. Count plays changes without
    /// sending the plays it was holding (applying sends nothing; they go with the next play).
    private func reloadTransferredSettings(from old: Preferences, includingCarPlay: Bool) {
        var loaded = preferencesStore.load()
        loaded.downloads = old.downloads   // never transferred: this device's, as they are
        if !includingCarPlay { loaded.carPlay = old.carPlay }
        loaded = loaded.normalised()
        if loaded != old {
            preferences = loaded
            preferencesDidChange(from: old)
        }
        reloadSavedTheme()
        let counts = appDefaults.object(forKey: Self.countPlaysKey) as? Bool ?? true
        if counts != countPlays {
            countPlays = counts
            playCounting.set(counts)
        }
        let withDefaults = appDefaults.object(forKey: NewMusicSettings.withMyDefaultsKey) as? Bool ?? true
        if newMusic.withMyDefaults != withDefaults { newMusic.withMyDefaults = withDefaults }
        let whenYouAdd = appDefaults.data(forKey: NewMusicSettings.whenYouAddKey)
            .flatMap { try? JSONDecoder().decode(DownloadChoices.self, from: $0) } ?? .defaults
        if newMusic.whenYouAdd != whenYouAdd { newMusic.whenYouAdd = whenYouAdd }
        let findOnline = appDefaults.object(forKey: LyricsKeeper.findOnlineKey) as? Bool ?? false
        if lyricsKeeper.findOnline != findOnline { lyricsKeeper.findOnline = findOnline }
        if let runner {
            let seconds = stallLimit.seconds
            Task { await runner.setStallLimit(seconds) }
        }
    }

    /// The account's choices, through each one's own setter (so each list follows at once).
    private func applyAccountChoices(_ choices: AccountChoices) {
        guard let scope = navidromeScope else { return }
        if let show = choices.playlistShow.flatMap(PlaylistShow.init(rawValue:)), show != playlistShow { playlistShow = show }
        if let everyone = choices.everyonesFlows, everyone != showEveryonesFlows { showEveryonesFlows = everyone }
        if let placement = choices.aurralPlaylists.flatMap(AurralPlaylistPlacement.init(rawValue:)),
           placement != aurralPlaylistPlacement { aurralPlaylistPlacement = placement }
        if let hidden = choices.hiddenDiscoverPlaylists {
            appDefaults.set(hidden, forKey: Self.discoverHiddenPlaylistsKey(scope))
        }
        if let finds = choices.findsLibrary, appDefaults.object(forKey: Self.findsLibraryKey(scope)) as? Int != finds {
            appDefaults.set(finds, forKey: Self.findsLibraryKey(scope))
            syncFindsIdentity()
            findsLibraryLearned()
        }
        if let main = choices.mainLibrary { adoptMainLibrary(main, scope: scope) }
    }

    /// The main library lives in this device's Finds set-up: adopted only where that set-up exists, the library is on the
    /// server's list (read, never written) and isn't the Finds library.
    private func adoptMainLibrary(_ id: Int, scope: String) {
        guard let setup = findsSetup, setup.mainLibrary?.id != id, setup.library?.id != id, !isOffline else { return }
        Task { [weak self] in
            guard let self, let libraries = try? await self.navidromeLibraries(), self.navidromeScope == scope,
                  let library = libraries.first(where: { $0.id == id }) else { return }
            self.chooseMainLibrary(library)
        }
    }
}
