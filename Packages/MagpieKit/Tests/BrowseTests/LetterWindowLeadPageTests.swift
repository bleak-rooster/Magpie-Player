import Foundation
import Testing
@testable import Browse

/// Round 47 A2 fix round 1 (controller ruling I1; plan D721's fallback): the phone's paged lists open a jump's window one
/// page **before** the letter, so the letter's row is laid out with a page above it and the list never reads the page
/// before straight after a jump (which, read above the rows on screen, pushed them down). Opt-in (`leadPage`), off by
/// default, so the Apple TV's window is unchanged.
@MainActor @Suite struct LetterWindowLeadPageTests {
    static let names = (0..<26).flatMap { l in (0..<30).map { "\(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(l)))) \($0)" } }

    private func scanned(_ server: LeadServer) async -> LetterPositionCache {
        let cache = LetterPositionCache(key: .init(kind: "t-\(UUID().uuidString)", account: "a", scope: "", total: nil)) { rank in
            await server.start(of: rank)
        }
        cache.scanAll()
        _ = await poll { cache.starts.count == 27 }
        return cache
    }

    private func window(_ server: LeadServer, cache: LetterPositionCache, leadPage: Bool) -> LetterWindow<String> {
        LetterWindow(pageSize: 20, articles: [], cache: cache, name: { $0 }, id: { $0 }, leadPage: leadPage) { offset in
            try await server.read(offset, pageSize: 20)
        }
    }

