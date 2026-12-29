import Foundation
import Observation

/// Round 47 A1 (owner, 2026-12-29: "you move to the position that has that letter then you can scroll up or down in the
/// alphabet"; D719, D721, D722): a server-paged A–Z list (Songs, Albums on the phone and the TV) as one window of the
/// server's offsets that a letter jumps into. Nothing is filtered.
///
/// - A letter's start comes from the kept positions (`LetterPositionCache`, D697; "#" is 0, "~" is what sorts after Z).
///   Inside the window it lands with no read; otherwise the window **restarts at the start**, so the letter's first row
///   is the window's first row and the list lands at its top: no estimate, no "about n rows in" (D700's causes).
/// - Earlier pages are read as the listener scrolls up (`loadEarlier`, `prepended` says what to keep in place), later
///   ones as they scroll down (`loadMore`). No button.
/// - The latest letter wins: a newer jump drops an older one's answer. A failed jump leaves the list where it was.
/// - Positions kept from before a rescan (D722): a jump that lands on an earlier letter's row finds that letter's starts
///   again once, and never lands before its letter (D425); a later letter's row is fine (the server's stragglers).
@MainActor @Observable public final class LetterWindow<Item: Sendable> {
    public enum Phase: Equatable, Sendable { case idle, loading, loaded, failed }

    /// The row to put at the top after a jump; the token changes every time, so the same row can be asked for twice.
    public struct Landing: Equatable, Sendable {
        public var id: String
        public var token: Int
    }

    /// Rows read above the window: how many, the row that was first (keep it where it is on screen), and a token.
    public struct Prepend: Equatable, Sendable {
        public var count: Int
        public var anchorId: String
        public var token: Int
    }

    public private(set) var items: [Item] = []
    /// The server offset of the first row held, and of the next read forwards.
    public private(set) var windowStart = 0
    public private(set) var windowEnd = 0
    public private(set) var atStart = true
    public private(set) var atEnd = false
    /// The first page's state (`load`).
    public private(set) var phase: Phase = .idle
    public private(set) var failure: (any Error)?
    /// The letter being read, for "Loading B…" (nil while nothing is read for a letter).
    public private(set) var jumping: String?
    public private(set) var jumpFailure: (any Error)?
    public private(set) var landing: Landing?
    public private(set) var prepended: Prepend?
    public private(set) var loadingMore = false
    public private(set) var loadingEarlier = false
    public private(set) var moreFailure: (any Error)?
    public private(set) var earlierFailure: (any Error)?
    /// The whole list's length, when a read said it (or the positions were kept for it).
    public private(set) var total: Int?
    /// The held rows' runs of one letter for the bar and its headers (`splitPastZ`: the bottom run is "~").
    public private(set) var sections: [LetterIndex.Section] = []

    public let pageSize: Int
    public let articles: [String]
    /// Round 47 A2 fix round 1 (controller ruling I1; D721's fallback): a jump opens its window one page before the
    /// letter (the phone's lists), so the letter's row has a page above it and nothing is read above the rows on screen
    /// straight after a jump. Off by default (the Apple TV's window, D729–D731, is unchanged).
    public let leadPage: Bool
    @ObservationIgnored private let cache: LetterPositionCache
    @ObservationIgnored private let name: (Item) -> String
    @ObservationIgnored private let id: (Item) -> String
    @ObservationIgnored private let read: (Int) async throws -> LetterPage<Item>
    /// Bumped by every jump, load and suspend: an older jump's answer is dropped.
    @ObservationIgnored private var token = 0
    /// Bumped whenever the window starts again: a page read for the old window is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var tokens = 0
    /// The running jump (a load or a suspend cancels it).
    @ObservationIgnored private var jumpTask: Task<Void, Never>?
    /// Fix round 1 (I1): the first page read again by `resume`, kept apart from the jump so `load` never cancels itself.
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var suspended = false
    /// Round 47 A2: `recover` asked for a fresh read: the old window's rows don't count as holding any offset.
    @ObservationIgnored private var mustRead = false
    /// Round 47 A4 (A2 re-review m1; D728): the window's start when it opened at a letter alone because the page before
    /// came back short (the list shrank above it). Reading it again would come back short again, so a jump to a row of
    /// this window's first page lands with no read (`tooNearTheTop`). Any new window forgets it.
    @ObservationIgnored private var shortLeadStart: Int?

