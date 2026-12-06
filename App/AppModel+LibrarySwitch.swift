import Foundation
import MagpieCore
import MatchIndex
import Playback

/// What a switch deletes from this phone, read from the downloads store when the warning opens (D379).
struct LibrarySwitchPreview: Equatable, Sendable {
    var songs = 0
    var albums = 0
    var playlists = 0
    var flows = 0
    /// The downloaded songs' size on the phone.
    var bytes: Int64 = 0
    /// Fix round 1 (design H4): downloads queued or running now ("Downloads in progress stop.").
    var inProgress = 0

    var isEmpty: Bool { songs == 0 && playlists == 0 && flows == 0 }

    /// Downloads only (pre-downloads go too, unnamed): songs, the albums downloaded as albums, the playlists and the
    /// flows downloaded as such.
    static func read(entries: [AudioEntry], playlists: [DownloadedPlaylist]) -> LibrarySwitchPreview {
        let downloads = entries.filter { $0.kind == .download }
        var albums = Set<String>()
        for entry in downloads {
            for case .album(let id) in entry.reasons { albums.insert(id) }
        }
        let bytes = downloads.reduce(Int64(0)) { sum, entry in
            let (total, overflow) = sum.addingReportingOverflow(max(0, entry.size))
            return overflow ? .max : total
        }
        let flows = playlists.filter { $0.kind == .flow }.count
        return LibrarySwitchPreview(songs: downloads.count, albums: albums.count, playlists: playlists.count - flows,
                                    flows: flows, bytes: bytes)
    }
}

/// How a switch ended.
enum LibrarySwitchOutcome: Equatable, Sendable {
    case switched
    /// The journal couldn't be saved: nothing changed ("Couldn't switch. Nothing was changed.").
    case couldNotSave
    /// Not a switch that can be made now (the same source, a choice not selectable, a switch already finishing).
    case notAllowed
    /// A test stopped it at a step (as a kill would); the next launch finishes it.
    case stopped
    /// Fix round 1 (design H1): a step failed; "Couldn't finish changing your library." with Try Again.
    case failed
}

/// Round 29 E1 (owner, 2026-11-23, Q3: "Delete them on a switch but give a warning for this."): a library switch
/// deletes this phone's downloads of the old library and everything kept for them, after a warning naming them (D379).
///
/// Order, each step idempotent (already gone counts as done): (a) the owner confirms (the view; Cancel changes
/// nothing); (b) the journal is saved, and if it can't be, nothing happens (a half-written one is removed); (c) playback
/// stops, the queue clears, the old library's downloads, pre-downloads, page reads, lyrics and match index stop; (d) for
/// the old scope: `Audio/<scope>/` (downloads, pre-downloads, records, covers, lyrics), its kept pictures, Home's saved
/// shelves and its match-index snapshot are deleted, off the main actor and waited for; Discover's saved lists go too
/// (all of them: see `eraseDiscoverLists`); (e) the new source is saved and the library opened on it; (f) the journal
/// is removed. A journal found at launch runs (c)–(f) before any library read or phone list ("Finishing the switch…";
/// before first unlock, until unlock). A step that fails shows "Couldn't finish changing your library." with Try Again
/// (fix round 1, design H1). Sign-ins, Lidarr and settings are untouched; nothing is sent to any server by the deletion.
extension AppModel {
    /// The warning's counts and size, from the downloads store as it is now.
    func librarySwitchPreview() async -> LibrarySwitchPreview {
        guard let downloads else { return LibrarySwitchPreview() }
        var preview = LibrarySwitchPreview.read(entries: await downloads.store.entries(), playlists: await downloads.store.playlists())
        preview.inProgress = downloads.jobs.filter(\.isManual).count
        return preview
    }

