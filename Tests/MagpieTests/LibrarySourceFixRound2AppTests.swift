import AurralKit
import CarPlayUI
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 29 E1 fix round 2 (re-review m1–m3): an account switch whose sign-in never landed deletes nothing; the car is
/// locked only while a switch really waits for unlock; a busy spell that isn't over re-arms its wake.
@MainActor @Suite(.serialized) final class LibrarySourceFixRound2AppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }
    var fm: FileManager { .default }

    func addSam() {
        f.aurral.addUser(id: 2, username: "sam", password: "sam-test-password")
        f.library.setUsers([.init(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword, admin: true),
                            .init(username: "sam", password: "sam-test-password", admin: false)])
    }

    // MARK: - m1

    /// Killed between the account switch's journal save and the new sign-in: the next launch deletes nothing, clears the
    /// journal and opens the old account's library as saved.
    @Test func accountSwitch_killedBeforeSignInDeletesNothing() async throws {
        addSam()
        let model = try await f.aurralOnly()
        let folder = try await f.downloadOne(model, id: "song:1")
        let old = model.navidromeScope
        model.librarySource.afterStep = { if $0 == .accountJournalSaved { throw LibrarySwitchStopped() } }
        #expect(try await model.switchAurralAccount(base: f.aurral.base, username: "sam", password: "sam-test-password") == .stopped)
        guard case .journal(let journal) = model.librarySource.journal.load() else {
            Issue.record("the kill left the journal")
            return
        }
        #expect(journal.isAccountSwitch == true)
        let next = await f.relaunch()
        defer { next.signOut() }
        #expect(fm.fileExists(atPath: folder.path), "the sign-in never landed: nothing deleted")
        #expect(next.librarySource.journal.load() == .none && !next.librarySource.finishingSwitch)
        #expect(next.isAurralOnly && next.navidromeScope == old && next.session?.username == StubAurral.defaultUsername)
    }

    /// The same, when the journal can't be removed: still nothing deleted, and the library opens as saved.
    @Test func accountSwitch_unlandedJournalClearFailsDeletesNothing() async throws {
        addSam()
        let model = try await f.aurralOnly()
        let folder = try await f.downloadOne(model, id: "song:1")
        let store = TestJournalStore()
        let old = try #require(model.navidromeScope)
        var journal = LibrarySwitchJournal(fromScope: old, toSource: .aurralOnly,
                                           aurralAccount: AppModel.aurralAccountKey(
                                               AurralConnection(base: f.aurral.base, username: "sam", password: nil, login: nil)),
                                           startedAt: .now)
        journal.isAccountSwitch = true
        store.put(journal)
        store.failClears(true)
        let next = f.makeModel()
        next.librarySource.journal = store
        next.resumeSavedSession()
        await next.librarySource.resuming?.value
        defer { next.signOut() }
        #expect(fm.fileExists(atPath: folder.path))
        #expect(next.isAurralOnly && next.navidromeScope == old && !next.librarySource.switchFailed)
        model.signOut()
    }

    /// A library switch (not an account switch) is never abandoned this way: its journal finishes.
    @Test func librarySwitch_journalStillFinishes() async throws {
        let model = try await f.navidromeWithAurral()
        let folder = try await f.downloadOne(model, id: "s1")
        model.librarySource.afterStep = { if $0 == .journalSaved { throw LibrarySwitchStopped() } }
        #expect(await model.switchLibrary(to: .aurralOnly) == .stopped)
        let next = await f.relaunch()
        defer { next.signOut() }
        #expect(!fm.fileExists(atPath: folder.path) && next.isAurralOnly)
    }

    // MARK: - m2

    @Test func car_lockedOnlyWhileWaitingForUnlock() async throws {
        // A journal that can't be read yet, with the phone locked: waiting for unlock, the car locked.
        let journal = LibrarySwitchJournal(fromScope: "0a1b2c", toSource: .aurralOnly, aurralAccount: "x", startedAt: .now)
        let locked = TestJournalStore()
        locked.put(journal)
        locked.setNotReady(true)
        let launch = f.makeModel()
        launch.librarySource.journal = locked
        var available = false
        launch.librarySource.protectedDataAvailable = { available }
        launch.resumeSavedSession()
        #expect(launch.librarySource.waitingForUnlock)
        #expect(CarPlaySceneDelegate.availability(launch) == .locked)
        // Unlocked: the run starts, the flag goes, and the car says the library is changing even if the data check lags.
        locked.setNotReady(false)
        var seen: CarPlayAvailability?
        launch.librarySource.afterStep = { step in
            if step == .stopped { seen = CarPlaySceneDelegate.availability(launch) }
        }
        available = false   // the snapshot still says unavailable: only the flag may say locked
        launch.protectedDataBecameAvailable()
        await launch.librarySource.resuming?.value
        #expect(!launch.librarySource.waitingForUnlock)
        #expect(seen == .switching)
        launch.signOut()
    }

    // MARK: - m3

    @Test func busy_wakeReArmsWithTimeLeft() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var clock = Date(timeIntervalSince1970: 3_000_000)
        model.librarySource.now = { clock }
        model.librarySource.busyWakes = false
        model.noteLibraryBusy(seconds: 30)
        #expect(model.librarySource.busyWakeSeconds == 30)
        clock = clock.addingTimeInterval(10)   // woken early (a clock that ran slow)
        model.libraryBusyEnded()
        #expect(model.isLibraryBusy, "still busy")
        #expect(model.librarySource.busyWakeSeconds == 20, "the wake is set again for the time left")
        clock = clock.addingTimeInterval(20)
        model.libraryBusyEnded()
        #expect(!model.isLibraryBusy && model.librarySource.busyUntil == nil)
    }
}
