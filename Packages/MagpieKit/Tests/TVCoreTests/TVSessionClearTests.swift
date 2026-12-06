import Foundation
import MagpieCore
import NavidromeKit
import os
import Security
import Testing
@testable import TVCore

/// R32T01 fix round 1 (M5; D459): a sign-out whose Keychain delete failed still signs out, and is finished at the next
/// launch before anything is restored. Runs against an in-memory store that can be told to fail.

/// A store whose `clear()` fails while `failing` is set (the TV app's is the Keychain).
private final class FlakyStore: TVSessionStoring, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock<(saved: TVSavedSession?, failing: Bool, clears: Int)>(
        initialState: (nil, false, 0))
    var saved: TVSavedSession? { state.withLock { $0.saved } }
    var clears: Int { state.withLock { $0.clears } }
    func setFailing(_ on: Bool) { state.withLock { $0.failing = on } }
    func save(_ session: TVSavedSession) throws { state.withLock { $0.saved = session } }
    func load() -> TVSavedSession? { saved }
    func clear() throws {
        try state.withLock {
            $0.clears += 1
            if $0.failing { throw KeychainError(status: errSecInteractionNotAllowed) }
            $0.saved = nil
        }
    }
}

private let session = TVSavedSession(source: .navidrome, endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                                     credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"))

private func freshDefaults() -> UserDefaults {
    let name = "tv-session-clear-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Suite struct TVSessionClearTests {
    /// A clean clear: nothing pending, and the next launch restores nothing because nothing is saved.
    @Test func cleanClearLeavesNothingPending() throws {
        let store = FlakyStore(), defaults = freshDefaults()
        try store.save(session)
        #expect(TVSessionClear.clear(store, defaults: defaults))
        #expect(!defaults.bool(forKey: TVSessionClear.pendingKey))
        #expect(TVSessionClear.restore(store, defaults: defaults) == nil)
    }

    /// A failed delete reports false and marks the clear pending; the next launch tries the clear again before
    /// restoring, and restores nothing even when the retry fails too. Once the retry works, nothing is pending.
    @Test func failedClearIsRetriedBeforeRestoring() throws {
        let store = FlakyStore(), defaults = freshDefaults()
        try store.save(session)
        store.setFailing(true)
        #expect(!TVSessionClear.clear(store, defaults: defaults))
        #expect(defaults.bool(forKey: TVSessionClear.pendingKey))
        #expect(store.saved != nil)

        // Next launch, the Keychain still refuses: no restore, still pending.
        #expect(TVSessionClear.restore(store, defaults: defaults) == nil)
        #expect(store.clears == 2)
        #expect(defaults.bool(forKey: TVSessionClear.pendingKey))

        // The launch after, it works: cleared, nothing pending, nothing restored.
        store.setFailing(false)
        #expect(TVSessionClear.restore(store, defaults: defaults) == nil)
        #expect(store.saved == nil)
        #expect(!defaults.bool(forKey: TVSessionClear.pendingKey))
    }

    /// A new sign-in saved after a failed clear is the one to keep: nothing pending, and it restores.
    @Test func aNewSignInEndsThePendingClear() throws {
        let store = FlakyStore(), defaults = freshDefaults()
        try store.save(session)
        store.setFailing(true)
        #expect(!TVSessionClear.clear(store, defaults: defaults))
        try store.save(session)
        TVSessionClear.saved(defaults: defaults)
        #expect(!defaults.bool(forKey: TVSessionClear.pendingKey))
        #expect(TVSessionClear.restore(store, defaults: defaults)?.credentials.username == "jordan")
    }
}
