import Foundation
import MagpieCore
import Playback
import Synchronization
#if os(iOS)
import UIKit
#endif

/// Downloads for the signed-in account (spec §6): one `AudioStore` and one `DownloadManager` per server scope,
/// built at sign-in and erased at sign-out.
extension AppModel {
    /// Builds the store and manager for this session's scope (the app's own hex id, never a server string). A
    /// manager stopped just before (a sign-out, a sign-in over a session) finishes its teardown first.
    ///
    /// `stopDownloads(erase: false)` keeps the old scope's files: signing in over a session to the same account
    /// keeps its downloads. Round 30 C (owner, 2026-11-30, item 3): the sweep here, before the new manager starts,
    /// removes only the scopes a sign-out or a library switch tombstoned (one cut short by the app being killed);
    /// another account's folders, or this account's under another scope, are never removed blindly (D408).
    func startDownloads() {
        stopDownloads(erase: false)
        guard let scope = navidromeScope else { return }
        // Fix round 1 (security CM1, CM2): a tombstone naming this scope (a sign-out cut short) is finished now, before
        // any store is built on it, so nothing can load its old index; if it can't be, downloads stay off this session
        // and the tombstone stays for the next start. No store is ever opened under a tombstone.
        // Fix round 2 (R1): said in Downloads and Settings, the Download capsule hidden, retried on each return.
        guard finishScopeTombstone(scope) else { downloadsUnavailable = true; return }
        downloadsUnavailable = false
        let store = AudioStore(root: dataDirectory, scope: scope,
                               isProtectedDataAvailable: ProtectedDataSnapshot.shared.isAvailable)
        let manager = DownloadManager(
            store: store, fetcher: audioFetcher, network: network,
            preferences: { [weak self] in self?.preferences.downloads ?? .defaultValue },
            url: { [weak self] song, quality in
                guard self?.libraryURLsAllowed == true else { return nil }   // Round 29 E1 (D378, D383)
                return self?.session?.client.streamURL(songId: song.id, maxBitRate: quality.maxBitRate, format: quality.format)
            },
            coverURL: { [weak self] id in self?.coverArtURL(id, size: DownloadManager.coverSize) },
            // Manual downloads also wait while the server is suspect (Task 14): they'd only fail.
            isOffline: { [weak self] in self.map { $0.isOffline || $0.reachability.isSuspect } ?? false },
            // Only suspect (flake fix): a download already running isn't cut off because another one timed out.
            isOnlySuspect: { [weak self] in self.map { !$0.isOffline && $0.reachability.isSuspect } ?? false },
            backgroundFetcher: backgroundAudioFetcher)
        downloads = manager
        // Round 28 O2 (D334): a recorded artist's picture at 300 px.
        manager.artistCoverURL = { [weak self] id in self?.coverArtURL(id, size: 300) }
        // R1: a launch for the background session's events stores what they delivered before the system is told.
        (backgroundAudioFetcher as? BackgroundAudioFetcher)?.onEventsFinished = { @MainActor [weak self] in
            await self?.downloads?.deliveriesSettled()
        }
        // Round 29 E1 fix round 1 (task I4, D382): busy holds downloads and covers until its wake.
        manager.isLibraryBusy = { [weak self] in self?.isLibraryBusy ?? false }
        manager.onLibraryBusy = { [weak self] seconds in self?.noteLibraryBusy(seconds: seconds) }
        applyLaunchPresence(to: manager)   // P1: a launch in the background starts held
        // Task 13: songs on the phone play from it; one that lands or leaves re-sends the songs after the current one.
        manager.onLocalFilesChanged = { [weak self, weak manager] in
            guard let self, let manager, self.downloads === manager else { return }
            self.localFiles.set(manager.localFiles)
            self.player.upcomingURLsChanged()
            self.preDownloadLanded()
        }
        // A download couldn't connect: probe the server, so the failure counts as a drop or as an attempt.
        manager.onUnreachable = { [weak self] in self?.downloadCouldNotConnect() }
        // Round 13 item 7: a cached copy playback holds (playing, or in the engine's window) is never swapped.
        // Round 30 B
        manager.isSongInUse = { [weak self] id in self?.playbackHoldsFile(id) ?? false }   // D404: not while streamed over
        // Round 30 B end
        let previous = downloadsTeardown, root = dataDirectory
        let ready = Task {
            await previous?.value
            await Task.detached { AppModel.sweepAudioScopes(root: root, keeping: scope) }.value
        }
        downloadsTeardown = ready
        manager.begin(after: ready)
        watchQueueForPreDownload()
        if preferences.downloads.keepFavourites { keepFavouritesChanged() }
    }

