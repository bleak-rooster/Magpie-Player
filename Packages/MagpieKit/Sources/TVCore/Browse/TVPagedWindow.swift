import Foundation
import Observation

/// Round 32 T2 (owner, 2026-12-06): a server-paged list from one offset on, behind Songs and Albums (plan §5.6; D469).
/// The rail's jump replaces the window; reaching the end reads the next page. Moved here from the TV app in fix round 1
/// so it tests on macOS.
@MainActor @Observable
public final class TVPagedWindow<Item: Sendable> {
    public private(set) var items: [Item] = []
    /// The first page couldn't be read: the screen offers Try Again.
    public private(set) var failed = false
    /// A later page couldn't be read (fix round 1, M3): the end of the list offers Try Again (`more()`).
    public private(set) var moreFailed = false
    public private(set) var loading = false
    private var next = 0
    private var end = false
    private var jumps = 0
    /// The letter seek in flight (L1): cancelled when another letter is chosen.
    private var seekTask: Task<Int, Error>?
    public let list: TVLetterList<Item>

    public init(_ list: TVLetterList<Item>) { self.list = list }

    public func start(at offset: Int = 0) async {
        jumps += 1
        await read(from: offset, token: jumps)
    }

    public func more() async {
        guard !end, !loading else { return }
        let token = jumps
        loading = true
        moreFailed = false
        defer { if token == jumps { loading = false } }
        do {
            let page = try await list.page(next)
            guard token == jumps else { return }
            items += page.items
            next = page.next
            end = page.end
        } catch {
            if token == jumps { moreFailed = true }
        }
    }

    /// Fix round 1 (I1): the token is taken before the seek, so a later letter outranks an earlier one whichever seek
    /// answers first; the page read keeps that token. A seek that fails offers Try Again.
    /// Round 32 TV security fix round (L1): the previous letter's seek is cancelled first, so its single-row reads stop
    /// (`LetterIndex.seek` checks for cancellation before each one) instead of running on behind the new letter.
    public func jump(to letter: String) async {
        seekTask?.cancel()
        jumps += 1
        let token = jumps
        let list = list
        let task = Task { try await list.offset(for: letter) }
        seekTask = task
        do {
            let offset = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            if token == jumps { seekTask = nil }
            guard token == jumps else { return }
            await read(from: offset, token: token)
        } catch {
            if token == jumps { failed = true }
        }
    }

    private func read(from offset: Int, token: Int) async {
        loading = true
        failed = false
        moreFailed = false
        do {
            let page = try await list.page(offset)
            guard token == jumps else { return }
            items = page.items
            next = page.next
            end = page.end
        } catch {
            if token == jumps { failed = true }
        }
        if token == jumps { loading = false }
    }
}
