import AurralKit
import CarPlayUI
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

/// Round 29 E1 fix round 1 (task review I1–I7, M3–M13; design H1–H7): the behaviours the reviews found missing.
@MainActor @Suite(.serialized) final class LibrarySourceFixRound1AppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }
    var fm: FileManager { .default }

    func refuseLibraryPassword() {
        f.library.setUsers([.init(username: StubAurral.defaultUsername, password: "changed-elsewhere", admin: true)])
    }

    func acceptLibraryPassword() {
        f.library.setUsers([.init(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword, admin: true)])
    }

    // MARK: - I1: Sign In Again rebuilds the library

    @Test func aurralRefused_signInAgainRebuilds() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        refuseLibraryPassword()
        await #expect(throws: (any Error).self) { _ = try await model.request { try await $0.extensions() } }
        #expect(model.libraryBlock == .signedOut)
        acceptLibraryPassword()   // signing in to Aurral again saves its library password (plan §2.2)
        _ = try await model.connectAurral(base: f.aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        #expect(await eventually { model.libraryBlock == nil && model.boxedClient != nil }, "Sign In Again rebuilds the library")
        _ = await model.reconnect(rebuildAlways: false)
        _ = try await model.request { try await $0.extensions() }
    }

    // MARK: - M7: a reconnect's refused login marks the library refused

    @Test func reconnectRefused_marksLibraryRefused() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        refuseLibraryPassword()
        _ = await model.reconnect(rebuildAlways: true)
        #expect(model.libraryBlock == .signedOut, "no more credentials sent per request")
        let asked = f.library.requests.count
        await #expect(throws: (any Error).self) { _ = try await model.request { try await $0.extensions() } }
        #expect(f.library.requests.count == asked)
    }

    // MARK: - I2: a half-written journal is removed

    @Test func switch_journalHalfSaveLeavesNothing() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        let store = TestJournalStore()
        store.writeThenFail(true)
        model.librarySource.journal = store
        #expect(await model.switchLibrary(to: .aurralOnly) == .couldNotSave)
        #expect(store.saved == nil && store.load() == .none, "nothing was changed, the journal included")
        #expect(model.librarySourceInUse == .navidrome)
    }

    // MARK: - I3: no stale choice

    /// The reviewer's scenario: Aurral only from the first run → sign out of everything → Navidrome, then Aurral from
    /// Settings: the next launch is Navidrome (with Aurral), not the old Aurral-only choice.
    @Test func savedChoice_goesAtSignOut() async throws {
        let model = try await f.aurralOnly()
        let key = AppModel.librarySourceKeyPrefix + AppModel.aurralAccountKey(try #require(model.discover.connection))
        #expect(f.defaults.string(forKey: key) == "aurralOnly")
        model.signOut()
        #expect(f.defaults.string(forKey: key) == nil)
        let again = try await f.navidromeWithAurral()
        let next = await f.relaunch()
        #expect(next.librarySourceInUse == .navidrome)
        next.signOut()
        again.signOut()
    }

    @Test func savedChoice_goesWhenAurralConnectsInNavidromeMode() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        let key = AppModel.librarySourceKeyPrefix + AppModel.aurralAccountKey(try #require(model.discover.connection))
        f.defaults.set("aurralOnly", forKey: key)   // left by an earlier run
        _ = try await model.connectAurral(base: f.aurral.base, username: StubAurral.defaultUsername,
                                          password: StubAurral.defaultPassword)
        #expect(await eventually { self.f.defaults.string(forKey: key) == nil })
        let next = await f.relaunch()
        #expect(next.librarySourceInUse == .navidrome)
    }

    @Test func firstRun_choiceSavedOnlyAfterConnect() async throws {
        refuseLibraryPassword()
        let model = f.makeModel()
        await #expect(throws: (any Error).self) {
            try await model.signInWithAurral(base: self.f.aurral.base, username: StubAurral.defaultUsername,
                                             password: StubAurral.defaultPassword)
        }
        let keys = f.defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(AppModel.librarySourceKeyPrefix) }
        #expect(keys.isEmpty, "\(keys)")
    }

    // MARK: - I4: busy fetchers wait

    @Test func busy_fetchersWait() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var clock = Date(timeIntervalSince1970: 2_000_000)
        model.librarySource.now = { clock }
        model.librarySource.busyWakes = false
        f.fetcher.failWith(AudioFetchBusy(retryAfter: 30))
        model.download([Song(id: "song:1", title: "Lullaby", artist: "Low", album: "Things", duration: 200)], reason: .song)
        #expect(await eventually { model.isLibraryBusy })
        let calls = f.fetcher.urls.count
        model.download([Song(id: "song:2", title: "Sunday", artist: "Low", album: "Things", duration: 200)], reason: .song)
        model.downloads?.pump()
        #expect(f.fetcher.urls.count == calls, "nothing starts while busy")
        #expect(model.downloads?.failed.isEmpty == true, "a busy answer is never \"Couldn't download\"")
        f.fetcher.failWith(nil)
        clock = clock.addingTimeInterval(31)
        model.libraryBusyEnded()
        await model.downloads?.settled()
        #expect(model.downloads?.localFiles["song:1"] != nil && model.downloads?.localFiles["song:2"] != nil)
    }

    // MARK: - I5: the page lines

    @Test func pages_signedOutAndBusyLines() async throws {
        #expect(BrowseErrorCopy.message(for: LibraryBlocked(block: .signedOut))
                == "You\u{2019}ve been signed out. Sign in again to play your library.")
        #expect(BrowseErrorCopy.offersSignInAgain(LibraryBlocked(block: .signedOut)))
        #expect(!BrowseErrorCopy.offersSignInAgain(URLError(.timedOut)))
        #expect(BrowseErrorCopy.message(for: NavidromeError.busy(retryAfter: 30)) == LibrarySourceCopy.busy)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        refuseLibraryPassword()
        await #expect(throws: LibraryBlocked(block: .signedOut)) { _ = try await model.request { try await $0.extensions() } }
        await #expect(throws: LibraryBlocked(block: .signedOut)) { _ = try await model.request { try await $0.extensions() } }
    }

    // MARK: - I7: another Aurral account is a switch

    @Test func otherAurralAccount_isASwitch() async throws {
        f.aurral.addUser(id: 2, username: "sam", password: "sam-test-password")
        f.library.setUsers([.init(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword, admin: true),
                            .init(username: "sam", password: "sam-test-password", admin: false)])
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let folder = try await f.downloadOne(model, id: "song:1")
        let old = model.navidromeScope
        #expect(model.isAurralAccountChange(base: f.aurral.base, username: "sam"))
        #expect(!model.isAurralAccountChange(base: f.aurral.base, username: StubAurral.defaultUsername.uppercased()))
        // Cancel is the warning's: nothing is called, nothing changes.
        #expect(model.discover.connection?.username == StubAurral.defaultUsername && fm.fileExists(atPath: folder.path))
        let outcome = try await model.switchAurralAccount(base: f.aurral.base, username: "sam", password: "sam-test-password")
        #expect(outcome == .switched)
        _ = await model.reconnect(rebuildAlways: false)
        #expect(model.isAurralOnly && model.session?.username == "sam" && model.navidromeScope != old)
        #expect(!fm.fileExists(atPath: folder.path), "the old account's downloads went after the warning")
        #expect(model.librarySource.journal.load() == .none)
    }

    @Test func otherAurralAccount_wrongPasswordChangesNothing() async throws {
        f.aurral.addUser(id: 2, username: "sam", password: "sam-test-password")
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let folder = try await f.downloadOne(model, id: "song:1")
        await #expect(throws: (any Error).self) {
            _ = try await model.switchAurralAccount(base: self.f.aurral.base, username: "sam", password: "nope")
        }
        #expect(model.discover.connection?.username == StubAurral.defaultUsername && model.isAurralOnly)
        #expect(fm.fileExists(atPath: folder.path) && model.librarySource.journal.load() == .none)
    }

    // MARK: - M3, M13: scoped erases; the target library untouched

    @Test func switch_erasesOnlyTheOldScope() async throws {
        let model = try await f.navidromeWithAurral()
        let old = try #require(model.navidromeScope)
        let connection = try #require(model.discover.connection)
        let target = AppModel.libraryScope(base: connection.base, username: connection.username, source: .aurralOnly)
        let targetFile = f.tmp.appending(path: "Magpie/Audio/\(target)/kept.flac")
        let otherHome = f.tmp.appending(path: "Magpie/Home/otherscope.json")
        let oldHome = f.tmp.appending(path: "Magpie/Home/\(old).json")
        let otherDiscover = f.tmp.appending(path: "Magpie/Discover/otherscope-lists.json")
        let otherIndex = f.tmp.appending(path: "Magpie/MatchIndex/ffffffffffffffffffffffffffffffff.json")
        for url in [targetFile, otherHome, oldHome, otherDiscover, otherIndex] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        #expect(fm.fileExists(atPath: targetFile.path), "the library switched to keeps its own files")
        #expect(fm.fileExists(atPath: otherHome.path) && fm.fileExists(atPath: otherIndex.path), "only the old scope's go")
        // Recorded in D379: Discover's saved lists can't be removed for one scope alone (its store's background pass
        // stops only through `forget`, which removes them all); only one Aurral account's lists exist at a time.
        #expect(!fm.fileExists(atPath: otherDiscover.path))
        #expect(!fm.fileExists(atPath: oldHome.path))
        model.signOut()
    }

    // MARK: - H1: a failed step offers Try Again

    @Test func switch_failedStepOffersTryAgain() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        _ = try await f.downloadOne(model, id: "s1")
        let audio = f.tmp.appending(path: "Magpie/Audio")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: audio.path)   // the erase can't remove the folder
        let outcome = await model.switchLibrary(to: .aurralOnly)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: audio.path)
        #expect(outcome == .failed)
        #expect(model.librarySource.switchFailed && model.session == nil)
        #expect(LibrarySwitchCopy.failed == "Couldn\u{2019}t finish changing your library.")
        await model.retryLibrarySwitch()
        _ = await model.reconnect(rebuildAlways: false)
        #expect(!model.librarySource.switchFailed && model.isAurralOnly)
        #expect(model.librarySource.journal.load() == .none)
    }

    @Test func switch_unreadableJournalWithDataAvailableIsAFailure() async throws {
        let locked = TestJournalStore()
        locked.put(LibrarySwitchJournal(fromScope: "0a1b2c", toSource: .aurralOnly, aurralAccount: "x", startedAt: .now))
        locked.setNotReady(true)
        let model = f.makeModel()
        model.librarySource.journal = locked
        model.librarySource.protectedDataAvailable = { true }
        model.resumeSavedSession()
        #expect(model.librarySource.switchFailed, "readable data and an unreadable journal: not 'waiting for unlock'")
        let waiting = f.makeModel()
        waiting.librarySource.journal = locked
        waiting.librarySource.protectedDataAvailable = { false }
        waiting.resumeSavedSession()
        #expect(!waiting.librarySource.switchFailed && waiting.librarySource.finishingSwitch)
    }

    // MARK: - H2: the car while switching

    @Test func car_switchingAndLocked() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        var seen: CarPlayAvailability?
        model.librarySource.afterStep = { step in
            if step == .stopped { seen = CarPlaySceneDelegate.availability(model) }
        }
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        #expect(seen == .switching)
        #expect(CarPlayRows.state(.switching).first?.rows.first?.title == "Changing where your library plays from")
        let locked = TestJournalStore()
        locked.setNotReady(true)
        let launch = f.makeModel()
        launch.librarySource.journal = locked
        launch.librarySource.protectedDataAvailable = { false }
        launch.resumeSavedSession()
        #expect(CarPlaySceneDelegate.availability(launch) == .locked, "never \"Not set up\" while a switch waits for unlock")
    }

    // MARK: - H3: signing out of Aurral as a switch

    @Test func signOutSwitch_outcomeShown() async throws {
        let model = try await f.aurralOnlyBesideNavidrome()
        defer { model.signOut() }
        let failing = TestJournalStore()
        failing.failSaves(true)
        model.librarySource.journal = failing
        #expect(await model.signOutOfAurral() == .couldNotSave)
        #expect(model.discover.connection != nil && model.isAurralOnly, "nothing changed")
        let preview = LibrarySwitchPreview(songs: 2, albums: 0, playlists: 0, flows: 0, bytes: 2_000)
        #expect(LibrarySwitchCopy.signOutTitle == "Sign out of Aurral?")
        #expect(LibrarySwitchCopy.signOutMessage(preview).hasPrefix("Your library will play from Navidrome. This deletes"))
        #expect(LibrarySwitchCopy.signOutConfirm(preview) == "Delete and Sign Out")
        #expect(LibrarySwitchCopy.signOutConfirm(LibrarySwitchPreview()) == "Sign Out")
        #expect(LibrarySwitchCopy.signOutEverythingMessage
                == "Your library goes from this phone, with its downloads. Magpie will ask where your music is.")
    }

    // MARK: - H4: the warning's words

    @Test func switch_warningCopyRuling() {
        let preview = LibrarySwitchPreview(songs: 12, albums: 1, playlists: 0, flows: 2, bytes: 48_200_000)
        let size = ByteCountFormatter.string(fromByteCount: 48_200_000, countStyle: .file)
        #expect(LibrarySwitchCopy.message(from: .navidrome, preview)
                == "This deletes the music downloaded from Navidrome on this phone: 12 songs, including 1 album and 2 flows, \(size). It can\u{2019}t be undone. Your music on Navidrome isn\u{2019}t touched; you can download it again later. What\u{2019}s playing stops.")
        var busy = LibrarySwitchPreview(songs: 1, albums: 0, playlists: 0, flows: 0, bytes: 1_000)
        busy.inProgress = 2
        let message = LibrarySwitchCopy.message(from: .aurralOnly, busy)
        #expect(message.contains("on this phone: 1 song, ") && message.contains("Your music on Aurral isn\u{2019}t touched"))
        #expect(message.hasSuffix("What\u{2019}s playing stops. Downloads in progress stop."))
        var nothing = LibrarySwitchPreview()
        #expect(LibrarySwitchCopy.message(from: .navidrome, nothing) == "What\u{2019}s playing stops.")
        nothing.inProgress = 1
        #expect(LibrarySwitchCopy.message(from: .navidrome, nothing) == "What\u{2019}s playing stops. Downloads in progress stop.")
    }

    // MARK: - H7, M1: what the switch says

    @Test func switch_saysWhereTheLibraryPlaysFrom() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        var kind: LibrarySwitchKind?
        model.librarySource.afterStep = { if $0 == .stopped { kind = model.librarySource.finishingKind } }
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        #expect(kind == .changing)
        #expect(LibrarySwitchCopy.finishingText(.changing) == "Changing where your library plays from\u{2026}")
        #expect(LibrarySwitchCopy.finishingText(.resuming) == "Finishing the switch\u{2026}")
        #expect(model.libraryEdits.notice?.text == "Your library now plays from Aurral.")
    }
}