    /// Steps (b)–(f) for a switch the owner confirmed. Only this (and an account switch, which also saves first) saves
    /// the journal, and nothing is deleted before that save succeeded (pinned by check-writes).
    func switchLibrary(to target: LibrarySource, signingOutOfAurral: Bool = false) async -> LibrarySwitchOutcome {
        guard !librarySource.finishingSwitch, !librarySource.accountSwitchSigningIn,   // crash hunt R29X2 (hunt 5)
              target != librarySourceInUse, let connection = discover.connection,
              let fromScope = navidromeScope, libraryChoice?.availability(target) == .selectable
        else { return .notAllowed }
        let journal = librarySwitchJournal(fromScope: fromScope, toSource: target,
                                           aurralAccount: Self.aurralAccountKey(connection), signsOutOfAurral: signingOutOfAurral)
        guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }
        return await runLibrarySwitch(journal, kind: .changing)
    }

    /// The journal for a switch from the session now: the old scope and the hashed names of its match-index snapshot and
    /// Discover lists (no address or name, fix round 1, task M3).
    func librarySwitchJournal(fromScope: String, toSource: LibrarySource, aurralAccount: String,
                              signsOutOfAurral: Bool = false) -> LibrarySwitchJournal {
        var journal = LibrarySwitchJournal(fromScope: fromScope, toSource: toSource, aurralAccount: aurralAccount,
                                           startedAt: librarySource.now(), signsOutOfAurral: signsOutOfAurral)
        if let s = session, let directory = matchIndexDirectoryForSwitch {
            journal.matchIndexFile = MatchIndexStore.snapshotURL(server: s.endpoint.bases[0].absoluteString, user: s.username,
                                                                 in: directory).lastPathComponent
        }
        return journal
    }

    /// (b): saved, or nothing changed. Fix round 1 (task I2): a save that wrote the file and then failed removes it.
    func saveLibrarySwitchJournal(_ journal: LibrarySwitchJournal) -> Bool {
        do {
            try librarySource.journal.save(journal)
            return true
        } catch {
            try? librarySource.journal.clear()
            Log.logger("library").error("switch journal not saved: \(Log.category(of: error), privacy: .public)")
            return false
        }
    }

    /// (c)–(f), saying how it went: a test's stop is a kill (the next launch finishes it); any other failure offers Try
    /// Again (design H1).
    func runLibrarySwitch(_ journal: LibrarySwitchJournal, kind: LibrarySwitchKind) async -> LibrarySwitchOutcome {
        librarySource.finishingKind = kind
        librarySource.switchFailed = false
        librarySource.waitingForUnlock = false   // fix round 2 (m2): the run has started
        do {
            try librarySwitchStep(.journalSaved)
            try await finishLibrarySwitch(journal)
            return .switched
        } catch is LibrarySwitchStopped {
            return .stopped
        } catch {
            Log.logger("library").error("switch not finished: \(Log.category(of: error), privacy: .public)")
            librarySource.failedJournal = journal
            librarySource.switchFailed = true
            return .failed
        }
    }

    /// Design H1: Try Again: the idempotent steps again, from the journal (read again if it couldn't be before).
    func retryLibrarySwitch() async {
        // Crash hunt R29X2 (hunt 2): not beside a resumed run an unlock has just started.
        guard librarySource.switchFailed, librarySource.resuming == nil else { return }
        let journal: LibrarySwitchJournal
        if let failed = librarySource.failedJournal {
            journal = failed
        } else if case .journal(let read) = librarySource.journal.load() {
            journal = read
        } else if case .none = librarySource.journal.load() {
            librarySource.switchFailed = false   // nothing left to finish: the library opens as saved
            librarySource.finishingSwitch = false
            return openLibrary()
        } else {
            return   // still unreadable: the failure stays, with Try Again
        }
        _ = await runLibrarySwitch(journal, kind: librarySource.finishingKind)
    }

    /// At launch (from `resumeSavedSession`), before anything is read: a journal left by a switch is finished first.
    /// Returns true when the launch must wait (a switch is finishing, its journal can't be read before unlock, or it
    /// failed).
    func resumeLibrarySwitchIfNeeded() -> Bool {
        switch librarySource.journal.load() {
        case .none:
            // Crash hunt R29X2 (hunt 6): a journal that waited for unlock and then read as damaged (removed, nothing
            // deleted) leaves no switch finishing: the car isn't locked for good, and later switches can be made.
            librarySource.finishingSwitch = false
            librarySource.waitingForUnlock = false
            return false
        case .notReady:
            librarySource.finishingSwitch = true
            librarySource.finishingKind = .resuming
            if librarySource.protectedDataAvailable() {
                librarySource.switchFailed = true   // design H1: readable data, unreadable journal: a failure, Try Again
                librarySource.waitingForUnlock = false
            } else {
                librarySource.waitingForUnlock = true   // fix round 2 (m2): the car says locked
                waitForUnlockToFinishSwitch()
            }
            return true
        case .journal(let journal):
            librarySource.finishingSwitch = true
            guard librarySource.resuming == nil else { return true }
            librarySource.resuming = Task { [weak self] in
                guard let self else { return }
                _ = await self.runLibrarySwitch(journal, kind: .resuming)
                self.librarySource.resuming = nil
            }
            return true
        }
    }

    /// Steps (c)–(f). Each is safe to run again: a kill anywhere leaves the journal, and the next launch runs them all.
    func finishLibrarySwitch(_ journal: LibrarySwitchJournal) async throws {
        // Fix round 2 (m1): an account switch whose new sign-in never landed (killed before it) deletes nothing: the
        // journal goes and the library opens as saved. If the journal can't be removed, the next launch checks again.
        // Crash hunt R29X2 (hunt 1): a launch before first unlock read no Aurral account; the Keychain is asked again
        // (unlocked by now), or the landed switch would be taken for one that never signed in.
        if journal.isAccountSwitch == true,
           (discover.connection ?? discover.store.load()).map(Self.aurralAccountKey) != journal.aurralAccount {
            Log.logger("library").info("account switch never signed in; nothing deleted")
            try? librarySource.journal.clear()
            librarySource.finishingSwitch = false
            librarySource.failedJournal = nil
            if session == nil { openLibrary() }
            return
        }
        librarySource.finishingSwitch = true
        // (c) Playback stops, the queue clears; downloads, pre-downloads, page reads, lyrics and the match index stop.
        endLibrarySessionForSwitch()
        downloadsUnavailable = false   // Round 30 C fix round 3 (m2): the old library's downloads are ending
        try librarySwitchStep(.stopped)
        await downloadsTeardown?.value   // cancelled work has settled: nothing lands in the old scope afterwards
        // (d) The old scope's files, by its name alone, off the main actor and waited for (fix round 1, M2, M4).
        let root = dataDirectory, scope = journal.fromScope
        tombstoneScope(scope)   // Round 30 C (D408): flushed before the erase; the next start's sweep clears it
        try await Task.detached { try AudioStore.eraseScope(root: root, scope: scope) }.value
        try librarySwitchStep(.audioDeleted)
        await eraseArtworkForSwitch(scope: scope)
        eraseDiscoverLists()
        await Task.detached { try? FileManager.default.removeItem(at: HomeShelfCache(root: root, scope: scope).url) }.value
        if let name = journal.matchIndexFile, let directory = matchIndexDirectoryForSwitch,
           name.wholeMatch(of: /[0-9a-f]{1,64}\.json/) != nil {
            let file = directory.appending(path: "Magpie/MatchIndex").appending(path: name)
            await Task.detached { try? FileManager.default.removeItem(at: file) }.value
        }
        try librarySwitchStep(.deleted)
        // (e) The new source; signing out of Aurral when that is what asked for the switch (D378).
        saveLibrarySource(journal.toSource, aurralAccount: journal.aurralAccount)
        try librarySwitchStep(.sourceSaved)
        if journal.signsOutOfAurral { disconnectAurral() }
        librarySource.finishingSwitch = false
        librarySource.switchFailed = false
        librarySource.failedJournal = nil
        openLibrary()
        // (f) Done.
        do { try librarySource.journal.clear() } catch {
            Log.logger("library").error("switch journal not removed: \(Log.category(of: error), privacy: .public)")
        }
        // Design H7: said once, on Home (and to VoiceOver).
        let done = LibrarySwitchCopy.nowPlaysFrom(librarySourceInUse)
        libraryEdits.notify(done, symbol: "checkmark.circle")
        ReachabilityState.postAnnouncement(done)
        try librarySwitchStep(.journalCleared)
    }

    /// M4: the kept pictures of the old scope, waited for (the memory copies go too).
    private func eraseArtworkForSwitch(scope: String) async {
        ArtworkCache.shared.removeAll()
        ArtworkReloads.shared.reset()
        ReadyCovers.shared.ids = [:]
        await artworkDisk.eraseScope(scope, generation: ArtworkCache.shared.generation)
    }

    /// Fix round 1 (task M3, recorded in D379): Discover's saved lists can't be removed for one scope alone. Its store
    /// (`DiscoverSnapshotStore`) stops its background pass, which could write the old scope's file again afterwards,
    /// only through `forget`, which removes every account's file. Only one Aurral account's lists exist at a time
    /// (another Aurral user or a sign-out already removes them), so this removes the old library's lists and those of
    /// the same Aurral account under the other library, which is read again.
    private func eraseDiscoverLists() {
        forgetDiscoverSnapshots()
    }

    private func librarySwitchStep(_ step: LibrarySwitchStep) throws {
        try librarySource.afterStep?(step)
    }
}

