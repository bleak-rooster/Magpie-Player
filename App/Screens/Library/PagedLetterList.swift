import MagpieCore
import Search
import SwiftUI

/// One read of a server-paged list: the items from `offset`, where the next read starts, and whether that was the end.
struct PagedRead<Item> {
    var items: [Item]
    var next: Int
    var end: Bool
    /// Round 44 L1 (D697): how many items the whole list has, when the read says (songs do).
    var total: Int?
}

extension PagedRead: Sendable where Item: Sendable {}

/// Round 44 L1 fix round 1 (M7): the Library screens no longer jump with this (a letter filters, `PagedLetterFilter`, D696–D698);
/// the car's paged lists and their tests still do, so it stays.
///
/// A server-paged A–Z list (Library › Songs and Albums) as a window of server offsets, so the letter index (P2) can
/// jump anywhere without reading everything before it:
/// - a letter already loaded scrolls there;
/// - otherwise the server's sort is searched for the letter's first offset (`LetterIndex.seek`): a few pages ahead
///   pages forward; further, or before the window, loads from that offset, with "Show earlier" at the top.
@MainActor @Observable final class PagedLetterList<Item> {
    private(set) var items: Loadable<[Item]> = .loading
    /// The server offset of the first loaded item, and of the next read.
    private(set) var windowStart = 0
    private(set) var windowEnd = 0
    private(set) var exhausted = false
    /// Round 44 L1 (D697): the whole list's length, when a read gave it: what a letter-start cache is keyed by.
    private(set) var total: Int?
    private(set) var loadingMore = false
    private(set) var loadingEarlier = false
    private(set) var moreError: String?
    /// A letter is being looked for on the server.
    private(set) var seeking = false
    /// The item to scroll to (with a token, so the same item can be asked for twice).
    private(set) var scrollRequest: ScrollRequest?

    struct ScrollRequest: Equatable {
        var id: String
        var token: Int
    }

    let pageSize: Int
    /// The articles the server's sort drops (artists and albums), so sections match its order.
    let articles: [String]
    @ObservationIgnored private let name: (Item) -> String
    @ObservationIgnored private let id: (Item) -> String
    @ObservationIgnored private let read: (Int) async throws -> PagedRead<Item>
    @ObservationIgnored private let seek: (String) async throws -> Int
    /// Bumped when the window starts again, so a read still in flight for the old window is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var tokens = 0

    init(pageSize: Int, articles: [String] = [], name: @escaping (Item) -> String, id: @escaping (Item) -> String,
         read: @escaping (Int) async throws -> PagedRead<Item>, seek: @escaping (String) async throws -> Int) {
        self.pageSize = pageSize; self.articles = articles
        self.name = name; self.id = id; self.read = read; self.seek = seek
    }

    /// The loaded items' runs of one letter, kept with the items (not refolded on every view update).
    private(set) var sections: [LetterIndex.Section] = []
    /// A letter picked while a seek runs: the latest one is jumped to when it ends (I2).
    @ObservationIgnored private var pendingLetter: String?

    private func setItems(_ list: [Item]) {
        items = .loaded(list)
        sections = LetterIndex.sections(list, ignoringArticles: articles, name: name)
    }

    /// Letters the index shows in full: all of them until the list is known to the end, then the ones it has.
    var availableLetters: Set<String> {
        exhausted && windowStart == 0 ? Set(sections.map(\.key)) : Set(LetterIndex.letters)
    }

    /// Loads the window from `offset` (0: the top of the list).
    func load(from offset: Int = 0) async {
        generation += 1
        let mine = generation
        do {
            let page = try await read(offset)
            guard mine == generation else { return }
            apply(page, at: offset)
        } catch {
            guard mine == generation else { return }
            if items.value == nil || offset == 0 { items = .failed(BrowseErrorCopy.message(for: error)) }
            else { moreError = BrowseErrorCopy.message(for: error) }
        }
    }

    /// The next page, when the last row appears.
    func loadMore() async {
        guard !exhausted, !loadingMore, let current = items.value else { return }
        let mine = generation
        loadingMore = true
        moreError = nil
        defer { loadingMore = false }
        do {
            let page = try await read(windowEnd)
            guard mine == generation else { return }
            windowEnd = page.next
            exhausted = page.end
            let known = Set(current.map(id))
            setItems(current + page.items.filter { !known.contains(id($0)) })
        } catch {
            guard mine == generation else { return }
            moreError = BrowseErrorCopy.message(for: error)
        }
    }

    /// The page before the window ("Show earlier"), keeping the first row in view.
    func loadEarlier() async {
        guard windowStart > 0, !loadingEarlier, let current = items.value, let first = current.first else { return }
        let mine = generation
        loadingEarlier = true
        defer { loadingEarlier = false }
        let start = max(0, windowStart - pageSize)
        guard let page = try? await read(start), mine == generation else { return }
        let known = Set(current.map(id))
        // Only rows before the window: a page read from `start` can run past `windowStart`.
        let before = page.items.prefix(max(0, windowStart - start)).filter { !known.contains(id($0)) }
        windowStart = start
        setItems(Array(before) + current)
        scroll(to: first)
    }

