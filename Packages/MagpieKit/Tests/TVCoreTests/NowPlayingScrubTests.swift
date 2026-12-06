import Foundation
import Testing
@testable import TVCore

/// Round 32 T3 (owner, 2026-12-06): the Siri Remote's scrub on Now Playing (plan §5.9; D428 parity; D473). A swipe moves
/// a marker with the time; a click commits, or resting one second commits; Back cancels; a click on the left or right
/// edge goes back or forward 10 s. The rest is timed by a test clock: nothing here sleeps.
@MainActor
struct TVScrubTests {
    /// A clock the test moves by hand: `sleep(d)` returns once the test has advanced the clock `d` past the call.
    final class TestClock: @unchecked Sendable {
        private struct Sleeper { let deadline: Duration; let resume: CheckedContinuation<Void, Never> }
        private let lock = NSLock()
        private var now: Duration = .zero
        private var sleepers: [Sleeper] = []
        private var started = 0
        /// How many sleeps have begun (a replaced wait stays parked until its deadline, then finds itself cancelled).
        var sleeps: Int { lock.withLock { started } }
        func sleep(_ d: Duration) async {
            await withCheckedContinuation { c in
                lock.withLock { started += 1; sleepers.append(Sleeper(deadline: now + d, resume: c)) }
            }
        }
        func advance(by d: Duration) {
            let due: [Sleeper] = lock.withLock {
                now += d
                let due = sleepers.filter { $0.deadline <= now }
                sleepers.removeAll { $0.deadline <= now }
                return due
            }
            due.forEach { $0.resume.resume() }
        }
    }

    func poll(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        return condition()
    }

    func settle() async { for _ in 0..<50 { await Task.yield() } }

    @Test func swipeThenClickCommits() async {
        let clock = TestClock()
        let scrub = TVScrub(sleep: { await clock.sleep($0) })
        var seeks: [TimeInterval] = []
        scrub.swipe(by: 30, from: 72, duration: 223) { seeks.append($0) }
        #expect(scrub.marker == 102)   // the marker moves with the time; the song plays on
        scrub.swipe(by: 15, from: 73, duration: 223) { seeks.append($0) }
        #expect(scrub.marker == 117)   // a further swipe moves on from the marker, not from the song
        #expect(seeks.isEmpty)
        #expect(scrub.click { seeks.append($0) })   // the click is the scrub's
        #expect(seeks == [117])
        #expect(scrub.marker == nil)
        // The rest that was waiting adds nothing once the click committed.
        clock.advance(by: .seconds(5))
        await settle()
        #expect(seeks == [117])
        // With no marker a click isn't the scrub's (the screen plays or pauses).
        #expect(!scrub.click { seeks.append($0) })
        #expect(seeks == [117])
    }

    @Test func restOneSecondCommits() async {
        let clock = TestClock()
        let scrub = TVScrub(sleep: { await clock.sleep($0) })
        var seeks: [TimeInterval] = []
        scrub.swipe(by: -20, from: 60, duration: 200) { seeks.append($0) }
        #expect(await poll { clock.sleeps == 1 })
        clock.advance(by: .milliseconds(900))
        await settle()
        #expect(seeks.isEmpty)   // not yet a second
        #expect(scrub.marker == 40)
        // Moving again restarts the second.
        scrub.swipe(by: -10, from: 61, duration: 200) { seeks.append($0) }
        #expect(await poll { clock.sleeps == 2 })
        clock.advance(by: .milliseconds(900))
        await settle()
        #expect(seeks.isEmpty)
        clock.advance(by: .milliseconds(100))
        #expect(await poll { !seeks.isEmpty })
        #expect(seeks == [30])
        #expect(scrub.marker == nil)
        #expect(TVScrub.restDelay == .seconds(1))
    }

