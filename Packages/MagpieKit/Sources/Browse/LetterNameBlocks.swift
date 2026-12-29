import Foundation
import Synchronization

/// Round 45 LF (owner, 2026-12-22; D709, D710): where `LetterIndex.seek` gets names from. A seek over a large library used
/// to read one row a probe (plus up to four more to look ahead) and share nothing with the next probe or the next letter:
/// about 850 requests for 100,000 songs' scan, and the total read again for every letter. Through a Magpie server that is
/// near its 1,200 requests a minute, and a 429 marks the whole library busy (D382), so a pressed letter loaded nothing.
///
/// This reads names in **aligned blocks of eight** (`blockSize`: offsets 0–7, 8–15, …; one request each) and keeps every
/// answer for the list, so neighbouring probes, the look-ahead and every other letter's search share them, as the web
/// player's W654 does (`letterPositions.ts`). A block read once is never asked again until `forget()`; two seeks that want
/// the same block at the same moment share one request. The total comes from the first block's header, once.
///
/// One per list, owned by the list's `LetterPositionCache` (or by the TV's list): it lives and goes with that cache, so the
/// five-minute expiry, an account or scope change and the D697 straggler forget all clear it. `LetterIndex.seek`'s decisions
/// are unchanged; only where its names come from is.
public final class LetterNameBlocks: Sendable {
    /// The names of one aligned block and the list's length when the server said it. Fewer names than `blockSize` is the
    /// list's end.
    public struct Block: Sendable, Equatable {
        public var names: [String]
        public var total: Int?
        public init(names: [String], total: Int?) { self.names = names; self.total = total }
    }

    public static let blockSize = 8

    /// Reads the block that starts at an aligned offset (`start % blockSize == 0`).
    public typealias Read = @Sendable (_ start: Int) async throws -> Block

    private struct State {
        var blocks: [Int: Block] = [:]
        var order: [Int] = []
        var inflight: [Int: Task<Block, any Error>] = [:]
        var total: Int?
        var epoch = 0
    }

    private let read: Read
    private let limit: Int
    private let state = Mutex(State())

    /// `limit`: the most blocks kept (the oldest go first); a full 27-letter scan of a library of a million uses well under it.
    public init(limit: Int = 2_048, read: @escaping Read) {
        self.limit = max(1, limit); self.read = read
    }

    /// The list's length as the server last said it (nil before any block is read).
    public var knownTotal: Int? { state.withLock { $0.total } }

    /// The name at `offset` (nil past the end of the list, or before its start).
    public func name(at offset: Int) async throws -> String? {
        guard offset >= 0 else { return nil }
        let start = offset - offset % Self.blockSize
        let block = try await block(start)
        let i = offset - start
        return i < block.names.count ? block.names[i] : nil
    }

    /// The list's length, from the first block's header: read once (nil when the server sends none).
    public func total() async throws -> Int? {
        if let known = state.withLock({ $0.total }) { return known }
        return try await block(0).total
    }

    /// Throws every name away (the list moved, D697): the next question reads again. A read still in flight finishes for those waiting but is not kept.
    public func forget() {
        state.withLock { s in
            s.blocks = [:]; s.order = []; s.total = nil; s.epoch += 1
            s.inflight = [:]
        }
    }

    private func block(_ start: Int) async throws -> Block {
        let task: Task<Block, any Error> = state.withLock { s in
            if let kept = s.blocks[start] { return Task { kept } }
            if let running = s.inflight[start] { return running }
            let epoch = s.epoch
            let made = Task { [read] in
                let block = try await read(start)
                self.keep(block, at: start, epoch: epoch)
                return block
            }
            s.inflight[start] = made
            return made
        }
        do { return try await task.value } catch { drop(start, task); throw error }
    }

    private func keep(_ block: Block, at start: Int, epoch: Int) {
        state.withLock { s in
            guard s.epoch == epoch else { return }
            s.inflight[start] = nil
            if s.blocks.updateValue(block, forKey: start) == nil { s.order.append(start) }
            // Round 45 LF fix round 2 (N1): a length that differs from the one the kept blocks were read under means a
            // rescan: those blocks are of another library, whoever asked (a caller that knows no total included).
            if let total = block.total {
                if let seen = s.total, seen != total {
                    s.blocks = s.blocks.filter { $0.key == start }
                    s.order = s.order.filter { $0 == start }
                }
                s.total = total
            }
            while s.order.count > limit { s.blocks[s.order.removeFirst()] = nil }
        }
    }

    /// A failed read isn't kept, so the next question asks again.
    private func drop(_ start: Int, _ task: Task<Block, any Error>) {
        state.withLock { s in if s.inflight[start] == task { s.inflight[start] = nil } }
    }

    /// The first offset at or after the letter of `rank` (27: after Z), found by `LetterIndex.seek` over these names.
    /// `usesTotal`: the list's length is known from the server (songs); albums gallop without one.
    public func offset(forRank rank: Int, usesTotal: Bool, ignoringArticles articles: [String] = []) async throws -> Int {
        let total = usesTotal ? try await total() : nil
        let at: @Sendable (Int) async throws -> String? = { try await self.name(at: $0) }
        if rank >= LetterPositions.pastZ {
            return try await LetterIndex.seekPastZ(total: total, ignoringArticles: articles, nameAt: at)
        }
        return try await LetterIndex.seek(LetterIndex.letters[min(max(rank, 0), 26)], total: total,
                                          ignoringArticles: articles, nameAt: at)
    }
}