    /// Stops the manager: nothing new starts, and the work in flight is cancelled and waited for before anything
    /// else touches the scope. `erase` (sign-out) then removes all of the scope's audio. The next manager starts
    /// after this teardown, so a late completion never lands in the next account's scope (or in this one, re-made).
    ///
    /// Round 30 C (owner, 2026-11-30): a sign-out first writes the scope's tombstone, flushed, before anything is
    /// erased (sign-out calls this right after `eraseArtwork`, whose erase runs on a later turn of the main actor), so a
    /// kill midway is finished by the next start's sweep; the teardown's erase then takes the artwork folder and the
    /// tombstone too (D408).
    func stopDownloads(erase: Bool) {
        let erasing = erase ? (downloads?.store.directory.lastPathComponent ?? navidromeScope) : nil
        if let erasing { tombstoneScope(erasing); downloadsUnavailable = false }   // fix round 2: nothing to say signed out
        favouritesSync?.cancel()
        favouritesSync = nil
        preDownloadWatch?.cancel()
        preDownloadWatch = nil
        preDownloadSnapshot = nil
        cacheEviction?.cancel()
        cacheEviction = nil
        let upkeep = cacheUpkeep
        upkeep?.cancel()
        cacheUpkeep = nil
        // R1, sign-out: the background session is invalidated (its tasks cancelled), and made again when next needed.
        if erase { backgroundAudioFetcher?.invalidate() }
        guard let old = downloads else {
            if let erasing { eraseScopeAfterTeardown(erasing) }
            return
        }
        downloads = nil
        localFiles.set([:])
        old.cancelAll()
        let previous = downloadsTeardown
        downloadsTeardown = Task {
            await previous?.value
            await upkeep?.value
            await old.cancelAllAndSettle()
            if erase { await old.store.eraseScope() }
        }
        if let erasing { eraseScopeAfterTeardown(erasing) }
    }

    /// D408: the tombstone that lets a sign-out or a library switch's erase be finished by the next start. A tombstone
    /// that can't be written doesn't stop the erase the owner asked for; it only loses the kill-safety.
    func tombstoneScope(_ scope: String) {
        do {
            try AudioScopes.tombstone(root: dataDirectory, scope: scope)
        } catch {
            Log.logger("downloads").error("scope tombstone not written: \(Log.category(of: error), privacy: .public)")
        }
    }

    /// Fix round 1 (CM1, CM2): true when no tombstone names `scope` (any there is erased first, with the scope's folders,
    /// synchronously: one folder). False when the erase failed: the tombstone stays and nothing may open the scope.
    func finishScopeTombstone(_ scope: String) -> Bool {
        let root = dataDirectory
        guard AudioScopes.isTombstoned(root: root, scope: scope) else { return true }
        do {
            try AudioScopes.erase(root: root, scope: scope)
            return true
        } catch {
            Log.logger("downloads").error("scope erase not finished; downloads off: \(Log.category(of: error), privacy: .public)")
            return false
        }
    }

    /// After the teardown: the scope's audio and artwork folders, then its tombstone (D408).
    private func eraseScopeAfterTeardown(_ scope: String) {
        let previous = downloadsTeardown, root = dataDirectory
        downloadsTeardown = Task {
            await previous?.value
            await Task.detached { try? AudioScopes.erase(root: root, scope: scope) }.value
        }
    }

    func download(_ songs: [Song], reason: DownloadReason, playlist: DownloadedPlaylist? = nil, coverArtId: String? = nil) {
        downloads?.download(songs, reason: reason, playlist: playlist, coverArtId: coverArtId)
    }

    func removeDownload(_ reason: DownloadReason) async {
        await downloads?.remove(reason)
    }

    /// The launch sweep of other scopes' folders (`AudioScopes.sweep`).
    nonisolated static func sweepAudioScopes(root: URL, keeping scope: String) {
        AudioScopes.sweep(root: root, keeping: scope)
    }

    /// A song's "Remove download": it leaves the phone, whatever it was downloaded with.
    func removeSongDownload(_ songId: String) async {
        await downloads?.remove(songIds: [songId])
    }

