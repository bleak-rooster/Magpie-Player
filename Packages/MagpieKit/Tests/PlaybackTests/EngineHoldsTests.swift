import Foundation
import Testing
@testable import Playback

/// R42 fix round 1 (D638): which items an engine holds, and on which URL, pinned for `AVQueueEngine` and for the fuzz
/// suites' `ChaosEngine` alike, so the fake can't drift from the real one (it once remembered every URL for good).
@MainActor
@Suite struct EngineHoldsTests {
    static let a = UUID(), b = UUID(), c = UUID()
    static func file(_ n: String) -> URL { URL(filePath: "/tmp/magpie-none/\(n).flac") }
    static func stream(_ n: String) -> URL { URL(string: "http://127.0.0.1:9/rest/stream?id=\(n)")! }

    /// Synchronous on the main actor: nothing the real player reports about these missing items gets in between.
    func check(_ e: any PlaybackEngine) {
        let a = Self.a, b = Self.b, c = Self.c
        e.setItems([(a, Self.file("a")), (b, Self.file("b")), (c, Self.stream("c"))], startAt: 0)
        #expect(e.enqueuedURL(for: a) == Self.file("a") && e.enqueuedURL(for: b) == Self.file("b"))
        e.setItems([(a, Self.file("a")), (b, Self.stream("b")), (c, Self.stream("c"))], startAt: 0)
        #expect(e.enqueuedURL(for: b) == Self.file("b"), "the next item is kept when only its URL changed")
        e.next()
        #expect(e.enqueuedURL(for: b) == Self.file("b") && e.enqueuedURL(for: c) == Self.stream("c"))
        #expect(e.enqueuedURL(for: a) == nil, "a song moved past is let go")
        e.setItems([(a, Self.file("a")), (b, Self.stream("b"))], startAt: 0)   // Previous
        #expect(e.enqueuedURL(for: b) == Self.stream("b"), "taken afresh, not on the URL it once had")
        e.setItems([(a, Self.stream("a")), (b, Self.file("b"))], startAt: 0)
        #expect(e.enqueuedURL(for: a) == Self.stream("a") && e.enqueuedURL(for: b) == Self.file("b"), "a new URL reloads")
        e.setItems([(c, Self.stream("c"))], startAt: 0)
        #expect(e.enqueuedURL(for: a) == nil && e.enqueuedURL(for: b) == nil)
        e.setItems([], startAt: 0)
        #expect(e.enqueuedURL(for: c) == nil)
    }

    @Test func theRealEngine() { check(AVQueueEngine(activateSession: {})) }
    @Test func theFuzzEngine() { check(PlayerChaosFuzzTests.ChaosEngine()) }
}
