import AurralKit
import CarPlayUI
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

/// Round 29 crash hunt (R29X2) on E1: an Aurral Keychain that reads nothing until first unlock (a launch in the
/// background after a restart), so `load()` is nil and `isLocked()` true until the test unlocks it.
final class LockableAurralStore: AurralConnectionStoring, @unchecked Sendable {
    let inner: any AurralConnectionStoring
    private let lock = NSLock()
    private var _locked: Bool
    init(_ inner: any AurralConnectionStoring, locked: Bool) { self.inner = inner; _locked = locked }
    var locked: Bool {
        get { lock.withLock { _locked } }
        set { lock.withLock { _locked = newValue } }
    }
    func save(_ connection: AurralConnection) throws { try inner.save(connection) }
    func load() -> AurralConnection? { locked ? nil : inner.load() }
    func clear() { inner.clear() }
    func removeLegacyKey() -> URL? { nil }
    func isLocked() -> Bool { locked }
}

/// R29X2: the real journal file, unreadable (`.notReady`) until the test unlocks it.
final class LockableJournal: LibrarySwitchJournalStoring, @unchecked Sendable {
    let file: LibrarySwitchJournalFile
    private let lock = NSLock()
    private var _notReady: Bool
    init(root: URL, notReady: Bool) { file = LibrarySwitchJournalFile(root: root); _notReady = notReady }
    var notReady: Bool {
        get { lock.withLock { _notReady } }
        set { lock.withLock { _notReady = newValue } }
    }
    func save(_ journal: LibrarySwitchJournal) throws { try file.save(journal) }
    /// Like the real file before first unlock: there (but unreadable), or not there at all.
    func load() -> LibrarySwitchJournalLoad {
        notReady && FileManager.default.fileExists(atPath: file.url.path) ? .notReady : file.load()
    }
    func clear() throws { try file.clear() }
}

extension AurralOnlyFixture {
    /// A model on this fixture's stores, but with `aurralStore` in front of its Aurral Keychain item.
    func makeModel(aurralStore: any AurralConnectionStoring) -> AppModel {
        let model = AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(),
                             aurralStore: aurralStore, matchIndexDirectory: tmp, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: FakeEngine(), previewTransport: transport, defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi), audioFetcher: fetcher)
        model.aurralFeeds.phoneRegion = { nil }
        return model
    }

    /// The app killed, then launched in the background before first unlock (its Keychain and the journal unreadable),
    /// then the phone unlocked: the launch the journal waits through (D379).
    func lockedRelaunch(beforeUnlock: ((AppModel) -> Void)? = nil) async -> AppModel {
        let aurral = LockableAurralStore(aurralStore, locked: true)
        let journal = LockableJournal(root: tmp, notReady: true)
        let model = makeModel(aurralStore: aurral)
        model.librarySource.journal = journal
        var unlocked = false
        model.librarySource.protectedDataAvailable = { unlocked }
        model.resumeSavedSession()
        beforeUnlock?(model)
        unlocked = true
        aurral.locked = false
        journal.notReady = false
        model.protectedDataBecameAvailable()
        await model.librarySource.resuming?.value
        _ = await model.reconnect(rebuildAlways: false)
        return model
    }

    func addSam() {
        aurral.addUser(id: 2, username: "sam", password: "sam-test-password")
        library.setUsers([.init(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword, admin: true),
                          .init(username: "sam", password: "sam-test-password", admin: false)])
    }
}