    @Test func backCancels() async {
        let clock = TestClock()
        let scrub = TVScrub(sleep: { await clock.sleep($0) })
        var seeks: [TimeInterval] = []
        scrub.swipe(by: 50, from: 10, duration: 100) { seeks.append($0) }
        #expect(scrub.marker == 60)
        #expect(scrub.back())   // Back was the scrub's: the marker goes, nothing is sought
        #expect(scrub.marker == nil)
        clock.advance(by: .seconds(2))
        await settle()
        #expect(seeks.isEmpty)
        // With no marker Back isn't the scrub's: it goes back as usual (never trapped).
        #expect(!scrub.back())
    }

    @Test func edgeClickSkipsTen() async {
        let clock = TestClock()
        let scrub = TVScrub(sleep: { await clock.sleep($0) })
        var seeks: [TimeInterval] = []
        scrub.edgeClick(.forward, from: 72, duration: 223) { seeks.append($0) }
        scrub.edgeClick(.back, from: 72, duration: 223) { seeks.append($0) }
        #expect(seeks == [82, 62])   // no marker: the song moves at once
        scrub.edgeClick(.back, from: 4, duration: 223) { seeks.append($0) }
        scrub.edgeClick(.forward, from: 219, duration: 223) { seeks.append($0) }
        #expect(seeks == [82, 62, 0, 223])   // kept inside the song
        #expect(scrub.marker == nil)
        // While a marker shows, an edge click moves the marker 10 s; the click or the rest commits it.
        scrub.swipe(by: 20, from: 100, duration: 223) { seeks.append($0) }
        scrub.edgeClick(.forward, from: 100, duration: 223) { seeks.append($0) }
        #expect(scrub.marker == 130)
        #expect(seeks.count == 4)
        #expect(scrub.click { seeks.append($0) })
        #expect(seeks.last == 130)
        #expect(TVScrub.edgeSkip == 10)
    }

    /// Fix round 1 (M1): a marker placed on one song never seeks another. When the song changed before the rest (or
    /// the click) commits, the marker goes and nothing is sought.
    @Test func restCommitNeverSeeksADifferentSong() async {
        let clock = TestClock()
        let scrub = TVScrub(sleep: { await clock.sleep($0) })
        let first = UUID(), second = UUID()
        var current = first
        scrub.currentEntry = { current }
        var seeks: [TimeInterval] = []
        scrub.swipe(by: 30, from: 10, duration: 200, entry: first) { seeks.append($0) }
        #expect(await poll { clock.sleeps == 1 })
        current = second   // the song moved on while the marker rested
        clock.advance(by: .seconds(1))
        #expect(await poll { scrub.marker == nil })
        await settle()
        #expect(seeks.isEmpty)
        // A click on a stale marker seeks nothing either; on the right song it does.
        scrub.edgeClick(.forward, from: 10, duration: 200, entry: first) { seeks.append($0) }   // no marker: at once
        #expect(seeks.isEmpty)   // not the current song: nothing
        scrub.swipe(by: 30, from: 10, duration: 200, entry: first) { seeks.append($0) }
        #expect(scrub.click { seeks.append($0) })
        #expect(seeks.isEmpty)
        scrub.swipe(by: 30, from: 10, duration: 200, entry: second) { seeks.append($0) }
        #expect(scrub.click { seeks.append($0) })
        #expect(seeks == [40])
    }

    /// A song of unknown length can't be scrubbed by swiping (no scale), and nothing that isn't a number is sought.
    @Test func unknownLengthAndBadNumbersSeekNothing() async {
        let scrub = TVScrub(sleep: { _ in })
        var seeks: [TimeInterval] = []
        scrub.swipe(by: 30, from: 10, duration: nil) { seeks.append($0) }
        scrub.swipe(by: .nan, from: 10, duration: 100) { seeks.append($0) }
        scrub.swipe(by: 5, from: .infinity, duration: 100) { seeks.append($0) }
        #expect(scrub.marker == nil)
        scrub.edgeClick(.forward, from: .nan, duration: 100) { seeks.append($0) }
        #expect(seeks.isEmpty)
        // A swipe across the whole touch surface is the whole song.
        #expect(TVScrub.seconds(forSwipe: 960, across: 1920, duration: 200) == 100)
        #expect(TVScrub.seconds(forSwipe: 100, across: 0, duration: 200) == 0)
    }
}
