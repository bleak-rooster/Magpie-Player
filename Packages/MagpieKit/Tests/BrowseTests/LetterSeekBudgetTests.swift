import Foundation
import Testing
@testable import Browse

/// Round 45 LF (owner, 2026-12-22; D709–D713): on a large library the letter filter loaded nothing, because the
/// background scan of 27 letter starts read one row a probe, shared nothing between probes or letters, and re-read the
/// total for every letter: about two thousand requests in a minute, past a Magpie server's 1,200 a minute (429, then the
/// whole library marked busy, D382). These tests count the reads of a fake sorted library.
actor ReadCounter {
    private(set) var count = 0
    func hit() { count += 1 }
}

/// A seeded generator, so the fake library is the same on every run.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A fake library in the server's order: "#" names (digits, symbols) before A, A to Z, other scripts after Z, and a few
/// D425 stragglers ("¡Forward, Russia!" among the F's, "(What's the Story)" among the W's).
enum FakeSortedLibrary {
    static func names(count: Int, articles: [String] = [], seed: UInt64 = 45) -> [String] {
        var rng = SeededRandom(state: seed)
        let syllables = ["ba", "lo", "mi", "ra", "ten", "sol", "ver", "an", "do", "ki", "pel", "ur", "shi", "gar", "nel"]
        func word() -> String {
            (0..<Int.random(in: 1...3, using: &rng)).map { _ in syllables.randomElement(using: &rng)! }.joined()
        }
        var rows: [(key: String, name: String)] = []
        for _ in 0..<count {
            let roll = Int.random(in: 0..<1000, using: &rng)
            if roll < 30 {   // digits and symbols
                let name = "\(Int.random(in: 0...99, using: &rng)) \(word())"
                rows.append((name.lowercased(), name))
            } else if roll < 35 {   // other scripts, after Z
                let name = "おやすみ \(word())"
                rows.append(("\u{10FFFF}" + name, name))
            } else {
                var name = word().capitalized + " " + word()
                if !articles.isEmpty, roll % 17 == 0 { name = "The " + name }
                let sortName = LetterIndex.sortName(name, ignoringArticles: articles)
                rows.append((String(sortName).lowercased(), name))
            }
        }
        rows += [("forward, russia!", "¡Forward, Russia!"), ("forward again", "¡Forward Again!"),
                 ("what's the story", "(What's the Story)"), ("what's more", "(What's More)")]
        return rows.sorted { $0.key < $1.key }.map(\.name)
    }
}

/// A fake server: answers an aligned block of eight names and counts every request; past `limit` requests it answers
/// 429 (what a Magpie server's per-client minute allows).
struct FakeBlockServer: Sendable {
    let names: [String]
    let counter: ReadCounter
    var limit = Int.max
    var sendsTotal = true

    func blocks() -> LetterNameBlocks {
        let me = self
        return LetterNameBlocks { start in try await me.read(start) }
    }

    func read(_ start: Int) async throws -> LetterNameBlocks.Block {
        await counter.hit()
        if await counter.count > limit { throw URLError(.badServerResponse) }   // the 429
        let end = min(start + LetterNameBlocks.blockSize, names.count)
        return .init(names: start < end ? Array(names[start..<end]) : [], total: sendsTotal ? names.count : nil)
    }

    /// A page read of the letter's first rows (one request).
    func page() async throws {
        await counter.hit()
        if await counter.count > limit { throw URLError(.badServerResponse) }
    }
}

struct LetterSeekBudgetTests {
    static let songs = FakeSortedLibrary.names(count: 100_000)
    static let albums = FakeSortedLibrary.names(count: 20_000, articles: LetterIndex.navidromeArticles)
    /// What a Magpie server lets one client ask in a minute (web `requestsPerMinute`).
    static let proxyLimit = 1_200

    @MainActor
    static func cache(_ server: FakeBlockServer, songs: Bool) -> LetterPositionCache {
        let names = server.blocks()
        let articles = songs ? [] : LetterIndex.navidromeArticles
        return LetterPositionCache(key: .init(kind: songs ? "songs" : "albums", account: "", scope: "",
                                              total: songs ? server.names.count : nil), names: names) { rank in
            try await names.offset(forRank: rank, usesTotal: songs, ignoringArticles: articles)
        }
    }

    /// What round 44 did: one row a probe, the total again for every rank.
    static func legacyStarts(_ names: [String], articles: [String], total: Int?) async throws -> [Int: Int] {
        let at: @Sendable (Int) async throws -> String? = { $0 >= 0 && $0 < names.count ? names[$0] : nil }
        var out: [Int: Int] = [:]
        for rank in 1...27 {
            out[rank] = rank == 27
                ? try await LetterIndex.seekPastZ(total: total, ignoringArticles: articles, nameAt: at)
                : try await LetterIndex.seek(LetterIndex.letters[rank], total: total, ignoringArticles: articles, nameAt: at)
        }
        return out
    }

