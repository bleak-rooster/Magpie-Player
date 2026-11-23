import AurralKit
import Foundation
import MagpieCore
import MatchIndex
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

/// Round 29 E1 (owner, 2026-11-23, Q3 "Delete them on a switch but give a warning for this."; D379, D378, D380): what
/// a switch deletes, the warning's words, its order and journal, and the sign-outs that are (or aren't) switches.
@MainActor @Suite(.serialized) final class LibrarySwitchDeletionAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    var fm: FileManager { .default }

    /// Files a scope keeps beside its downloads, outside `Audio/<scope>/`: pictures, Discover's and Home's saved lists,
    /// the match index.
    func plantKept(scope: String) throws -> [URL] {
        let artwork = f.tmp.appending(path: "Magpie/Artwork/\(scope)/cover.jpg")
        let discover = f.tmp.appending(path: "Magpie/Discover/\(scope)-lists.json")
        let home = f.tmp.appending(path: "Magpie/Home/\(scope).json")
        // Fix round 1 (task M3): the old library's own snapshot (the switch deletes only it).
        let index = MatchIndexStore.snapshotURL(server: AurralOnlyFixture.home.absoluteString, user: "jordan", in: f.tmp)
        for url in [artwork, discover, home, index] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        return [artwork, discover, home, index]
    }

    // MARK: - The warning

    /// Fix round 1: the words follow the controller's ruling on design H4 (`switch_warningCopyRuling`).
    @Test func switch_warningNamesCountsAndSize() {
        let preview = LibrarySwitchPreview(songs: 12, albums: 1, playlists: 0, flows: 2, bytes: 48_200_000)
        #expect(LibrarySwitchCopy.title(to: .aurralOnly) == "Play your library from Aurral only?")
        #expect(LibrarySwitchCopy.title(to: .navidrome) == "Play your library from Navidrome?")
        let one = LibrarySwitchPreview(songs: 1, albums: 0, playlists: 1, flows: 0, bytes: 1_000)
        #expect(LibrarySwitchCopy.message(from: .aurralOnly, one).hasPrefix(
            "This deletes the music downloaded from Aurral on this phone: 1 song, including 1 playlist, "))
        #expect(LibrarySwitchCopy.confirm(preview) == "Delete and Switch")
    }

    /// The counts come from the downloads store as it is when the warning opens.
    @Test func switch_previewReadsTheStore() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        _ = try await f.downloadOne(model, id: "s1")
        let preview = await model.librarySwitchPreview()
        #expect(preview.songs == 1 && preview.albums == 1 && preview.playlists == 0 && preview.flows == 0)
        #expect(preview.bytes > 0)
        let entries: [AudioEntry] = []
        let playlists = [DownloadedPlaylist(id: "p1", name: "Road", coverArtId: nil, songIds: [], savedAt: .now, kind: .playlist),
                         DownloadedPlaylist(id: "f1", name: "Chill", coverArtId: nil, songIds: [], savedAt: .now, kind: .flow)]
        let read = LibrarySwitchPreview.read(entries: entries, playlists: playlists)
        #expect(read.playlists == 1 && read.flows == 1)
    }

    @Test func switch_noDownloadsPlainConfirm() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        let preview = await model.librarySwitchPreview()
        #expect(preview.isEmpty)
        #expect(LibrarySwitchCopy.message(from: .navidrome, preview) == "What\u{2019}s playing stops.")
        #expect(LibrarySwitchCopy.confirm(preview) == "Switch")
    }

    /// Cancel is the warning's own button: opening the warning (reading its counts) changes and sends nothing.
    @Test func switch_cancelKeepsEverything() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        let folder = try await f.downloadOne(model, id: "s1")
        let asked = f.navidromeAsked, aurralAsked = f.aurral.requests.count + f.library.requests.count
        _ = await model.librarySwitchPreview()
        #expect(f.navidromeAsked == asked && f.aurral.requests.count + f.library.requests.count == aurralAsked)
        #expect(model.librarySourceInUse == .navidrome && fm.fileExists(atPath: folder.path))
        #expect(model.librarySource.journal.load() == .none)
    }

    // MARK: - The order

    @Test func switch_deletesRecordsCoversLyricsDiscoverHomeMatchIndex() async throws {
        let model = try await f.navidromeWithAurral()
        let old = try #require(model.navidromeScope)
        let folder = try await f.downloadOne(model, id: "s1")
        let audio = f.tmp.appending(path: "Magpie/Audio/\(old)")
        for name in ["records.json", "covers/a.jpg", "lyrics/b.json"] {
            let url = audio.appending(path: name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        let kept = try plantKept(scope: old)
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        #expect(!fm.fileExists(atPath: folder.path) && !fm.fileExists(atPath: audio.path))
        for url in kept { #expect(await eventually { !self.fm.fileExists(atPath: url.path) }, "\(url.lastPathComponent)") }
        #expect(model.isAurralOnly && model.navidromeScope != old)
        #expect(model.librarySource.journal.load() == .none, "the journal goes last")
        #expect(model.librarySource.navidromeBeside != nil && model.sessionStore.load().saved != nil,
                "sign-ins are untouched")
        #expect(model.discover.connection != nil)
        model.signOut()
    }

    @Test func switch_journalSavedBeforeDeleting() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        let folder = try await f.downloadOne(model, id: "s1")
        var seen: [LibrarySwitchStep: (journal: Bool, audio: Bool)] = [:]
        model.librarySource.afterStep = { [f] step in
            if case .journal = LibrarySwitchJournalFile(root: f.tmp).load() { seen[step] = (true, false) } else { seen[step] = (false, false) }
            seen[step]?.audio = FileManager.default.fileExists(atPath: folder.path)
        }
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        #expect(seen[.journalSaved]?.journal == true && seen[.journalSaved]?.audio == true, "saved before anything goes")
        #expect(seen[.audioDeleted]?.journal == true && seen[.audioDeleted]?.audio == false)
        #expect(seen[.journalCleared]?.journal == false)
        #expect(LibrarySwitchStep.allCases.filter { $0 != .accountJournalSaved }.allSatisfy { seen[$0] != nil },
                "every step of a library switch, in one run (an account switch adds its own)")
    }

    @Test func switch_journalSaveFailsNothingChanges() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        let folder = try await f.downloadOne(model, id: "s1")
        let failing = TestJournalStore()
        failing.failSaves(true)
        model.librarySource.journal = failing
        let scope = model.navidromeScope
        #expect(await model.switchLibrary(to: .aurralOnly) == .couldNotSave)
        #expect(LibrarySwitchCopy.couldNotSave == "Couldn\u{2019}t switch. Nothing was changed.")
        #expect(model.librarySourceInUse == .navidrome && model.navidromeScope == scope && model.downloads != nil)
        #expect(fm.fileExists(atPath: folder.path) && model.savedLibrarySource == nil)
    }

    /// Nothing is sent to any server by the deletion (between the journal's save and the new source).
    @Test func switch_sendsNothing() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        _ = try await f.downloadOne(model, id: "s1")
        var counts: [LibrarySwitchStep: Int] = [:]
        model.librarySource.afterStep = { [f] step in
            counts[step] = f.navidromeAsked + f.aurral.requests.count + f.library.requests.count
        }
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        let first = try #require(counts[.journalSaved])
        #expect(counts[.stopped] == first && counts[.audioDeleted] == first && counts[.deleted] == first
                && counts[.sourceSaved] == first)
    }

    // MARK: - Killed midway

    func killed(at step: LibrarySwitchStep) async throws -> (folder: URL, old: String) {
        let model = try await f.navidromeWithAurral()
        let folder = try await f.downloadOne(model, id: "s1")
        let old = try #require(model.navidromeScope)
        model.librarySource.afterStep = { if $0 == step { throw LibrarySwitchStopped() } }
        #expect(await model.switchLibrary(to: .aurralOnly) == .stopped)
        return (folder, old)
    }

    @Test func switch_killedAfterJournalResumes() async throws {
        let (folder, old) = try await killed(at: .journalSaved)
        #expect(fm.fileExists(atPath: folder.path), "killed before anything was deleted")
        let model = await f.relaunch()
        defer { model.signOut() }
        #expect(!fm.fileExists(atPath: folder.path))
        #expect(model.isAurralOnly && model.navidromeScope != old)
        #expect(model.librarySource.journal.load() == .none && !model.librarySource.finishingSwitch)
    }

    @Test func switch_killedMidDeleteResumes() async throws {
        let (folder, old) = try await killed(at: .audioDeleted)
        let home = f.tmp.appending(path: "Magpie/Home/\(old).json")
        try fm.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: home)
        let model = await f.relaunch()
        defer { model.signOut() }
        #expect(!fm.fileExists(atPath: folder.path) && !fm.fileExists(atPath: home.path), "the rest of (d), and (d) again")
        #expect(model.isAurralOnly && model.librarySource.journal.load() == .none)
    }

    @Test func switch_killedAfterSourceSavedClearsJournal() async throws {
        _ = try await killed(at: .sourceSaved)
        let model = await f.relaunch()
        defer { model.signOut() }
        #expect(model.isAurralOnly && model.librarySource.journal.load() == .none)
        #expect(model.librarySource.navidromeBeside != nil)
    }

    /// Before first unlock the journal can't be read: "Finishing the switch…", nothing of the old library, nothing sent;
    /// once unlocked the switch finishes.
    @Test func switch_beforeUnlockWaits() async throws {
        let (folder, _) = try await killed(at: .journalSaved)
        let journal = try #require({ if case .journal(let j) = LibrarySwitchJournalFile(root: f.tmp).load() { j } else { nil } }())
        let locked = TestJournalStore()
        locked.put(journal)
        locked.setNotReady(true)
        let model = f.makeModel()
        model.librarySource.journal = locked
        let asked = f.navidromeAsked + f.aurral.requests.count + f.library.requests.count
        model.resumeSavedSession()
        #expect(model.session == nil && model.librarySource.finishingSwitch && !model.isWaitingForUnlock)
        #expect(LibrarySwitchCopy.finishing == "Finishing the switch\u{2026}")
        #expect(fm.fileExists(atPath: folder.path), "nothing deleted before unlock either")
        #expect(f.navidromeAsked + f.aurral.requests.count + f.library.requests.count == asked)
        locked.setNotReady(false)
        model.protectedDataBecameAvailable()
        await model.librarySource.resuming?.value
        _ = await model.reconnect(rebuildAlways: false)
        #expect(model.isAurralOnly && !fm.fileExists(atPath: folder.path) && locked.saved == nil)
        model.signOut()
    }

    /// While a journal is being finished at launch nothing of the old library is open: no session, no downloads.
    @Test func switch_neverShowsOldLibrary() async throws {
        _ = try await killed(at: .stopped)
        let model = f.makeModel()
        model.resumeSavedSession()
        #expect(model.session == nil && model.downloads == nil && model.librarySource.finishingSwitch)
        await model.librarySource.resuming?.value
        #expect(model.isAurralOnly)
        model.signOut()
    }

    // MARK: - Sign-outs (D378)

    @Test func aurralSignOut_withNavidromeIsASwitch() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        let folder = try await f.downloadOne(model, id: "song:1")
        #expect(model.aurralSignOutKind == .switchesToNavidrome)
        await model.signOutOfAurral()
        _ = await model.reconnect(rebuildAlways: false)
        #expect(model.librarySourceInUse == .navidrome && model.session != nil)
        #expect(model.discover.connection == nil, "signed out of Aurral")
        #expect(!fm.fileExists(atPath: folder.path), "Aurral's downloads went with the switch")
        #expect(model.librarySource.journal.load() == .none)
        model.signOut()
    }

    @Test func aurralSignOut_withoutNavidromeSignsOutAll() async throws {
        let model = try await f.aurralOnly()
        let folder = try await f.downloadOne(model, id: "song:1")
        #expect(model.aurralSignOutKind == .signsOutOfEverything)
        await model.signOutOfAurral()
        #expect(model.session == nil && model.discover.connection == nil)
        #expect(await eventually { !self.fm.fileExists(atPath: folder.path) }, "as at any sign-out")
    }

    @Test func navidromeSignOut_inAurralOnlyKeepsLibrary() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        defer { model.signOut() }
        let folder = try await f.downloadOne(model, id: "song:1")
        #expect(model.mirrorNavidromeClient != nil)
        model.signOutOfNavidrome()
        #expect(model.isAurralOnly && model.librarySource.navidromeBeside == nil && model.sessionStore.load().saved == nil)
        #expect(model.mirrorNavidromeClient == nil, "the mirror stops")
        #expect(fm.fileExists(atPath: folder.path) && model.discover.connection != nil)
    }

    /// D380: after the switch, browsing sends nothing to Navidrome; only E3's mirror may (its client exists).
    @Test func aurralOnly_onlyMirrorReachesNavidrome() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        defer { model.signOut() }
        let asked = f.navidromeAsked
        _ = try? await model.request { try await $0.extensions() }
        _ = try? await model.request { try await $0.album(id: "album:al1") }
        await model.checkReachability()
        #expect(f.navidromeAsked == asked, "the library is Aurral's")
        #expect(f.library.methods.contains("getAlbum"))
        #expect(model.mirrorNavidromeClient != nil)
    }
}
