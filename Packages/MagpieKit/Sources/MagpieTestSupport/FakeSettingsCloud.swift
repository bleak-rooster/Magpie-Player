import Foundation
import MagpieTransfer
import Synchronization

/// Round 32 C1 (owner, 2026-12-06): the settings cloud in tests (plan §4: never real iCloud). Keeps values in memory and
/// records every write and synchronize, so a test can say what was published and when.
public final class FakeSettingsCloud: SettingsCloud {
    public struct Write: Sendable, Equatable {
        public let key: String
        public let data: Data?

        public init(key: String, data: Data?) {
            self.key = key
            self.data = data
        }
    }

    private struct State {
        var values: [String: Data]
        var writes: [Write] = []
        var synchronizes = 0
        var writesAtLastSynchronize = 0
        var handlers: [@Sendable () -> Void] = []
        var mainThreadReads = 0
    }

    private let state: Mutex<State>

    public init(_ values: [String: Data] = [:]) { state = Mutex(State(values: values)) }

    public func data(forKey key: String) -> Data? {
        let onMain = Thread.isMainThread
        return state.withLock { s in
            if onMain { s.mainThreadReads += 1 }
            return s.values[key]
        }
    }

    /// Round 32 C1 fix round 2 (N1): reads made on the main thread (the offer's look-up must make none).
    public var mainThreadReads: Int { state.withLock { $0.mainThreadReads } }

    public func setData(_ data: Data?, forKey key: String) {
        state.withLock {
            $0.values[key] = data
            $0.writes.append(Write(key: key, data: data))
        }
    }

    public func keys() -> [String] { state.withLock { $0.values.keys.sorted() } }

    public func synchronize() {
        state.withLock {
            $0.synchronizes += 1
            $0.writesAtLastSynchronize = $0.writes.count
        }
    }

    public func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject {
        state.withLock { $0.handlers.append(handler) }
        return NSObject()
    }

    /// Round 32 C1 fix round 1: another device's change arrives (what the system announces after pulling from iCloud).
    public func simulateExternalChange() {
        for handler in state.withLock({ $0.handlers }) { handler() }
    }

    /// Every write so far, in order (a removal has nil data).
    public var writes: [Write] { state.withLock { $0.writes } }

    public var synchronizeCount: Int { state.withLock { $0.synchronizes } }

    /// Round 33 S1 (D500): how many writes there had been at the last synchronize (equal to `writes.count` when the
    /// store was asked to exchange after the last write).
    public var writesAtLastSynchronize: Int { state.withLock { $0.writesAtLastSynchronize } }

    /// Puts another install's record in place without counting it as a write.
    public func put(_ record: SnapshotRecord, installId: String) {
        guard let key = SnapshotShelf.key(installId: installId), let data = record.encoded() else { return }
        state.withLock { $0.values[key] = data }
    }

    /// The record kept under an install's key, if it reads.
    public func record(installId: String) -> SnapshotRecord? {
        SnapshotShelf.key(installId: installId).flatMap(data(forKey:)).flatMap { SnapshotRecord.read($0).record }
    }
}