    @MainActor static func scan(_ cache: LetterPositionCache) async -> [Int: Int] {
        cache.scanAll()
        var out: [Int: Int] = [:]
        for rank in 1...27 { out[rank] = await cache.start(of: rank) }
        return out
    }

    // MARK: - The baseline

    /// The fixture is big enough to show the fault: round 44's single-row seeks (the total re-read per rank) over it cost
    /// 855 reads for the songs' scan and several times the new count for the albums', and a pressed letter about 60.
    @Test func theRoundFortyFourSeeksNeededFarMoreReads() async throws {
        for (names, articles, total, label) in [(Self.songs, [String](), Self.songs.count as Int?, "songs"),
                                                (Self.albums, LetterIndex.navidromeArticles, nil, "albums")] {
            let counter = ReadCounter()
            let at: @Sendable (Int) async throws -> String? = { i in
                await counter.hit()
                return i >= 0 && i < names.count ? names[i] : nil
            }
            for rank in 1...27 {
                if total != nil { await counter.hit() }   // the total, read again for every rank
                if rank == 27 { _ = try await LetterIndex.seekPastZ(total: total, ignoringArticles: articles, nameAt: at) }
                else { _ = try await LetterIndex.seek(LetterIndex.letters[rank], total: total, ignoringArticles: articles, nameAt: at) }
            }
            let scan = await counter.count
            print("LF legacy \(label) scan reads:", scan)
            #expect(scan > 400)
        }
        let counter = ReadCounter()
        let at: @Sendable (Int) async throws -> String? = { i in
            await counter.hit()
            return i >= 0 && i < Self.songs.count ? Self.songs[i] : nil
        }
        for rank in LetterPositions.seekRanks(for: "M") {
            await counter.hit()
            _ = try await LetterIndex.seek(LetterIndex.letters[rank], total: Self.songs.count, nameAt: at)
        }
        print("LF legacy pressed M (songs) reads:", await counter.count)
    }

    // MARK: - The scan

    /// Measured before the fix (one row a probe): 855 reads for this library.
    @Test func songScanReadsFewBlocksAndFindsTheSameStarts() async throws {
        let counter = ReadCounter()
        let server = FakeBlockServer(names: Self.songs, counter: counter)
        let found = await Self.scan(await Self.cache(server, songs: true))
        let reads = await counter.count
        print("LF songs scan reads:", reads)
        #expect(reads <= 400, "scan of 27 letter starts over 100,000 songs read \(reads) times")
        let expected = try await Self.legacyStarts(Self.songs, articles: [], total: Self.songs.count)
        #expect(found == expected.mapValues { Optional($0) })
    }

    @Test func albumScanWithoutATotalReadsFewBlocksAndFindsTheSameStarts() async throws {
        let counter = ReadCounter()
        let server = FakeBlockServer(names: Self.albums, counter: counter, sendsTotal: false)
        let found = await Self.scan(await Self.cache(server, songs: false))
        let reads = await counter.count
        print("LF albums scan reads:", reads)
        #expect(reads <= 400, "scan of 27 letter starts over 20,000 albums read \(reads) times")
        let expected = try await Self.legacyStarts(Self.albums, articles: LetterIndex.navidromeArticles, total: nil)
        #expect(found == expected.mapValues { Optional($0) })
    }

    @Test func songsWithoutATotalHeaderStillScanWithinBudget() async throws {
        let counter = ReadCounter()
        let server = FakeBlockServer(names: Self.songs, counter: counter, sendsTotal: false)
        let found = await Self.scan(await Self.cache(server, songs: true))
        #expect(found.values.allSatisfy { $0 != nil })
        #expect(await counter.count <= 500)
    }

    // MARK: - A pressed letter

    /// Measured before the fix: a letter's two seeks read about 60 single rows. Now at most a few dozen block reads.
    @Test(arguments: [("M", true), ("#", true), ("Z", true), ("M", false), ("A", false)])
    func aPressedLetterIsAnsweredInAFewReads(letter: String, songs: Bool) async throws {
        let counter = ReadCounter()
        let names = songs ? Self.songs : Self.albums
        let server = FakeBlockServer(names: names, counter: counter, sendsTotal: songs)
        let cache = await Self.cache(server, songs: songs)
        for rank in LetterPositions.seekRanks(for: letter) { _ = await cache.start(of: rank) }
        let reads = await counter.count
        print("LF pressed \(letter) (\(songs ? "songs" : "albums")) reads:", reads)
        #expect(reads <= 40, "letter \(letter) read \(reads) times before its first page")
    }

    // MARK: - The proxy's limit

