import Foundation
import Testing
@testable import Playback

/// Round 31 (owner, 2026-12-06, D428): a drag on Now Playing's scrubber seeks when the finger lets go, even when the
/// slider never says the drag ended (it then took a second tap to seek).
@MainActor
struct ScrubSessionTests {
    func poll(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        return condition()
    }

    /// A gate the test opens: the settle wait ends only when the test says so.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var waiters: [CheckedContinuation<Void, Never>] = []
        var waiting: Int { lock.withLock { waiters.count } }
        func wait() async {
            await withCheckedContinuation { c in lock.withLock { waiters.append(c) } }
        }
        func openAll() {
            let all = lock.withLock { defer { waiters = [] }; return waiters }
            all.forEach { $0.resume() }
        }
    }

    @Test func dragThatNeverReportsItsEnd_seeksOnceTheFingerSettles() async {
        let gate = Gate()
        let scrub = ScrubSession(sleep: { _ in await gate.wait() })
        var seeks: [TimeInterval] = []
        scrub.begin()
        scrub.move(to: 40) { seeks.append($0) }
        scrub.move(to: 75) { seeks.append($0) }
        #expect(scrub.value == 75)
        #expect(seeks.isEmpty)   // nothing while the finger is moving
        #expect(await poll { gate.waiting == 2 })
        gate.openAll()
        #expect(await poll { !seeks.isEmpty })
        #expect(seeks == [75])   // the earlier wait was replaced: one seek, to where the finger stopped
        #expect(scrub.value == nil)   // the scrubber follows the player again (which now shows the target)
    }

    @Test func reportedEnd_seeksAtOnce_andTheSettleAddsNothing() async {
        let gate = Gate()
        let scrub = ScrubSession(sleep: { _ in await gate.wait() })
        var seeks: [TimeInterval] = []
        scrub.begin()
        scrub.move(to: 30) { seeks.append($0) }
        scrub.end { seeks.append($0) }
        #expect(seeks == [30])
        #expect(scrub.value == nil)
        gate.openAll()
        for _ in 0..<50 { await Task.yield() }
        #expect(seeks == [30])
        scrub.end { seeks.append($0) }   // a late second end does nothing
        #expect(seeks == [30])
    }

    @Test func movingAgainAfterASettle_seeksAgain() async {
        let gate = Gate()
        let scrub = ScrubSession(sleep: { _ in await gate.wait() })
        var seeks: [TimeInterval] = []
        scrub.move(to: 10) { seeks.append($0) }
        #expect(await poll { gate.waiting == 1 })
        gate.openAll()
        #expect(await poll { seeks == [10] })
        scrub.move(to: 90) { seeks.append($0) }
        #expect(await poll { gate.waiting == 1 })
        gate.openAll()
        #expect(await poll { seeks == [10, 90] })
    }

    @Test func nonFiniteValueIsIgnored() {
        let scrub = ScrubSession(sleep: { _ in })
        var seeks: [TimeInterval] = []
        scrub.move(to: .nan) { seeks.append($0) }
        scrub.end { seeks.append($0) }
        #expect(scrub.value == nil)
        #expect(seeks.isEmpty)
    }
}