/// Round 29 E1: the switch's words (plan §8, final; fix round 1: the controller's copy ruling on design H4, H3, M1, H7).
enum LibrarySwitchCopy {
    static func title(to source: LibrarySource) -> String {
        source == .aurralOnly ? "Play your library from Aurral only?" : "Play your library from Navidrome?"
    }

    /// "This deletes the music downloaded from Navidrome on this phone: 12 songs, including 1 album and 2 flows, 48.2 MB.
    /// It can't be undone. Your music on Navidrome isn't touched; you can download it again later. What's playing
    /// stops." Parts with a count of 0 are left out; "Downloads in progress stop." when downloads are queued or running.
    static func message(from source: LibrarySource, _ preview: LibrarySwitchPreview) -> String {
        let tail = stops + (preview.inProgress > 0 ? " " + inProgressStop : "")
        guard !preview.isEmpty else { return tail }
        return deletion(from: source, preview) + " " + tail
    }

    /// The deletion sentences alone (also the sign-out-as-switch dialog's).
    static func deletion(from source: LibrarySource, _ preview: LibrarySwitchPreview) -> String {
        let server = source == .navidrome ? "Navidrome" : "Aurral"
        let parts = [count(preview.albums, "album"), count(preview.playlists, "playlist"), count(preview.flows, "flow")]
            .compactMap { $0 }
        var what = count(preview.songs, "song") ?? ""
        if !parts.isEmpty { what += (what.isEmpty ? "" : ", including ") + list(parts) }
        let size = ByteCountFormatter.string(fromByteCount: preview.bytes, countStyle: .file)
        return "This deletes the music downloaded from \(server) on \(DeviceCopy.thisPhone): \(what), \(size). It can\u{2019}t be undone. "
            + "Your music on \(server) isn\u{2019}t touched; you can download it again later."
    }