    /// A read before the window answered fewer rows than lie between it and the window (fix round 1, M1).
    public struct ShortRead: Error, Equatable, Sendable {}

    public init(pageSize: Int, articles: [String], cache: LetterPositionCache,
                name: @escaping (Item) -> String, id: @escaping (Item) -> String, leadPage: Bool = false,
                read: @escaping (Int) async throws -> LetterPage<Item>) {
        self.pageSize = max(1, pageSize); self.articles = articles; self.cache = cache; self.leadPage = leadPage
        self.name = name; self.id = id; self.read = read
        self.total = cache.key.total
    }

    /// The window from the top of the list. When the first page shows, every letter's start is looked for in the
    /// background (D697), so a pressed letter is usually known before the finger lands.
    ///
    /// A jump pressed meanwhile doesn't drop this page: only a window that started again does (the jump's own page), so
    /// a jump that fails still leaves the first page showing, never "loading" for ever.
    public func load() async {
        token += 1; generation += 1
        let gen = generation
        jumpTask?.cancel(); jumpTask = nil   // fix round 1 (I1): only a jump, never this load's own task
        jumping = nil
        loadingMore = false; loadingEarlier = false   // fix round 1 (M2): a read for the old window can't block the next
        moreFailure = nil; earlierFailure = nil   // A3 fix round 1 (I1): starting over leaves no failure nothing can clear
        shortLeadStart = nil
        phase = .loading; failure = nil
        do {
            let page = try await read(0)
            guard gen == generation else { return }
            mustRead = false
            apply(page, at: 0)
            phase = .loaded
            if !suspended { cache.scanAll() }
        } catch {
            guard gen == generation else { return }
            failure = error; phase = .failed
        }
    }

    /// Looks for every letter's start in the background (`load` does this after its first page).
    public func startScanning() { cache.scanAll() }

    /// Jumps to `letter` ("#", "A"…"Z", "~"). A start already known and inside the window lands at once, with no read.
    @discardableResult
    public func jump(to letter: String) -> Task<Void, Never> {
        mustRead = false   // A2 fix round 1 (M1): a newer jump replaces a recover's forced read
        return begin(letter)
    }

    /// The jump itself, for `jump(to:)` and `recover(at:)` (which differ only in `mustRead`). Round 47 A4 (A2 re-review
    /// m3): the unused `forced` parameter is gone.
    private func begin(_ letter: String) -> Task<Void, Never> {
        token += 1
        let mine = token
        jumpTask?.cancel(); jumpTask = nil
        jumpFailure = nil
        guard let rank = LetterIndex.barLetters.firstIndex(of: letter) else {
            jumping = nil
            jumpFailure = URLError(.badURL)   // never "Loading…" for ever (a mark the bar doesn't have)
            return Task {}
        }
        let known = rank == 0 ? 0 : cache.starts[rank]
        if let known, let index = held(known), !stale(index, rank: rank), !tooNearTheTop(index) {
            jumping = nil
            land(on: index)
            return Task {}
        }
        jumping = letter
        let work = Task { await self.run(letter, rank: rank, mine) }
        jumpTask = work
        return work
    }

    /// Round 47 A2 (controller ruling, 2026-12-29): Try again after a read before the window came back short
    /// (`ShortRead`: the list shrank under the window, so reading the same range again would come back short again, and a
    /// plain jump to the top row's letter lands on the window's own row with no read). The letter's starts are found
    /// again (once per cache, as D722) and the window restarts there with a read, so the list is never left stuck above
    /// its first row.
    @discardableResult
    public func recover(at letter: String) -> Task<Void, Never> {
        cache.forgetStarts(for: letter)
        mustRead = true
        return begin(letter)
    }

    /// The next page forwards, when the last row appears. Not at the end, during a jump, or while one is reading.
    public func loadMore() async {
        guard !atEnd, !loadingMore, jumping == nil, phase == .loaded else { return }
        let gen = generation
        loadingMore = true; moreFailure = nil
        defer { if gen == generation { loadingMore = false } }
        do {
            let page = try await read(windowEnd)
            guard gen == generation else { return }
            let known = Set(items.map(id))
            setItems(items + page.items.filter { !known.contains(id($0)) })
            windowEnd = page.next
            atEnd = page.end || page.items.isEmpty
            total = page.total ?? total
        } catch {
            guard gen == generation else { return }
            moreFailure = error
        }
    }