    /// "Try again": what failed, waits for Wi-Fi or was stopped by "Downloads are full" is queued again.
    func retryDownloads() { downloads?.retryWaiting() }

    func downloadStatus(_ songIds: [String]) -> DownloadStatus {
        downloads?.status(for: songIds) ?? .none
    }

    /// An album's or playlist's status: only songs downloaded with `reason` count.
    func downloadStatus(_ songIds: [String], reason: DownloadReason) -> DownloadStatus {
        downloads?.status(for: songIds, reason: reason) ?? .none
    }

    /// "3 of 12 songs are already on this phone" under an album or playlist not downloaded as such; nil when none.
    func alreadyOnPhoneNote(_ songIds: [String], reason: DownloadReason) -> String? {
        let count = downloads?.onPhoneForOtherReasons(songIds, reason: reason) ?? 0
        guard count > 0 else { return nil }
        switch downloadStatus(songIds, reason: reason) {
        case .none, .partial: break
        default: return nil
        }
        return DownloadNoteCopy.alreadyOnPhone(count, of: songIds.count)
    }

    /// What "Remove download" confirms about a song kept for more than itself; nil when nothing to add.
    func songRemovalNote(_ songId: String) -> String? {
        let reasons = downloads?.reasons(for: songId) ?? []
        if reasons.contains(.favourites), preferences.downloads.keepFavourites {
            return "It's a favourite, so it'll come back while Keep favourites downloaded is on."
        }
        // "also" only when the song was downloaded on its own too.
        let also = reasons.contains(.song)
        if reasons.contains(where: { if case .album = $0 { true } else { false } }) {
            return DownloadNoteCopy.partOf("a downloaded album", also: also)
        }
        if reasons.contains(where: { if case .playlist = $0 { true } else { false } }) {
            return DownloadNoteCopy.partOf("a downloaded playlist", also: also)
        }
        if reasons.contains(where: { if case .artist = $0 { true } else { false } }) {
            return DownloadNoteCopy.partOf("an artist's downloaded songs", also: also)
        }
        return nil
    }

    /// A downloaded playlist opened with a connection: songs added since are downloaded, songs taken out lose the
    /// playlist (and leave the phone unless something else keeps them). A playlist that isn't downloaded is left be.
    ///
    /// Round 28 O2: never offline (Q4, D335). Fix round 1: `target` is the downloads captured when the work began
    /// (security M3); a flow's (saved as one, or one of Discover's while Aurral is set up) follows only its flow page
    /// (`asFlow`, with library copies), never the ordinary playlist page, which would swap the copies back (security M1).
    func refreshDownloadedPlaylist(_ playlist: Playlist, songs: [Song], in target: DownloadManager? = nil,
                                   asFlow: Bool = false) async {
        guard !isOffline, let downloads = target ?? self.downloads, downloads === self.downloads,
              let saved = await downloads.store.playlists().first(where: { $0.id == playlist.id }),
              self.downloads === downloads else { return }
        // Fix round 2 (N1, SN2): a flow saved as one never follows the ordinary page, Aurral set up or not.
        if !asFlow, saved.kind == .flow || (aurralSetUp && isDiscoverPlaylist(id: playlist.id)) { return }
        let ids = songs.map(\.id)
        guard saved.songIds != ids || saved.name != playlist.name || saved.coverArtId != playlist.coverArtId else { return }
        let kept = Set(ids), before = Set(saved.songIds)
        await downloads.remove(.playlist(playlist.id), songIds: saved.songIds.filter { !kept.contains($0) })
        guard self.downloads === downloads else { return }
        // Round 28 O2: what kind it is (a flow stays a flow) and its owner carry over (D331); fix round 1: a flow keeps
        // its own owner (task M6: the library's playlist owner is Aurral's account), and name and owner are bounded
        // (security M2).
        let owner = saved.kind == .flow ? saved.owner : (playlist.owner ?? saved.owner)
        let snapshot = DownloadedPlaylist(id: playlist.id, name: OfflineRecords.text(playlist.name),
                                          coverArtId: playlist.coverArtId, songIds: ids, savedAt: .now,
                                          owner: owner.map(OfflineRecords.text), kind: saved.kind,
                                          changed: playlist.changed ?? saved.changed)
        downloads.download(songs.filter { !before.contains($0.id) }, reason: .playlist(playlist.id), playlist: snapshot,
                           coverArtId: playlist.coverArtId)
    }