    @Test(arguments: [true, false])
    func aScanAndAPressedLetterNeverMeetTheProxyLimit(songs: Bool) async throws {
        let counter = ReadCounter()
        let names = songs ? Self.songs : Self.albums
        let server = FakeBlockServer(names: names, counter: counter, limit: Self.proxyLimit, sendsTotal: songs)
        let cache = await Self.cache(server, songs: songs)
        // The pressed letter goes first while the scan runs, then its page, then every other letter pressed in turn.
        await cache.scanAll()
        var all: [Int: Int?] = [:]
        for letter in LetterIndex.letters {
            let ranks = LetterPositions.seekRanks(for: letter)
            for rank in ranks { all[rank] = await cache.start(of: rank) }
            try await server.page()
        }
        #expect(all.values.allSatisfy { $0 != nil }, "a seek was refused: the proxy answered 429")
        #expect(await counter.count <= Self.proxyLimit / 2)
    }

    // MARK: - Sharing

    @Test func aSecondSeekOfTheSameListReadsNothing() async throws {
        let counter = ReadCounter()
        let server = FakeBlockServer(names: Self.songs, counter: counter)
        let names = server.blocks()
        let first = try await names.offset(forRank: 14, usesTotal: true)
        let after = await counter.count
        #expect(try await names.offset(forRank: 14, usesTotal: true) == first)
        #expect(try await names.total() == Self.songs.count)
        #expect(await counter.count == after)
    }

    @Test func twoSeeksWantingTheSameBlockShareOneRequest() async throws {
        let counter = ReadCounter()
        let server = FakeBlockServer(names: Self.songs, counter: counter)
        let names = server.blocks()
        async let a = names.name(at: 3)
        async let b = names.name(at: 5)
        async let c = names.name(at: 7)
        _ = try await (a, b, c)
        #expect(await counter.count == 1)
        #expect(try await names.name(at: 8) == Self.songs[8])
        #expect(await counter.count == 2)
    }

    @Test func pastTheEndAndBeforeTheStartAreNil() async throws {
        let counter = ReadCounter()
        let tiny = ["Abba", "Beck", "Cher"]
        let names = FakeBlockServer(names: tiny, counter: counter).blocks()
        #expect(try await names.name(at: 2) == "Cher")
        #expect(try await names.name(at: 3) == nil)   // the short block is the end
        #expect(try await names.name(at: 800) == nil)
        #expect(try await names.name(at: -1) == nil)
        #expect(try await names.total() == 3)
    }

    @Test func aFailedReadIsNotKeptAndTheNextQuestionAsksAgain() async throws {
        let counter = ReadCounter()
        let names = LetterNameBlocks { start in
            await counter.hit()
            if await counter.count == 1 { throw URLError(.timedOut) }
            return .init(names: ["A", "B"], total: 2)
        }
        await #expect(throws: URLError.self) { try await names.name(at: 0) }
        #expect(try await names.name(at: 1) == "B")
        #expect(await counter.count == 2)
    }

    @Test func theKeptBlocksAreBounded() async throws {
        let counter = ReadCounter()
        let server = FakeBlockServer(names: Self.songs, counter: counter)
        let me = server
        let names = LetterNameBlocks(limit: 4) { start in try await me.read(start) }
        for block in 0..<10 { _ = try await names.name(at: block * 8) }
        #expect(await counter.count == 10)
        _ = try await names.name(at: 0)   // the oldest was dropped: read again
        #expect(await counter.count == 11)
        _ = try await names.name(at: 9 * 8)
        #expect(await counter.count == 11)
    }

    @Test func forgetThrowsEveryNameAway() async throws {
        let counter = ReadCounter()
        let names = FakeBlockServer(names: Self.songs, counter: counter).blocks()
        _ = try await names.name(at: 0)
        names.forget()
        _ = try await names.name(at: 0)
        #expect(await counter.count == 2)
        #expect(try await names.total() == Self.songs.count)
    }

    /// D697: a straggler's re-find forgets that letter's starts, and now the names they were read from too.
    @MainActor @Test func aStragglerForgetClearsTheNamesToo() async throws {
        let counter = ReadCounter()
        let server = FakeBlockServer(names: Self.songs, counter: counter)
        let cache = Self.cache(server, songs: true)
        for rank in LetterPositions.seekRanks(for: "F") { _ = await cache.start(of: rank) }
        let before = await counter.count
        #expect(cache.forgetStarts(for: "F"))
        for rank in LetterPositions.seekRanks(for: "F") { _ = await cache.start(of: rank) }
        #expect(await counter.count > before, "the names were kept past the forget")
    }

