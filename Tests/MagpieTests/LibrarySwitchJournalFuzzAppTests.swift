import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
@testable import Magpie

/// Round 29 crash hunt (R29X2) on E1 (D378, D379): seeded, deterministic fuzz of the library switch's journal. Random
/// operations (the four switches, and signing out of Aurral as a switch) × a random kill point, a second kill during
/// the resumed run, a launch before first unlock and a double tap; then one invariant: exactly one consistent library,
/// no journal left, the old library's files gone exactly when the switch landed, and nothing else deleted.
@MainActor @Suite(.serialized) final class LibrarySwitchJournalFuzzAppTests {
    enum Op: CaseIterable {
        case toAurralOnly, toNavidrome, signOutSwitch, accountAlone, accountBeside
        var isAccount: Bool { self == .accountAlone || self == .accountBeside }
    }

    struct Case: CustomStringConvertible {
        var op: Op
        var firstKill: LibrarySwitchStep?
        var secondKill: LibrarySwitchStep?
        var lockedLaunch: Bool
        var doubleTap: Bool
        var description: String {
            "\(op) kill1=\(firstKill.map(\.rawValue) ?? "-") kill2=\(secondKill.map(\.rawValue) ?? "-") locked=\(lockedLaunch) double=\(doubleTap)"
        }
    }

    static let runSteps: [LibrarySwitchStep] = [.journalSaved, .stopped, .audioDeleted, .deleted, .sourceSaved, .journalCleared]

    /// Every operation in turn; kills, the locked launch and the double tap from the seed.
    static func cases(seed: UInt64, count: Int) -> [Case] {
        var rng = SeededRNG(seed: seed)
        return (0..<count).map { i in
            let op = Op.allCases[i % Op.allCases.count]
            let firstSteps = (op.isAccount ? [LibrarySwitchStep.accountJournalSaved] : []) + runSteps
            let first = rng.chance(0.15) ? nil : firstSteps.randomElement(using: &rng)
            let second = rng.chance(0.5) ? nil : runSteps.randomElement(using: &rng)
            return Case(op: op, firstKill: first, secondKill: second, lockedLaunch: rng.chance(0.4),
                        doubleTap: first == nil && rng.chance(0.5))
        }
    }

    var fm: FileManager { .default }