    private func apply(_ page: PagedRead<Item>, at offset: Int) {
        windowStart = offset
        windowEnd = page.next
        exhausted = page.end
        total = page.total ?? total
        moreError = nil
        setItems(dedupe(page.items))
    }

    /// The letter index picked `letter`. One seek at a time: a letter picked meanwhile (the end of a drag, a VoiceOver
    /// swipe) replaces any earlier one still waiting, and is jumped to when the running seek ends (I2). Returns the
    /// task of a new jump, or nil when the letter joined the running one: the screen keeps the task to cancel it (N3).
    @discardableResult
    func startJump(to letter: String) -> Task<Void, Never>? {
        guard !seeking else { pendingLetter = letter; return nil }
        seeking = true   // synchronously, so a pick right after joins this jump
        return Task { await self.runJumps(from: letter) }
    }

    /// `startJump`, waiting for the jump (or returning at once when the letter joined a running one).
    func jump(to letter: String) async {
        await startJump(to: letter)?.value
    }

    private func runJumps(from letter: String) async {
        defer { seeking = false; pendingLetter = nil }
        var next: String? = letter
        while let current = next, !Task.isCancelled {
            pendingLetter = nil
            await jumpOnce(to: current)
            next = pendingLetter
        }
    }

    private func jumpOnce(to letter: String) async {
        guard let current = items.value, !current.isEmpty else { return }
        if let i = LetterIndex.loadedTarget(letter, sections: sections, windowStart: windowStart, complete: exhausted) {
            return scroll(to: current[i])
        }
        guard let offset = try? await seek(letter), !Task.isCancelled else { return }
        switch LetterIndex.move(toOffset: offset, windowStart: windowStart, windowEnd: windowEnd,
                                forwardLimit: pageSize * 3) {
        case .scroll(let n):
            await land(letter, near: n)
        case .pageForward(let target):
            for _ in 0..<5 where windowEnd <= target && !exhausted && moreError == nil {
                if loadingMore { try? await Task.sleep(for: .milliseconds(50)) } else { await loadMore() }
            }
            await land(letter, near: target - windowStart)
        case .restart(let target):
            if exhausted, windowStart == 0, target >= windowEnd, let last = current.last { return scroll(to: last) }
            await restart(at: target, letter: letter)
        }
    }

    /// Round 30 F fix round 1 (owner item 13, 2026-11-30; M1, D425): the letter's run, read on a few pages when it
    /// isn't loaded yet, so a jump lands on the letter rather than on whatever row the server's offset pointed at.
    private func land(_ letter: String, near n: Int) async {
        for _ in 0..<3 where !Task.isCancelled && !exhausted && moreError == nil && !loadingMore
            && LetterIndex.loadedTarget(letter, sections: sections, windowStart: windowStart, complete: false) == nil {
            await loadMore()
        }
        scrollNear(n, letter: letter)
    }

    /// Loads the window from `offset` and shows its first item. Past the end (a letter after the last name: the seek
    /// gives the list's end) it loads the last page instead and shows the last item, so the list never empties (I1).
    /// Fix round 1 (D425): a window that doesn't start on the letter lands on the letter (or the next one) in it.
    private func restart(at offset: Int, letter: String) async {
        generation += 1
        let mine = generation
        guard var page = try? await read(offset), mine == generation else { return }
        var start = offset
        if page.items.isEmpty, offset > 0 {
            start = max(0, offset - pageSize)
            guard let last = try? await read(start), mine == generation, !last.items.isEmpty else { return }
            page = last
            apply(page, at: start)
            if let item = items.value?.last { scroll(to: item) }
            return
        }
        guard !page.items.isEmpty else { return }
        apply(page, at: start)
        if sections.first?.key == letter, let first = items.value?.first { return scroll(to: first) }
        await land(letter, near: 0)
    }

    /// The letter's first loaded run when it has one. Else (fix round 1, D425: never an earlier letter, which showed the
    /// "#" rows) the first loaded run at or after about `n` rows in that is filed under a later letter; else the last
    /// row. "#" itself goes about `n` rows in, as before.
    private func scrollNear(_ n: Int, letter: String) {
        guard let current = items.value, !current.isEmpty else { return }
        if let i = LetterIndex.loadedTarget(letter, sections: sections, windowStart: windowStart, complete: false) {
            return scroll(to: current[i])
        }
        let near = min(max(n, 0), current.count - 1)
        guard letter != "#", let wanted = LetterIndex.letters.firstIndex(of: letter) else {
            return scroll(to: current[near])
        }
        let later = sections.first { run in
            run.range.upperBound > near && run.key != "#" && (LetterIndex.letters.firstIndex(of: run.key) ?? 0) >= wanted
        }
        if let later { return scroll(to: current[max(later.range.lowerBound, near)]) }
        scroll(to: current[current.count - 1])
    }

    private func scroll(to item: Item) {
        tokens += 1
        scrollRequest = ScrollRequest(id: id(item), token: tokens)
    }

    private func dedupe(_ list: [Item]) -> [Item] {
        var seen = Set<String>()
        return list.filter { seen.insert(id($0)).inserted }
    }
}