    /// With the lead page: the window starts a page before M's start and lands on M's first row; a known letter is the
    /// letter's page and the page before it (two reads, nothing else).
    @Test func aJumpOpensAPageBeforeTheLetterAndLandsOnIt() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: true)
        await window.load()
        let before = await server.reads.count
        await window.jump(to: "M").value                       // M starts at 360
        #expect(Array(await server.reads.dropFirst(before)).sorted() == [340, 360], "the letter's page and the one before")
        #expect(window.windowStart == 340 && window.windowEnd == 380)
        #expect(window.items.first == "L 10" && window.items.count == 40)
        #expect(window.landing?.id == "M 0")
        #expect(window.windowStart + window.items.count == window.windowEnd)
        #expect(!window.atStart && window.jumping == nil && window.jumpFailure == nil)
    }

    /// Without it, exactly today's window: it starts at the letter.
    @Test func withoutTheLeadPageTheWindowStartsAtTheLetter() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: false)
        await window.load()
        let before = await server.reads.count
        await window.jump(to: "M").value
        #expect(Array(await server.reads.dropFirst(before)) == [360])
        #expect(window.windowStart == 360 && window.items.first == "M 0" && window.landing?.id == "M 0")
    }

    /// A letter near the top has as much above it as there is; "#" (offset 0) reads one page.
    @Test func nearTheTopTheLeadIsWhatThereIs() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: true)
        await window.load()
        await window.jump(to: "C").value                       // 60: well past the first page of 20
        #expect(window.windowStart == 40 && window.landing?.id == "C 0")
        let before = await server.reads.count
        await window.jump(to: "#").value                       // 0: no page before it
        #expect(window.windowStart == 0 && window.atStart && window.landing?.id == "A 0")
        #expect(Array(await server.reads.dropFirst(before)) == [0])
    }

    /// A letter inside the window but in its first page (too little above it) opens a fresh window with a page above;
    /// further in, it lands with no read.
    @Test func aLetterTooNearTheWindowTopOpensAgain() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: true)
        await window.load()
        await window.jump(to: "M").value                       // window 340..<380
        await window.loadMore()                                // 340..<400
        let before = await server.reads.count
        await window.jump(to: "M").value                       // 20 rows above it: lands, no read
        #expect(await server.reads.count == before && window.windowStart == 340)
        await window.loadEarlier()                             // 320..<400: L 0 is at the window's top
        await window.jump(to: "L").value                       // L starts at 330, 10 rows in: too near the top
        #expect(window.windowStart == 310 && window.landing?.id == "L 0")
    }

    /// The latest letter wins with the lead page too: an older jump's late pages are dropped.
    @Test func theLatestLetterWinsWithTheLeadPage() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: true)
        await window.load()
        await server.hold()
        let first = window.jump(to: "D")
        #expect(await poll { await server.waiting >= 1 })
        await server.release()
        let second = window.jump(to: "T")
        await first.value
        await second.value
        #expect(window.landing?.id == "T 0" && window.windowStart == 19 * 30 - 20)
    }

    /// M1: a recover whose read fails leaves no forced read behind: the next jump to a letter inside the window lands
    /// with no read.
    @Test func aFailedRecoverLeavesNoForcedRead() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: false)
        await window.load()
        await window.jump(to: "E").value                       // window 120..<140
        await window.loadMore()                                // 120..<160
        await server.fail([120])
        await window.recover(at: "E").value
        #expect(window.jumpFailure != nil, "the recover's read failed")
        await server.fail([])
        let before = await server.reads.count
        await window.jump(to: "F").value                       // F (150) is held
        #expect(await server.reads.count == before, "landed with no read")
        #expect(window.landing?.id == "F 0")
    }

    /// M1: leaving the screen during a recover leaves no forced read behind either.
    @Test func suspendClearsAForcedRead() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: false)
        await window.load()
        await window.jump(to: "E").value
        await window.loadMore()
        await server.hold()
        let recovering = window.recover(at: "E")
        #expect(await poll { await server.waiting >= 1 })
        window.suspend()
        await server.release()
        await recovering.value
        window.resume()
        let before = await server.reads.count
        await window.jump(to: "F").value
        #expect(await server.reads.count == before && window.landing?.id == "F 0")
    }

    // MARK: - Round 47 A4 (A2 re-review m1, m2; D728)

    /// m2: the letter's page and the page before are asked for together (both offsets are known), so a known letter is
    /// about one round trip: the letter's page first, then the lead, both in flight before either answers.
    @Test func aKnownLetterReadsItsPageAndTheLeadTogether() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: true)
        await window.load()
        let before = await server.reads.count
        await server.hold()
        let jump = window.jump(to: "M")                        // M starts at 360
        let inFlight = await poll { await server.waiting == 2 }
        let asked = Array(await server.reads.dropFirst(before))
        #expect(inFlight, "both reads in flight before either answers: \(asked)")
        #expect(asked == [360, 340], "the letter's page, then the one before")
        await server.release()
        await jump.value
        #expect(Array(await server.reads.dropFirst(before)) == [360, 340], "nothing else")
        #expect(window.windowStart == 340 && window.items.first == "L 10" && window.landing?.id == "M 0")
    }

    /// m2: a lead that fails, read alongside, leaves the window at the letter alone, with no failure shown.
    @Test func aFailedLeadOpensAtTheLetterInOneRoundTrip() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: true)
        await window.load()
        await server.fail([340])
        await server.hold()
        let jump = window.jump(to: "M")
        #expect(await poll { await server.waiting == 2 })
        await server.release()
        await jump.value
        #expect(window.windowStart == 360 && window.items.first == "M 0" && window.landing?.id == "M 0")
        #expect(window.jumpFailure == nil && window.jumping == nil)
    }

    /// m1: a lead that came back short (the list shrank above the letter) opens the window at the letter; tapping the
    /// same letter again lands on it with no read, rather than reading both pages again.
    @Test func aShortLeadIsRememberedSoTheSameLetterLandsWithoutReading() async {
        let server = LeadServer(names: Self.names)
        let window = window(server, cache: await scanned(server), leadPage: true)
        await window.load()
        await server.short([340])
        await window.jump(to: "M").value
        #expect(window.windowStart == 360 && window.landing?.id == "M 0")
        let first = window.landing?.token
        let before = await server.reads.count
        await window.jump(to: "M").value
        let again = Array(await server.reads.dropFirst(before))
        #expect(again.isEmpty, "landed with no read: \(again)")
        #expect(window.landing?.id == "M 0" && window.landing?.token != first)
        // Another letter outside the window still reads (with its lead), and the remembered window is forgotten.
        await server.short([])
        await window.jump(to: "T").value
        #expect(window.windowStart == 19 * 30 - 20 && window.landing?.id == "T 0")
    }
}

/// A paged server that can hold or fail reads.
private actor LeadServer {
    private let names: [String]
    private(set) var reads: [Int] = []
    private var failing: Set<Int> = []
    /// Round 47 A4: offsets whose read answers only half a page (the list shrank).
    private var shortening: Set<Int> = []
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    var waiting: Int { held.count }

    init(names: [String]) { self.names = names }

    func fail(_ offsets: Set<Int>) { failing = offsets }
    func short(_ offsets: Set<Int>) { shortening = offsets }
    func hold() { holding = true }
    func release() { holding = false; let all = held; held = []; all.forEach { $0.resume() } }
    func start(of rank: Int) -> Int { names.firstIndex { LetterIndex.rank($0) >= rank } ?? names.count }

    func read(_ offset: Int, pageSize: Int) async throws -> LetterPage<String> {
        reads.append(offset)
        if holding { await withCheckedContinuation { held.append($0) } }
        if failing.contains(offset) { throw URLError(.notConnectedToInternet) }
        let start = min(max(offset, 0), names.count)
        let end = min(names.count, start + (shortening.contains(offset) ? pageSize / 2 : pageSize))
        return LetterPage(items: Array(names[start..<end]), next: end, end: end >= names.count, total: names.count)
    }
}

private func poll(_ seconds: Double = 5, _ check: @escaping @MainActor @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await check() { return true }
        await Task.yield()
    }
    return await check()
}