/// Round 29 crash hunt (R29X2) on E1 (D376–D383): kills, races and the busy wait around a library switch.
@MainActor @Suite(.serialized) final class LibrarySwitchCrashHuntAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }
    var fm: FileManager { .default }

    // MARK: - Hunt 1

    /// An account switch killed after the new account's sign-in landed, then the phone restarted and the app launched
    /// before first unlock: the Aurral Keychain read nothing at launch, so the finish took the switch for one whose
    /// sign-in never landed, deleted nothing and opened Navidrome (the other account had no saved choice).
    @Test func hunt1_accountSwitchResumedAfterLockedLaunchFinishes() async throws {
        f.addSam()
        let model = try await f.aurralOnlyBesideNavidrome()
        let folder = try await f.downloadOne(model, id: "song:1")
        let oldHome = f.tmp.appending(path: "Magpie/Home/\(try #require(model.navidromeScope)).json")
        try fm.createDirectory(at: oldHome.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: oldHome)
        model.librarySource.afterStep = { if $0 == .journalSaved { throw LibrarySwitchStopped() } }
        #expect(try await model.switchAurralAccount(base: f.aurral.base, username: "sam", password: "sam-test-password") == .stopped)
        let next = await f.lockedRelaunch()
        defer { next.signOut() }
        #expect(next.isAurralOnly && next.session?.username == "sam", "the switch to sam's Aurral-only library finishes")
        #expect(!fm.fileExists(atPath: folder.path) && !fm.fileExists(atPath: oldHome.path), "the old library's files go")
        #expect(next.librarySource.journal.load() == .none && !next.librarySource.finishingSwitch)
    }

    // MARK: - Hunt 2

    /// A launch's resumed switch failed; while Try Again runs, the phone is locked and unlocked again. The unlock must
    /// not start a second run of the same journal beside Try Again's.
    @Test func hunt2_unlockDuringTryAgainRunsTheSwitchOnce() async throws {
        let model = try await f.navidromeWithAurral()
        _ = try await f.downloadOne(model, id: "s1")
        model.librarySource.afterStep = { if $0 == .journalSaved { throw LibrarySwitchStopped() } }
        #expect(await model.switchLibrary(to: .aurralOnly) == .stopped)
        var failNext = true
        var cleared = 0
        var next: AppModel?
        let launch = await f.lockedRelaunch { launching in
            next = launching
            launching.librarySource.afterStep = { step in
                if step == .stopped, failNext {
                    failNext = false
                    throw CocoaError(.fileWriteNoPermission)   // the resumed run fails a step: Try Again
                }
                if step == .stopped { next?.protectedDataBecameAvailable() }   // unlocked again during Try Again
                if step == .journalCleared { cleared += 1 }
            }
        }
        defer { launch.signOut() }
        #expect(launch.librarySource.switchFailed)
        await launch.retryLibrarySwitch()
        await launch.librarySource.resuming?.value   // a second run, if the unlock started one
        #expect(cleared == 1, "the switch's steps ran once for one Try Again")
        #expect(launch.isAurralOnly && !launch.librarySource.finishingSwitch && !launch.librarySource.switchFailed)
    }

    // MARK: - Hunt 3

    /// Signed out of everything while an account switch's new sign-in is under way: the switch must not sign back in
    /// and open the other account's library afterwards.
    @Test func hunt3_signOutDuringAccountSwitchStaysSignedOut() async throws {
        f.addSam()
        let model = try await f.aurralOnly()
        model.librarySource.afterStep = { if $0 == .accountJournalSaved { model.signOut() } }
        let outcome = try await model.switchAurralAccount(base: f.aurral.base, username: "sam", password: "sam-test-password")
        #expect(outcome != .switched)
        #expect(model.session == nil, "signed out stays signed out")
        #expect(model.discover.connection == nil && f.aurralStore.load() == nil, "no Aurral account is left signed in")
        #expect(model.librarySource.journal.load() == .none)
        let next = await f.relaunch()
        #expect(next.session == nil, "the next launch asks where your music is")
        next.signOut()
    }

    // MARK: - Hunt 5

    /// Settings › Aurral's Sign In stays enabled while an account switch signs in, so its warning can be confirmed a
    /// second time: the second must not run beside the first (nor, through hunt 3's check, sign the new account out).
    @Test func hunt5_accountSwitchConfirmedTwiceRunsOnce() async throws {
        f.addSam()
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var cleared = 0
        model.librarySource.afterStep = { if $0 == .journalCleared { cleared += 1 } }
        let base = f.aurral.base
        let first = Task { try await model.switchAurralAccount(base: base, username: "sam", password: "sam-test-password") }
        let second = Task { try await model.switchAurralAccount(base: base, username: "sam", password: "sam-test-password") }
        let outcomes = [try await first.value, try await second.value]
        #expect(outcomes.filter { $0 == .switched }.count == 1 && outcomes.contains(.notAllowed), "\(outcomes)")
        #expect(cleared == 1, "one run of the switch")
        _ = await model.reconnect(rebuildAlways: false)
        #expect(model.isAurralOnly && model.session?.username == "sam" && model.discover.connection?.username == "sam")
    }

    // MARK: - Hunt 6

    /// A journal waited for first unlock and then read as damaged (removed, deleting nothing, D379): the library opens,
    /// and the switch isn't left "finishing" (the car locked for good, every later switch refused).
    @Test func hunt6_damagedJournalAfterUnlockLeavesNoSwitchFinishing() async throws {
        let model = try await f.navidromeWithAurral()
        let folder = try await f.downloadOne(model, id: "s1")
        let file = LibrarySwitchJournalFile(root: f.tmp)
        try fm.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":2,"fromScope":"0a1b2c"}"#.utf8).write(to: file.url)   // a later build's, or damaged
        var waited = false
        let next = await f.lockedRelaunch { waited = $0.librarySource.waitingForUnlock }
        defer { next.signOut() }
        #expect(waited, "it waited for unlock")
        #expect(next.session != nil && next.librarySourceInUse == .navidrome && fm.fileExists(atPath: folder.path))
        #expect(!next.librarySource.finishingSwitch && !next.librarySource.waitingForUnlock, "no switch is finishing")
        #expect(CarPlaySceneDelegate.availability(next) != .locked && CarPlaySceneDelegate.availability(next) != .switching)
        await next.refreshAurralCapabilities(force: true)   // Aurral's contract, read as Settings does
        #expect(await next.switchLibrary(to: .aurralOnly) == .switched, "a later switch can be made")
    }

    // MARK: - Sweep (no crash found; kept as guards)

    /// A switch while a download's fetch is under way and ignores cancellation: the switch waits it out, and nothing
    /// lands in the old library's folder (erased) or the new one's afterwards.
    @Test func sweep_switchWhileDownloadInFlight() async throws {
        let model = try await f.navidromeWithAurral()
        let folder = try await f.downloadOne(model, id: "s1")
        f.fetcher.ignoresCancellation = true
        f.fetcher.hold(after: 0)
        model.download([Song(id: "s2", title: "Sunday", artist: "Low", album: "Things", albumId: "album:al1", duration: 200)],
                       reason: .album("album:al1"))
        #expect(await eventually { self.f.fetcher.inFlight == 1 })
        model.librarySource.afterStep = { if $0 == .stopped { self.f.fetcher.release() } }
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        await model.downloads?.settled()
        defer { model.signOut() }
        #expect(!fm.fileExists(atPath: folder.path), "nothing landed in the old library's folder after its erase")
        #expect(await model.downloads?.store.entries().isEmpty == true, "nor in the new library's")
        f.fetcher.ignoresCancellation = false
    }

    /// A switch while playing, busy and in Offline mode: playback stops, the busy spell goes with the old library, and
    /// Offline mode sends nothing while the switch runs; the car says the library is changing at every step.
    @Test func sweep_switchWhilePlayingBusyOfflineWithTheCar() async throws {
        let model = try await f.navidromeWithAurral()
        _ = try await f.downloadOne(model, id: "s1")
        model.player.play([Song(id: "s1", title: "Lullaby", artist: "Low", album: "Things", albumId: "album:al1",
                                duration: 200)], startAt: 0)
        model.noteLibraryBusy(seconds: 600)
        model.setOfflineMode(on: true)
        let asked = f.navidromeAsked + f.aurral.requests.count + f.library.requests.count
        var car: [CarPlayAvailability] = []
        model.librarySource.afterStep = { step in
            // `.journalSaved` runs in the same main-actor turn as `finishingSwitch` is set (no await between): unseen.
            if step != .journalCleared, step != .journalSaved { car.append(CarPlaySceneDelegate.availability(model)) }
        }
        #expect(await model.switchLibrary(to: .aurralOnly) == .switched)
        defer { model.signOut() }
        #expect(model.player.queue.current == nil, "what's playing stops")
        #expect(!model.isLibraryBusy, "the old library's busy spell isn't the new one's")
        #expect(f.navidromeAsked + f.aurral.requests.count + f.library.requests.count == asked, "Offline mode sends nothing")
        #expect(!car.isEmpty && car.allSatisfy { $0 == .switching }, "\(car)")
        #expect(model.isAurralOnly && model.offlineModeOn)
    }

    // MARK: - Hunt 4

    /// Aurral said busy for 30 s, then the phone's clock was set back an hour: the library must not stay busy for the
    /// hour (every request refused without being sent, downloads and covers held).
    @Test func hunt4_busyAfterTheClockIsSetBackEnds() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var clock = Date(timeIntervalSince1970: 3_000_000)
        model.librarySource.now = { clock }
        model.librarySource.busyWakes = false
        model.noteLibraryBusy(seconds: 30)
        #expect(model.isLibraryBusy)
        clock = clock.addingTimeInterval(-3_600)
        #expect(!model.isLibraryBusy, "a wait longer than any Retry-After is a clock that moved, not a busy library")
        model.libraryBusyEnded()
        #expect(model.librarySource.busyUntil == nil)
        _ = try await model.request { try await $0.extensions() }
    }
}