    /// "Keep favourites downloaded": on downloads every starred song (and lets go of songs no longer starred); off
    /// removes the favourites reason.
    func setKeepFavourites(_ on: Bool) async {
        guard let downloads else { return }
        guard on else { return await downloads.remove(.favourites) }
        let starred: [Song]
        do {
            starred = try await request { try await $0.starred() }.songs
        } catch {
            Log.logger("downloads").error("favourites failed: \(Log.category(of: error), privacy: .public)")
            return
        }
        guard !Task.isCancelled, self.downloads === downloads else { return }   // turned off, or signed out
        let ids = Set(starred.map(\.id))
        let gone = await downloads.store.entries()
            .filter { $0.reasons.contains(.favourites) && !ids.contains($0.songId) }.map(\.songId)
        await downloads.remove(.favourites, songIds: gone)
        guard !Task.isCancelled, self.downloads === downloads else { return }
        downloads.download(starred, reason: .favourites)
    }

    /// The preference changed (or a session started with it on): the latest setting wins.
    func keepFavouritesChanged() {
        favouritesSync?.cancel()
        let on = preferences.downloads.keepFavourites
        favouritesSync = Task { [weak self] in await self?.setKeepFavourites(on) }
    }

    /// A song was starred or unstarred: with "Keep favourites downloaded" on, the favourites sync runs once the
    /// starring has paused for `favouritesDebounce` (a run of stars costs one sync).
    func favouriteStarChanged() {
        guard preferences.downloads.keepFavourites, downloads != nil else { return }
        favouritesSync?.cancel()
        let delay = favouritesDebounce
        favouritesSync = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, self?.preferences.downloads.keepFavourites == true else { return }
            await self?.setKeepFavourites(true)
        }
    }

    /// "Re-download in this format": every download not at the download quality is fetched again and swapped in.
    func redownloadAtCurrentQuality() async {
        guard let downloads else { return }
        let quality = preferences.downloads.quality
        let ids = await downloads.store.entries()
            .filter { $0.kind == .download && $0.quality != quality }.map(\.songId).sorted()
        downloads.redownload(songIds: ids, quality: quality)
    }

    /// Also turns off "Keep favourites downloaded", or the favourites would come straight back.
    func removeAllDownloads() async {
        if preferences.downloads.keepFavourites { updatePreferences { $0.downloads.keepFavourites = false } }
        favouritesSync?.cancel()
        favouritesSync = nil
        await downloads?.removeAllDownloads()
    }

    func clearCache() async { await downloads?.clearCache() }

    var storageUsage: AudioUsage {
        get async { await downloads?.store.usage() ?? AudioUsage(downloadBytes: 0, cacheBytes: 0) }
    }
}

/// UIApplication's `isProtectedDataAvailable`, readable from any thread: the audio store asks from its own actor.
/// Kept current from the protected-data notifications.
final class ProtectedDataSnapshot: Sendable {
    #if os(iOS)
    @MainActor static let shared = ProtectedDataSnapshot(notifications: .default,
                                                         initial: UIApplication.shared.isProtectedDataAvailable)
    #endif

    private let available: Mutex<Bool>
    private let center: NotificationCenter
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(notifications center: NotificationCenter, initial: Bool) {
        available = Mutex(initial)
        self.center = center
        #if os(iOS)
        observers = [
            center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil,
                               queue: nil) { [weak self] _ in self?.set(true) },
            center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil,
                               queue: nil) { [weak self] _ in self?.set(false) },
        ]
        #endif
    }

    deinit { observers.forEach(center.removeObserver) }

    /// For `AudioStore(isProtectedDataAvailable:)`.
    var isAvailable: @Sendable () -> Bool { { [self] in available.withLock { $0 } } }

    private func set(_ value: Bool) { available.withLock { $0 = value } }
}

/// Round 32 I2 fix round 1 (review M3; D450): the download notes that name the device, as functions the tests can read.
enum DownloadNoteCopy {
    /// "3 of 12 songs are already on this phone" ("…on this iPad" on an iPad).
    static func alreadyOnPhone(_ count: Int, of total: Int) -> String {
        "\(count) of \(total) songs are already on \(DeviceCopy.thisPhone)"
    }

    /// "It's also part of a downloaded album; removing it here takes it off this phone."
    static func partOf(_ what: String, also: Bool) -> String {
        "It's \(also ? "also " : "")part of \(what); removing it here takes it off \(DeviceCopy.thisPhone)."
    }
}