    func write(_ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    func run(_ c: Case) async throws {
        let f = AurralOnlyFixture()
        defer { f.clean() }
        f.addSam()
        let model: AppModel
        switch c.op {
        case .toAurralOnly: model = try await f.navidromeWithAurral()
        case .accountAlone: model = try await f.aurralOnly()
        case .toNavidrome, .signOutSwitch, .accountBeside: model = try await f.aurralOnlyBesideNavidrome()
        }
        let oldScope = try #require(model.navidromeScope, "\(c)")
        let oldUser = try #require(model.session?.username)
        let folder = try await f.downloadOne(model, id: c.op == .toAurralOnly ? "s1" : "song:1")
        let oldHome = f.tmp.appending(path: "Magpie/Home/\(oldScope).json")
        let kept = [f.tmp.appending(path: "Magpie/Home/0f0f0f0f.json"),
                    f.tmp.appending(path: "Magpie/MatchIndex/ffffffffffffffffffffffffffffffff.json"),
                    f.tmp.appending(path: "Magpie/keep.txt")]
        for url in kept + [oldHome] { try write(url) }

        // The first run, killed at `firstKill` (or a double tap of a switch that isn't killed).
        let firstKill = c.firstKill
        model.librarySource.afterStep = { if $0 == firstKill { throw LibrarySwitchStopped() } }
        let base = f.aurral.base
        let operation: @MainActor () async throws -> LibrarySwitchOutcome? = {
            switch c.op {
            case .toAurralOnly: await model.switchLibrary(to: .aurralOnly)
            case .toNavidrome: await model.switchLibrary(to: .navidrome)
            case .signOutSwitch: await model.signOutOfAurral()
            case .accountAlone, .accountBeside:
                try await model.switchAurralAccount(base: base, username: "sam", password: "sam-test-password")
            }
        }
        var outcomes: [LibrarySwitchOutcome?] = []
        if c.doubleTap {
            let a = Task { try await operation() }, b = Task { try await operation() }
            outcomes = [try await a.value, try await b.value]
        } else {
            outcomes = [try await operation()]
        }
        let ran = outcomes.filter { $0 == .switched || $0 == .stopped || $0 == .failed }.count
        #expect(ran == 1, "one switch ran: \(outcomes) \(c)")

        // The next launch, maybe before first unlock, maybe killed again during the resumed run; then a clean launch.
        let secondKill = c.secondKill
        var killedAgain = false
        let arm: (AppModel) -> Void = { launch in
            launch.librarySource.afterStep = { step in
                if step == secondKill { killedAgain = true; throw LibrarySwitchStopped() }
            }
        }
        var next: AppModel
        if c.lockedLaunch {
            next = await f.lockedRelaunch(beforeUnlock: arm)
        } else {
            next = f.makeModel()
            arm(next)
            next.resumeSavedSession()
            await next.librarySource.resuming?.value
        }
        if killedAgain { next = await f.relaunch() }
        _ = await next.reconnect(rebuildAlways: false)
        defer { next.signOut() }

        // The invariant.
        let landed = !(c.op.isAccount && c.firstKill == .accountJournalSaved)
        #expect(next.librarySource.journal.load() == .none, "no journal left: \(c)")
        #expect(!next.librarySource.finishingSwitch && !next.librarySource.switchFailed, "not finishing: \(c)")
        #expect(next.session != nil, "one library open: \(c)")
        switch c.op {
        case .toAurralOnly:
            #expect(next.isAurralOnly && next.session?.username == StubAurral.defaultUsername, "\(c)")
        case .toNavidrome:
            #expect(next.librarySourceInUse == .navidrome && next.discover.connection != nil, "\(c)")
        case .signOutSwitch:
            #expect(next.librarySourceInUse == .navidrome && next.discover.connection == nil, "\(c)")
        case .accountAlone, .accountBeside:
            #expect(next.isAurralOnly && next.session?.username == (landed ? "sam" : oldUser), "\(c)")
            #expect(next.discover.connection?.username == (landed ? "sam" : oldUser), "\(c)")
        }
        #expect((next.navidromeScope == oldScope) == !landed, "\(c)")
        #expect(fm.fileExists(atPath: folder.path) == !landed, "the old library's downloads go only when it landed: \(c)")
        #expect(fm.fileExists(atPath: oldHome.path) == !landed, "its saved Home too: \(c)")
        for url in kept { #expect(fm.fileExists(atPath: url.path), "nothing else deleted (\(url.lastPathComponent)): \(c)") }
    }

    @Test(arguments: [UInt64(0x2929_0001), 0x2929_0002])
    func fuzz_killsAndOperations(seed: UInt64) async throws {
        let start = ContinuousClock.now
        for c in Self.cases(seed: seed, count: 30) { try await run(c) }
        #expect(ContinuousClock.now - start < .seconds(10), "a fuzz sweep stays under 10 s")
    }

    /// D382's busy wait, fuzzed on an injected clock (no sleeps; the wake is turned off and called by hand): random
    /// busy answers (any seconds, hostile ones too), the clock moving either way, early and late wakes. Never busy for
    /// more than 900 s ahead, a wake always 1…900 s, a refusal's Retry-After 1…900, and once the clock is past every
    /// wait, one wake ends it (no missed wake, no wake loop).
    @Test(arguments: [UInt64(0x2929_0011), 0x2929_0012])
    func fuzz_busyWakeLiveness(seed: UInt64) async throws {
        let f = AurralOnlyFixture()
        defer { f.clean() }
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var rng = SeededRNG(seed: seed)
        var clock = Date(timeIntervalSince1970: 3_000_000)
        model.librarySource.now = { clock }
        model.librarySource.busyWakes = false
        let hostile = [Int.min, -1, 0, 1, 899, 900, 901, 86_400, Int.max]
        for _ in 0..<2_000 {
            switch Int.random(in: 0..<4, using: &rng) {
            case 0: model.noteLibraryBusy(seconds: rng.chance(0.3) ? hostile.randomElement(using: &rng)! : Int.random(in: 1...120, using: &rng))
            case 1: clock = clock.addingTimeInterval(TimeInterval(Int.random(in: -7_200...1_000, using: &rng)))
            case 2: model.libraryBusyEnded()
            default: break
            }
            if let wake = model.librarySource.busyWakeSeconds { #expect((1...900).contains(wake), "wake \(wake)") }
            if model.isLibraryBusy, let until = model.librarySource.busyUntil {
                let left = until.timeIntervalSince(clock)
                #expect(left > 0 && left <= 900, "busy for \(left) s")
                do { try model.requireLibraryAskable(); Issue.record("busy, yet askable") } catch NavidromeError.busy(let after) {
                    #expect((1...900).contains(after), "Retry-After \(after)")
                } catch { Issue.record("\(error)") }
            }
        }
        clock = clock.addingTimeInterval(901)
        model.libraryBusyEnded()
        #expect(!model.isLibraryBusy && model.librarySource.busyUntil == nil, "one wake past every wait ends it")
    }

    /// The journal file itself, fuzzed: a read never traps, a damaged one reads as none and goes (deleting nothing), and
    /// one that reads is version 1 with a scope name that can only name a scope folder.
    @Test func fuzz_journalFileNeverTrapsAndNamesOnlyAScope() throws {
        let root = fm.temporaryDirectory.appending(path: "JournalFuzz-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let file = LibrarySwitchJournalFile(root: root)
        var journal = LibrarySwitchJournal(fromScope: "0a1b2c3d", toSource: .aurralOnly, aurralAccount: "abc123",
                                           startedAt: Date(timeIntervalSince1970: 1_000), signsOutOfAurral: true)
        journal.matchIndexFile = "00ff.json"
        journal.isAccountSwitch = true
        let seedData = try JSONEncoder().encode(journal)
        var fuzzer = JSONFuzzer(seed: 0x2929_0003, hugeArrayCount: 200)
        var read = 0, damaged = 0
        let seconds = try FuzzClock.seconds {
            for _ in 0..<1_500 {
                let data = fuzzer.mutate(seedData)
                try fm.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file.url)
                switch file.load() {
                case .journal(let j):
                    read += 1
                    #expect(j.version == 1 && j.fromScope.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) != nil)
                case .none:
                    damaged += 1
                    #expect(!fm.fileExists(atPath: file.url.path), "a damaged journal is removed")
                case .notReady:
                    Issue.record("a readable file is never 'not ready'")
                }
            }
        }
        #expect(read > 0 && damaged > 0, "both kinds were seen (\(read) read, \(damaged) damaged)")
        #expect(seconds < FuzzClock.sweepBackstop)
    }
}
