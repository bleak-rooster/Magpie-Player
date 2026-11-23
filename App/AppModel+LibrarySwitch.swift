import Foundation
import MagpieCore
import Playback

/// What a switch deletes from this phone, read from the downloads store when the warning opens (D379).
struct LibrarySwitchPreview: Equatable, Sendable {
    var songs = 0
    var albums = 0
    var playlists = 0
    var flows = 0
    /// The downloaded songs' size on the phone.
    var bytes: Int64 = 0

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
}

/// Round 29 E1 (owner, 2026-11-23, Q3: "Delete them on a switch but give a warning for this."): a library switch
/// deletes this phone's downloads of the old library and everything kept for them, after a warning naming them (D379).
///
/// Order, each step idempotent (already gone counts as done): (a) the owner confirms (the view; Cancel changes
/// nothing); (b) the journal is saved, and if it can't be, nothing happens; (c) playback stops, the queue clears, the
/// old library's downloads, pre-downloads, page reads and match index stop; (d) for the old scope: `Audio/<scope>/`
/// (downloads, pre-downloads, records, covers, lyrics), the kept pictures, Discover's saved file (D283), Home's saved
/// shelves and the match index are deleted; (e) the new source is saved and the library opened on it; (f) the journal
/// is removed. A journal found at launch runs (c)–(f) before any library read or phone list ("Finishing the switch…"
/// meanwhile; before first unlock, until unlock). Sign-ins, Lidarr and settings are untouched; nothing is sent to any
/// server by the deletion.
extension AppModel {
    /// The warning's counts and size, from the downloads store as it is now.
    func librarySwitchPreview() async -> LibrarySwitchPreview {
        guard let store = downloads?.store else { return LibrarySwitchPreview() }
        return LibrarySwitchPreview.read(entries: await store.entries(), playlists: await store.playlists())
    }

    /// Steps (b)–(f) for a switch the owner confirmed. Only this saves the journal, and nothing is deleted before
    /// that save succeeded (pinned by check-writes).
    func switchLibrary(to target: LibrarySource, signingOutOfAurral: Bool = false) async -> LibrarySwitchOutcome {
        guard !librarySource.finishingSwitch, target != librarySourceInUse, let connection = discover.connection,
              let fromScope = navidromeScope, libraryChoice?.availability(target) == .selectable
        else { return .notAllowed }
        let journal = LibrarySwitchJournal(fromScope: fromScope, toSource: target,
                                           aurralAccount: Self.aurralAccountKey(connection),
                                           startedAt: librarySource.now(), signsOutOfAurral: signingOutOfAurral)
        do {
            try librarySource.journal.save(journal)
        } catch {
            Log.logger("library").error("switch journal not saved: \(Log.category(of: error), privacy: .public)")
            return .couldNotSave
        }
        do {
            try librarySwitchStep(.journalSaved)
            try await finishLibrarySwitch(journal)
        } catch {
            return .stopped
        }
        return .switched
    }

    /// At launch (from `resumeSavedSession`), before anything is read: a journal left by a switch is finished first.
    /// Returns true when the launch must wait (a switch is finishing, or its journal can't be read before unlock).
    func resumeLibrarySwitchIfNeeded() -> Bool {
        switch librarySource.journal.load() {
        case .none:
            return false
        case .notReady:
            librarySource.finishingSwitch = true
            waitForUnlockToFinishSwitch()
            return true
        case .journal(let journal):
            librarySource.finishingSwitch = true
            guard librarySource.resuming == nil else { return true }
            librarySource.resuming = Task { [weak self] in
                guard let self else { return }
                do { try await self.finishLibrarySwitch(journal) } catch {
                    Log.logger("library").error("switch not finished: \(Log.category(of: error), privacy: .public)")
                }
                self.librarySource.resuming = nil
            }
            return true
        }
    }

    /// Steps (c)–(f). Each is safe to run again: a kill anywhere leaves the journal, and the next launch runs them all.
    func finishLibrarySwitch(_ journal: LibrarySwitchJournal) async throws {
        librarySource.finishingSwitch = true
        // (c) Playback stops, the queue clears; downloads, pre-downloads, page reads and the match index stop.
        endLibrarySessionForSwitch()
        try librarySwitchStep(.stopped)
        await downloadsTeardown?.value   // cancelled work has settled: nothing lands in the old scope afterwards
        // (d) The old scope's files, by its name alone.
        try AudioStore.eraseScope(root: dataDirectory, scope: journal.fromScope)
        try librarySwitchStep(.audioDeleted)
        eraseArtwork(scope: journal.fromScope)
        forgetDiscoverSnapshots()
        forgetHomeShelves()
        eraseMatchIndexSnapshots()
        try librarySwitchStep(.deleted)
        // (e) The new source; signing out of Aurral when that is what asked for the switch (D378).
        saveLibrarySource(journal.toSource, aurralAccount: journal.aurralAccount)
        try librarySwitchStep(.sourceSaved)
        if journal.signsOutOfAurral { disconnectAurral() }
        librarySource.finishingSwitch = false
        openLibrary()
        // (f) Done.
        do { try librarySource.journal.clear() } catch {
            Log.logger("library").error("switch journal not removed: \(Log.category(of: error), privacy: .public)")
        }
        try librarySwitchStep(.journalCleared)
    }

    private func librarySwitchStep(_ step: LibrarySwitchStep) throws {
        try librarySource.afterStep?(step)
    }
}

/// Round 29 E1: the switch's words (plan §8, final).
enum LibrarySwitchCopy {
    static func title(to source: LibrarySource) -> String {
        source == .aurralOnly ? "Play your library from Aurral only?" : "Play your library from Navidrome?"
    }

    /// "This deletes the music downloaded from Navidrome on this phone: 12 songs, 1 album and 2 flows (48.2 MB). It
    /// can't be undone. What's playing stops." Parts with a count of 0 are left out; with nothing downloaded, only
    /// "What's playing stops."
    static func message(from source: LibrarySource, _ preview: LibrarySwitchPreview) -> String {
        guard !preview.isEmpty else { return stops }
        let parts = [count(preview.songs, "song"), count(preview.albums, "album"), count(preview.playlists, "playlist"),
                     count(preview.flows, "flow")].compactMap { $0 }
        let size = ByteCountFormatter.string(fromByteCount: preview.bytes, countStyle: .file)
        let server = source == .navidrome ? "Navidrome" : "Aurral"
        return "This deletes the music downloaded from \(server) on this phone: \(list(parts)) (\(size)). It can\u{2019}t be undone. \(stops)"
    }

    static let stops = "What\u{2019}s playing stops."
    static let deleteAndSwitch = "Delete and Switch"
    static let switchOnly = "Switch"
    static let finishing = "Finishing the switch\u{2026}"
    static let couldNotSave = "Couldn\u{2019}t switch. Nothing was changed."

    static func confirm(_ preview: LibrarySwitchPreview) -> String { preview.isEmpty ? switchOnly : deleteAndSwitch }

    private static func count(_ n: Int, _ noun: String) -> String? {
        n == 0 ? nil : n == 1 ? "1 \(noun)" : "\(n) \(noun)s"
    }

    private static func list(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }
}