    /// The page before the window, when its first row appears: only rows before `windowStart` (a read from there can run
    /// past it), none twice. Not at the top, during a jump, or while one is reading.
    ///
    /// Fix round 1 (M1): the window stays one run of offsets. A read that comes back short of `windowStart` (the list
    /// shrank under us) isn't glued on with a hole between: nothing is added, `earlierFailure` says so, and the next
    /// scroll up reads again. `windowStart` moves by exactly the rows added, and the top is reached only when the read
    /// started at offset 0.
    public func loadEarlier() async {
        guard !atStart, !loadingEarlier, jumping == nil, phase == .loaded, let first = items.first else { return }
        let gen = generation
        loadingEarlier = true; earlierFailure = nil
        defer { if gen == generation { loadingEarlier = false } }
        let start = max(0, windowStart - pageSize)
        do {
            let page = try await read(start)
            guard gen == generation else { return }
            let gap = windowStart - start
            guard page.items.count >= gap else { earlierFailure = ShortRead(); return }
            let known = Set(items.map(id))
            var seen = Set<String>()
            let before = page.items.prefix(gap).filter {
                let key = id($0)
                return !known.contains(key) && seen.insert(key).inserted
            }
            setItems(Array(before) + items)
            windowStart -= before.count
            atStart = start == 0
            total = page.total ?? total
            tokens += 1
            prepended = Prepend(count: before.count, anchorId: id(first), token: tokens)
        } catch {
            guard gen == generation else { return }
            earlierFailure = error
        }
    }

    /// The screen went away (an item opened, another tab): stop the seeks, a jump and any page read; keep the rows.
    public func suspend() {
        suspended = true
        cache.cancel()
        token += 1; generation += 1
        jumpTask?.cancel(); jumpTask = nil
        loadTask?.cancel(); loadTask = nil
        jumping = nil
        mustRead = false   // A2 fix round 1 (M1): a recover cut off by leaving forces nothing later
        loadingMore = false; loadingEarlier = false
        if phase == .loading { phase = .idle }
    }

    /// The screen is back: the scan runs again (it was cut off), and a first page still missing is read again. The list
    /// stays where it was (a jump cut off by leaving isn't run again).
    public func resume() {
        guard suspended else { return }
        suspended = false
        cache.scanAll()
        if phase == .idle { loadTask = Task { await self.load() } }
    }

    // MARK: - The jump

    private func run(_ letter: String, rank: Int, _ mine: Int) async {
        defer { if mine == token { jumping = nil } }
        var refound = false
        while true {
            let offset: Int?
            if rank == 0 { offset = 0 } else { offset = await cache.start(of: rank) }
            guard mine == token, !Task.isCancelled else { return }
            guard let offset else { jumpFailure = URLError(.cannotFindHost); mustRead = false; return }
            let index: Int?
            do { index = try await reach(offset, mine) } catch {
                guard mine == token, !Task.isCancelled else { return }
                jumpFailure = error
                mustRead = false   // A2 fix round 1 (M1): a failed recover forces nothing later
                return
            }
            guard mine == token, !Task.isCancelled else { return }
            guard let index else { return }   // an empty list: nothing to land on
            // D722: an earlier letter's row at the start means the positions moved: find them again, once.
            if stale(index, rank: rank), !refound, cache.forgetStarts(for: letter) {
                refound = true
                continue
            }
            land(on: stale(index, rank: rank) ? firstAtOrAfter(rank, from: index) : index)
            return
        }
    }