/// Round 29 E1 fix round 1 (task I6, plan §7.2): the Aurral-only matrix, E1's cells. Setups × states, each cell asserting
/// the choice rows, Aurral's sign-out kind, what the offline gate lets out, and that Navidrome hears nothing.
/// E2–E4 add their checks to `AurralOnlyMatrix.checks` (one closure each); every cell runs every check.
@MainActor enum AurralOnlyMatrix {
    struct Cell: CustomStringConvertible {
        var navidrome: Bool
        var lidarr: Bool
        var state: OfflineState
        var description: String { "navidrome=\(navidrome) lidarr=\(lidarr) \(state)" }
    }

    typealias Check = @MainActor (AppModel, AurralOnlyFixture, Cell) async throws -> Void

    static var checks: [(name: String, check: Check)] {
        e1Checks + e4Checks   // Round 29 E4 (plan §7.2): getting music (AurralRequestsAppTests.swift)
    }

    static var e1Checks: [(name: String, check: Check)] {
        [("choice rows", { model, _, cell in
            let choice = try #require(model.libraryChoice, "\(cell)")
            #expect(choice.current == .aurralOnly && choice.aurralOnly == .selectable, "\(cell)")
            #expect(choice.navidrome == (cell.navidrome ? .selectable : .needsNavidromeAccount), "\(cell)")
         }),
         ("sign-out kind", { model, _, cell in
            #expect(model.aurralSignOutKind == (cell.navidrome ? .switchesToNavidrome : .signsOutOfEverything), "\(cell)")
         }),
         ("gate egress", { model, f, cell in
            let aurralPing = URLRequest(url: f.aurral.base.appending(path: "rest/ping"))
            let navidromePing = URLRequest(url: AurralOnlyFixture.home.appending(path: "rest/ping"))
            switch cell.state {
            case .manual:
                #expect(!model.offlineGate.admit(aurralPing, role: .probe), "\(cell)")
            case .automatic:
                #expect(model.offlineGate.admit(aurralPing, role: .probe), "\(cell)")
                #expect(!model.offlineGate.admit(navidromePing, role: .probe), "\(cell): only the library's ping")
            default:
                #expect(model.offlineGate.mode == .open, "\(cell)")
            }
         }),
         ("Navidrome silence", { model, f, cell in
            let before = f.navidromeAsked
            _ = try? await model.request { try await $0.extensions() }
            await model.checkReachability()
            #expect(f.navidromeAsked == before, "\(cell)")
            #expect((model.mirrorNavidromeClient != nil) == cell.navidrome, "\(cell): only the mirror's client")
         }),
         ("favourite mirror", favouriteMirrorCheck)]   // Round 29 E3 (D389): FavouriteMirrorAppTests.swift
    }

