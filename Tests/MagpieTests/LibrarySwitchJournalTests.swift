import Foundation
import Testing
@testable import Magpie

/// Round 29 E1 (owner, 2026-11-23, Q3; D379): the switch's journal file. Saved atomically, kept out of backups, holding
/// no address, name or secret; a missing file is no switch; a damaged one deletes nothing.
@Suite final class LibrarySwitchJournalTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "LibrarySwitchJournalTests-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: root) }

    var journal: LibrarySwitchJournal {
        LibrarySwitchJournal(fromScope: "0a1b2c3d4e5f", toSource: .aurralOnly, aurralAccount: "aa11bb22cc33",
                             startedAt: Date(timeIntervalSince1970: 1_000_000))
    }

    @Test func journal_roundTripsAndStaysOutOfBackups() throws {
        let file = LibrarySwitchJournalFile(root: root)
        #expect(file.load() == .none)
        try file.save(journal)
        #expect(file.url.path.hasSuffix("Magpie/library-switch.json"))
        #expect(file.load() == .journal(journal))
        #expect(try file.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let text = try String(contentsOf: file.url, encoding: .utf8)
        #expect(!text.contains("http") && !text.contains("jordan"), "no address or name")
        try file.clear()
        try file.clear()   // already gone counts as done
        #expect(file.load() == .none)
    }

    @Test(arguments: [#"{"version":1}"#, "not json", #"{"version":2,"fromScope":"0a1b","toSource":"aurralOnly","aurralAccount":"x","startedAt":0}"#,
                      #"{"version":1,"fromScope":"../Audio","toSource":"aurralOnly","aurralAccount":"x","startedAt":0,"signsOutOfAurral":false}"#])
    func journal_damagedDeletesNothing(_ body: String) throws {
        let file = LibrarySwitchJournalFile(root: root)
        try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(body.utf8).write(to: file.url)
        #expect(file.load() == .none, "when in doubt, nothing is deleted")
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }
}
