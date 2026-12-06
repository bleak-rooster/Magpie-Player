import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 32 T2 fix round 1 (I1, M3): the paged window behind Songs and Albums. A later letter wins even when an
/// earlier letter's seek answers last; a page that fails says so (Try Again) instead of stopping quietly.

/// Holds each letter's seek until the test lets it go.
private actor SeekGate {
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    private var arrived: [String: CheckedContinuation<Void, Never>] = [:]
    private var here: Set<String> = []

    func wait(_ letter: String) async {
        here.insert(letter)
        arrived.removeValue(forKey: letter)?.resume()
        await withCheckedContinuation { waiting[letter] = $0 }
    }

    /// Returns once `letter`'s seek is waiting.
    func whenWaiting(_ letter: String) async {
        if here.contains(letter) { return }
        await withCheckedContinuation { arrived[letter] = $0 }
    }

    func release(_ letter: String) { waiting.removeValue(forKey: letter)?.resume() }
}

private func list(gate: SeekGate, failPagesFrom: Int? = nil) -> TVLetterList<String> {
    let offsets = ["A": 0, "M": 300]
    return TVLetterList(pageSize: 10, read: { start, size in
        if let failPagesFrom, start >= failPagesFrom { throw URLError(.timedOut) }
        return .init(items: (start..<(start + size)).map { "row \($0)" }, next: start + size, end: false)
    }, seek: { letter in
        await gate.wait(letter)
        return offsets[letter] ?? 0
    })
}

@MainActor
@Suite struct TVPagedWindowTests {
    @Test func laterJumpWinsWhenSeeksAnswerOutOfOrder() async {
        let gate = SeekGate()
        let window = TVPagedWindow(list(gate: gate))
        let first = Task { await window.jump(to: "A") }
        await gate.whenWaiting("A")
        let second = Task { await window.jump(to: "M") }
        await gate.whenWaiting("M")
        await gate.release("M")
        await second.value
        #expect(window.items.first == "row 300")
        await gate.release("A")   // the earlier letter answers last
        await first.value
        #expect(window.items.first == "row 300", "the earlier jump's answer is dropped")
        #expect(!window.loading)
    }

    /// The earlier letter's seek answers first, while the later one is still seeking: the later letter still wins.
    @Test func laterJumpWinsWhenTheEarlierSeekAnswersFirst() async {
        let gate = SeekGate()
        let window = TVPagedWindow(list(gate: gate))
        let first = Task { await window.jump(to: "A") }
        await gate.whenWaiting("A")
        let second = Task { await window.jump(to: "M") }
        await gate.whenWaiting("M")
        await gate.release("A")
        await first.value
        await gate.release("M")
        await second.value
        #expect(window.items.first == "row 300", "the last letter chosen is where the list ends up")
        #expect(!window.loading)
    }

    @Test func aFailedPageOffersTryAgain() async {
        let gate = SeekGate()
        let window = TVPagedWindow(list(gate: gate, failPagesFrom: 10))
        await window.start()
        #expect(window.items.count == 10)
        await window.more()
        #expect(window.moreFailed)
        #expect(window.items.count == 10)
        #expect(!window.loading)
    }
}
