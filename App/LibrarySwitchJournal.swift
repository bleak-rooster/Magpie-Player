import Foundation
import MagpieCore

/// Round 29 E1 (owner, 2026-11-23, Q3): "Delete them on a switch but give a warning for this." A library switch is
/// written down before anything is deleted, so a switch killed midway finishes at the next launch, before any library
/// read or phone list, and never shows the old library over deleted files (D379).
///
/// - Order: the owner confirms → **this journal is saved** (if that fails, nothing changes) → playback stops and the old
///   scope's downloads, pre-downloads, records, covers, lyrics, saved Discover and Home and match index are deleted →
///   the new source is saved and the client rebuilt → the journal is removed.
/// - Holds no address, username or secret: the old scope (the app's own hex id), the source switched to, the Aurral
///   account's hash its choice is saved under, and when it started.
struct LibrarySwitchJournal: Codable, Equatable, Sendable {
    var version = 1
    /// The library account being left (`AppModel.navidromeScope` when the switch began).
    var fromScope: String
    /// What the library plays from afterwards.
    var toSource: LibrarySource
    /// `AppModel.aurralAccountKey` of the Aurral account the choice is saved for.
    var aurralAccount: String
    var startedAt: Date
    /// Signing out of Aurral in Aurral only with Navidrome signed in is a switch to Navidrome that then signs out of
    /// Aurral (D378): done after the source is saved, before the journal goes.
    var signsOutOfAurral = false
    /// Fix round 1 (task M3): the old library's match-index snapshot file (a hash), so only it is deleted.
    var matchIndexFile: String?
    /// Fix round 2 (m1): a switch to another Aurral account; finished only if that account is the one signed in.
    var isAccountSwitch: Bool?
}

/// What reading the journal found.
enum LibrarySwitchJournalLoad: Equatable, Sendable {
    case none
    case journal(LibrarySwitchJournal)
    /// The file is there but can't be read yet (before first unlock): the switch waits for unlock, showing
    /// "Finishing the switch…", never the old library.
    case notReady
}

/// Where the journal is kept. Tests substitute their own (to fail the save, or to stop the switch at a step).
protocol LibrarySwitchJournalStoring: Sendable {
    func save(_ journal: LibrarySwitchJournal) throws
    func load() -> LibrarySwitchJournalLoad
    func clear() throws
}

/// `Application Support/Magpie/library-switch.json`: written atomically, readable after first unlock, kept out of
/// backups (a restored backup must never replay a switch on another phone's files).
struct LibrarySwitchJournalFile: LibrarySwitchJournalStoring {
    let url: URL

    init(root: URL) {
        url = root.appending(path: "Magpie", directoryHint: .isDirectory).appending(path: "library-switch.json")
    }

    func save(_ journal: LibrarySwitchJournal) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(journal)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var marked = url
        try marked.setResourceValues(values)
    }

    /// A journal that reads but doesn't decode (a later version, damage) can't say what to delete: when in doubt,
    /// nothing is deleted; it is removed and logged, and the library opens as saved.
    func load() -> LibrarySwitchJournalLoad {
        guard FileManager.default.fileExists(atPath: url.path) else { return .none }
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            Log.logger("library").info("switch journal unreadable yet: \(Log.category(of: error), privacy: .public)")
            return .notReady
        }
        guard let journal = try? JSONDecoder().decode(LibrarySwitchJournal.self, from: data), journal.version == 1,
              journal.fromScope.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) != nil else {
            Log.logger("library").error("switch journal unreadable; nothing deleted")
            try? clear()
            return .none
        }
        return .journal(journal)
    }

    func clear() throws {
        do { try FileManager.default.removeItem(at: url) } catch let error as CocoaError where error.code == .fileNoSuchFile {}
    }
}