    @MainActor @Test func theStoreSharesNamesPerListAndRenewsThemWithTheCaches() async throws {
        var clock = Date(timeIntervalSince1970: 0)
        let store = LetterPositionStore(limit: 8, lifetime: 300, now: { clock })
        let key = LetterPositionCache.Key(kind: "songs", account: "a", scope: "1", total: 10)
        var made = 0
        let make = { made += 1; return LetterNameBlocks { _ in .init(names: [], total: nil) } }
        let one = store.names(for: key, make: make)
        var other = key; other.total = 99
        #expect(store.names(for: other, make: make) === one)   // the same list, another length: the same names
        var account = key; account.account = "b"
        #expect(store.names(for: account, make: make) !== one)
        clock = Date(timeIntervalSince1970: 301)
        #expect(store.names(for: key, make: make) !== one)
        store.removeAll()
        #expect(store.names(for: key, make: make) !== one)
        #expect(made == 4)
    }

    // MARK: - Fix round 1

    /// I1: a rescan that changes the library's length must not leave the old names under the new positions.
    @MainActor @Test func aChangedTotalNeverReadsTheOldNames() async throws {
        let box = LibraryBox(Self.songs)
        let counter = ReadCounter()
        let store = LetterPositionStore()
        func cache(total: Int) -> LetterPositionCache {
            let key = LetterPositionCache.Key(kind: "songs", account: "a", scope: "", total: total)
            let names = store.names(for: key) {
                LetterNameBlocks { start in
                    await counter.hit()
                    let all = box.names
                    let end = min(start + 8, all.count)
                    return .init(names: start < end ? Array(all[start..<end]) : [], total: all.count)
                }
            }
            return store.cache(for: key) {
                LetterPositionCache(key: key, names: names) { rank in try await names.offset(forRank: rank, usesTotal: true) }
            }
        }
        let before = await Self.scan(cache(total: Self.songs.count))
        // The library gains 500 songs filed under "A": every later letter's start moves.
        let grown = Array(Self.songs.prefix(10)) + (0..<500).map { "Aaa new \($0)" } + Array(Self.songs.dropFirst(10))
        box.names = grown.sorted { $0.lowercased() < $1.lowercased() }
        let after = await Self.scan(cache(total: grown.count))
        let expected = try await Self.legacyStarts(box.names, articles: [], total: box.names.count)
        #expect(after == expected.mapValues { Optional($0) }, "starts read from names of the old library")
        #expect(after != before)
    }

    @Test func anEmptyListSeeksToTheStart() async throws {
        let names = FakeBlockServer(names: [], counter: ReadCounter()).blocks()
        for rank in 0...27 { #expect(try await names.offset(forRank: rank, usesTotal: true) == 0) }
        #expect(try await names.total() == 0)
        let none = FakeBlockServer(names: [], counter: ReadCounter(), sendsTotal: false).blocks()
        for rank in [1, 14, 27] { #expect(try await none.offset(forRank: rank, usesTotal: false) == 0) }
    }

    @Test func aHostileOrMissingTotalNeverTrapsAndFindsTheRight() async throws {
        let small = ["1 up", "Abba", "Beck", "Cher", "Dido", "Zed"]
        for hostile in [Int.max, Int.max - 3, -5, 0] {
            let names = LetterNameBlocks { start in
                .init(names: start < small.count ? Array(small[start..<min(start + 8, small.count)]) : [], total: hostile)
            }
            let found = try await names.offset(forRank: 3, usesTotal: true)
            // A header that can't be a length is treated as an empty list (0), so the answer is somewhere in the list.
            #expect((0...small.count).contains(found), "total \(hostile)")
            if hostile > 0 { #expect(found == 3, "total \(hostile): C starts at Cher") }
        }
        let nilTotal = FakeBlockServer(names: small, counter: ReadCounter(), sendsTotal: false).blocks()
        #expect(try await nilTotal.offset(forRank: 3, usesTotal: true) == 3)   // no header: it gallops
        #expect(try await nilTotal.offset(forRank: 27, usesTotal: true) == small.count)
    }

    /// Fix round 2 (N1): a fresh block read through a caller that doesn't know the length (a jump by letter, the car)
    /// after a rescan must not leave the older blocks beside the new length.
    @Test func aFreshBlockWithANewTotalDropsTheOlderBlocks() async throws {
        let box = LibraryBox(Self.songs)
        let names = LetterNameBlocks { start in
            let all = box.names
            let end = min(start + 8, all.count)
            return .init(names: start < end ? Array(all[start..<end]) : [], total: all.count)
        }
        #expect(try await names.name(at: 0) == Self.songs[0])
        box.names = ["Aaa first"] + Self.songs   // a rescan: one more song at the very start
        _ = try await names.name(at: 800)         // a new block through a nil-total caller
        #expect(names.knownTotal == Self.songs.count + 1)
        #expect(try await names.name(at: 0) == "Aaa first", "block 0 is from before the rescan")
        #expect(try await names.name(at: 1) == Self.songs[0])
    }
}

final class LibraryBox: @unchecked Sendable {
    var names: [String]
    init(_ names: [String]) { self.names = names }
}
