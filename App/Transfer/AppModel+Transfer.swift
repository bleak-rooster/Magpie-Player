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
///   device is signed in to the same account (the record's salted key matches). The Finds library is set only where
///   none is known here and never to this device's main library; the library roles are never cleared (D29).
/// - Applying never sends anything to a server and never touches a per-device choice: downloads and their settings,
///   offline mode, Local Network, plain-http consent, any Allow changes switch, Lidarr and Finds set-up, the library
///   source (PD23). The main library is adopted only where Finds set-up already exists here, after a read of the
///   server's libraries (a read, never a write).
extension AppModel {
    /// This device's settings as a snapshot (what `SettingsTransfer` publishes), the account's choices under `accountKey`
    /// (derived off the main actor for the signed-in account; nil: no account part).
    func settingsSnapshot(accountKey: SnapshotAccountKey?) -> SettingsSnapshot {
        SettingsSnapshot.capture(from: appDefaults, account: accountKey.flatMap(currentAccountChoices(key:)))
    }

    /// The signed-in account's choices: Playlists All or Yours, Show everyone's flows, where Aurral playlists show,
    /// the playlists Discover never lists (Aurral's empty unclaimed ones and Aurral 3's old copies, as last worked out from
    /// a read: not a choice the owner made, D273, D362), the main library when the owner chose it, and the Finds library.
    func currentAccountChoices(key: SnapshotAccountKey) -> AccountChoices? {
        guard let scope = navidromeScope else { return nil }
        return AccountChoices(key: key, playlistShow: playlistShow.rawValue, everyonesFlows: showEveryonesFlows,
                              aurralPlaylists: aurralPlaylistPlacement.rawValue,
                              hiddenDiscoverPlaylists: appDefaults.stringArray(forKey: Self.discoverHiddenPlaylistsKey(scope)),
                              mainLibrary: mainLibraryPick == .chosen ? findsSetup?.mainLibrary?.id : nil,
                              findsLibrary: findsLibraryId)
    }

    /// Applies another device's snapshot here (D434). The app-wide choices at once; the account's once the record's key
    /// is found to be this account's (derived again off the main actor, fix round 1 security M2), and only if this
    /// device is still signed in to that account then.
    func applySettings(_ snapshot: SettingsSnapshot, includingCarPlay: Bool) async {
        reloadPreferences()   // a launch before first unlock: what was saved first, so nothing older is written over
        let old = preferences
        snapshot.applyAppWide(to: appDefaults, includingCarPlay: includingCarPlay)
        reloadTransferredSettings(from: old, includingCarPlay: includingCarPlay)
        guard let scope = navidromeScope, snapshot.account != nil else { return }
        let choices = await Task.detached(priority: .userInitiated) { snapshot.accountChoices(forScope: scope) }.value
        guard let choices, navidromeScope == scope else { return }
        applyAccountChoices(choices)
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
        // Fix round 1 (security M1, review I1): a Finds library already known here is never replaced (D29: its songs
        // must stay finds), and this device's main library never becomes the Finds library.
        if let finds = choices.findsLibrary, appDefaults.object(forKey: Self.findsLibraryKey(scope)) == nil,
           findsSetup?.library == nil, finds != mainLibraryId {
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