    /// Makes the window hold `offset` and answers its row's index; nil for an empty list. Past the end (a letter with
    /// nothing at or after it), the last row.
    private func reach(_ offset: Int, _ mine: Int) async throws -> Int? {
        let total = self.total
        if let total, offset >= total { return try await reachLast(total: total, mine) }
        if let index = held(offset), !tooNearTheTop(index) { return index }
        if !mustRead, atEnd, phase == .loaded, offset >= windowEnd, !items.isEmpty, total == nil || windowEnd >= (total ?? 0) {
            return items.count - 1
        }
        // A2 fix round 1 (D721's fallback): the page before the letter too, so the window opens a page above it. Round 47
        // A4 (A2 re-review m2): both offsets are known, so the page before is asked for alongside the letter's (asked
        // first), making a known letter about one round trip. A newer jump, a failed letter page or an empty one drops it.
        let leadStart = max(0, offset - pageSize)
        let leadRead: Task<LetterPage<Item>?, Never>? = leadPage && offset > 0
            ? Task { try? await self.read(leadStart) } : nil
        defer { leadRead?.cancel() }
        let page = try await read(offset)
        guard mine == token, !Task.isCancelled else { return nil }
        if page.items.isEmpty, offset > 0 {
            return try await reachLast(total: page.total ?? max(offset, 1), mine)
        }
        guard let leadRead, let first = page.items.first else {
            restart(with: page, at: offset)
            return items.isEmpty ? nil : 0
        }
        let lead = await leadRead.value
        guard mine == token, !Task.isCancelled else { return nil }
        let gap = offset - leadStart
        guard let lead, lead.items.count >= gap else {   // it failed, or the list shrank: the letter's page alone
            restart(with: page, at: offset)
            if lead != nil { shortLeadStart = offset }   // A4 (m1): short; a second tap of the letter lands, no read
            return items.isEmpty ? nil : 0
        }
        restart(with: LetterPage(items: Array(lead.items.prefix(gap)) + page.items, next: page.next, end: page.end,
                                 total: page.total ?? lead.total), at: leadStart)
        return items.firstIndex { id($0) == id(first) } ?? 0
    }

    /// With the lead page, a held row in the window's first page (and the window not at the list's top) has too little
    /// above it: the jump opens a fresh window a page above it instead, so nothing is read above the rows on screen.
    /// Round 47 A4 (m1): not in a window that opened at its letter because the page before came back short.
    private func tooNearTheTop(_ index: Int) -> Bool {
        leadPage && !atStart && index < pageSize && windowStart != shortLeadStart
    }

    /// The last page (the window already holds it when it reaches the end).
    private func reachLast(total: Int, _ mine: Int) async throws -> Int? {
        if !mustRead, atEnd, phase == .loaded, !items.isEmpty, windowEnd >= total { return items.count - 1 }
        let start = max(0, total - pageSize)
        let page = try await read(start)
        guard mine == token, !Task.isCancelled else { return nil }
        // Nothing there either (the list shrank under us): the list never empties; its own last row.
        guard !page.items.isEmpty else { return items.isEmpty ? nil : items.count - 1 }
        restart(with: page, at: start)
        return items.isEmpty ? nil : items.count - 1
    }

    /// The index of `offset` among the held rows, when the window holds it.
    private func held(_ offset: Int) -> Int? {
        guard !mustRead, phase == .loaded, offset >= windowStart, offset < windowEnd else { return nil }
        let index = offset - windowStart
        return index < items.count ? index : nil
    }

    /// The row at `index` files under a letter before `rank` (positions kept from before the server's order moved).
    private func stale(_ index: Int, rank: Int) -> Bool {
        rank > 0 && LetterIndex.rank(name(items[index]), articles) < rank
    }

    /// The first held row from `index` on that files at or after `rank`; `index` itself when there is none.
    private func firstAtOrAfter(_ rank: Int, from index: Int) -> Int {
        items[index...].firstIndex { LetterIndex.rank(name($0), articles) >= rank } ?? index
    }

    private func land(on index: Int) {
        tokens += 1
        landing = Landing(id: id(items[index]), token: tokens)
    }

    // MARK: - The window

    private func restart(with page: LetterPage<Item>, at offset: Int) {
        generation += 1
        mustRead = false
        shortLeadStart = nil
        loadingMore = false; loadingEarlier = false
        moreFailure = nil; earlierFailure = nil
        prepended = nil
        apply(page, at: offset)
        phase = .loaded
        if !suspended { cache.scanAll() }   // a jump before the first page answered: the scan still runs
    }

    private func apply(_ page: LetterPage<Item>, at offset: Int) {
        var seen = Set<String>()
        setItems(page.items.filter { seen.insert(id($0)).inserted })
        windowStart = offset
        windowEnd = page.next
        atStart = offset == 0
        atEnd = page.end || page.items.isEmpty
        total = page.total ?? total
    }

    private func setItems(_ list: [Item]) {
        items = list
        sections = LetterIndex.sections(list, ignoringArticles: articles, splitPastZ: true, name: name)
    }
}