    static func setUp(_ f: AurralOnlyFixture, _ cell: Cell) async throws -> AppModel {
        if cell.lidarr { try f.lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")) }
        let model = cell.navidrome ? try await f.aurralOnlyBesideNavidrome() : try await f.aurralOnly()
        switch cell.state {
        case .manual: model.setOfflineMode(on: true)
        case .automatic:
            model.updatePreferences { $0.downloads.offlineMode = .automatic }
            model.serverReachable = false
        default: break
        }
        return model
    }
}

@MainActor @Suite(.serialized) final class AurralOnlyMatrixAppTests {
    nonisolated static let cells: [AurralOnlyMatrix.Cell] = [false, true].flatMap { navidrome in
        [false, true].flatMap { lidarr in
            [OfflineState.online, .automatic, .manual].map { AurralOnlyMatrix.Cell(navidrome: navidrome, lidarr: lidarr, state: $0) }
        }
    }

    @Test(arguments: cells) func matrix_aurralOnly(_ cell: AurralOnlyMatrix.Cell) async throws {
        let f = AurralOnlyFixture()
        defer { f.clean() }
        let model = try await AurralOnlyMatrix.setUp(f, cell)
        defer { model.setOfflineMode(on: false); model.signOut() }
        // Round 29 E2 (plan §7.2; fix round 1, M7): first, while the cell is in the state its set-up made (E1's checks
        // run a reconnect check, which answers).
        for (_, check) in AurralModeMatrix.checks { try await check(model, f, cell) }
        for (_, check) in AurralOnlyMatrix.checks { try await check(model, f, cell) }
    }

    /// The round's four setups (Navidrome alone; + Lidarr; + Aurral; all): no Aurral-only state anywhere, the choice
    /// only with Aurral, Aurral's sign-out as before.
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func fourSetups_libraryChoice(_ lidarr: Bool, _ aurral: Bool) async throws {
        let f = AurralOnlyFixture()
        defer { f.clean() }
        if lidarr { try f.lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")) }
        let model = f.makeModel()
        try await model.signIn(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        defer { model.signOut() }
        if aurral {
            _ = try await model.connectAurral(base: f.aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
        }
        #expect(!model.isAurralOnly && model.aurralSignOutKind == .aurralOnly)
        #expect((model.libraryChoice != nil) == aurral)
        #expect(model.libraryChoice.map { $0.current == .navidrome && $0.navidrome == .selectable } ?? true)
        #expect(f.library.requests.isEmpty, "no Aurral library call outside Aurral only")
    }
}

extension AurralOnlyMatrix.Cell: Sendable {}