    static let stops = "What\u{2019}s playing stops."
    static let inProgressStop = "Downloads in progress stop."
    static let deleteAndSwitch = "Delete and Switch"
    static let switchOnly = "Switch"
    static let finishing = "Finishing the switch\u{2026}"
    static let changing = "Changing where your library plays from\u{2026}"
    static let couldNotSave = "Couldn\u{2019}t switch. Nothing was changed."
    static let failed = "Couldn\u{2019}t finish changing your library."
    static let tryAgain = "Try Again"

    static func finishingText(_ kind: LibrarySwitchKind) -> String { kind == .changing ? changing : finishing }

    static func confirm(_ preview: LibrarySwitchPreview) -> String { preview.isEmpty ? switchOnly : deleteAndSwitch }

    /// Design H7: said once the switch is done.
    static func nowPlaysFrom(_ source: LibrarySource) -> String {
        "Your library now plays from \(source == .navidrome ? "Navidrome" : "Aurral")."
    }

    // Design H3: signing out of Aurral in Aurral only with Navidrome signed in.
    static let signOutTitle = "Sign out of Aurral?"
    static func signOutMessage(_ preview: LibrarySwitchPreview) -> String {
        "Your library will play from Navidrome. " + message(from: .aurralOnly, preview)
    }
    static func signOutConfirm(_ preview: LibrarySwitchPreview) -> String {
        preview.isEmpty ? "Sign Out" : "Delete and Sign Out"
    }
    // Design M11: signing out of Aurral in Aurral only with no Navidrome.
    static let signOutEverythingMessage = "Your library goes from \(DeviceCopy.thisPhone), with its downloads. Magpie will ask where your music is."

    // Task I7: another Aurral account in Aurral only.
    static let accountTitle = "Play your library from another Aurral account?"

    private static func count(_ n: Int, _ noun: String) -> String? {
        n == 0 ? nil : n == 1 ? "1 \(noun)" : "\(n) \(noun)s"
    }

    private static func list(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }
}
