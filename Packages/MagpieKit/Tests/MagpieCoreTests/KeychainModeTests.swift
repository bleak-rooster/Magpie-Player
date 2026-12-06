import Foundation
import Security
import MagpieTestSupport
import Testing
@testable import MagpieCore

/// Round 32 K1 (owner, 2026-12-06, Q3): sign-ins kept on this device only (local, as before) or in iCloud Keychain
/// (shared), and the move between them. Always the in-memory keychain: never real iCloud. (D436, D437)
@Suite struct KeychainModeTests {
    private let service = "com.bleak-rooster.magpie.tests.modes"

    @Test func localItemsAreThisDeviceOnlyAsBefore() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .local, backend: backend)
        try store.set(Data("one".utf8), for: "token")
        let item = try #require(backend.item(service: service, account: "token", synchronizable: false))
        #expect(item.accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        #expect(!item.synchronizable)
        #expect(backend.item(service: service, account: "token", synchronizable: true) == nil)
        #expect(backend.queries.allSatisfy { $0[kSecAttrSynchronizable as String] == nil },
                "a local query names no synchronizable attribute, exactly as before")
        #expect(try store.get("token") == Data("one".utf8))
    }

    @Test func sharedItemsAreSynchronizableAndNotThisDeviceOnly() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .shared, backend: backend)
        try store.set(Data("one".utf8), for: "token")
        let item = try #require(backend.item(service: service, account: "token", synchronizable: true))
        #expect(item.synchronizable)
        #expect(item.accessible == kSecAttrAccessibleAfterFirstUnlock as String,
                "iCloud Keychain needs the class without \"this device only\"")
        #expect(backend.item(service: service, account: "token", synchronizable: false) == nil)
        #expect(try store.get("token") == Data("one".utf8))
        try store.set(Data("two".utf8), for: "token")   // an update keeps the shared class
        #expect(backend.item(service: service, account: "token", synchronizable: true)?.accessible
                == kSecAttrAccessibleAfterFirstUnlock as String)
        try store.remove("token")
        #expect(try store.get("token") == nil)
    }

    @Test func localAndSharedAreSeparateItems() throws {
        let backend = InMemoryKeychain()
        let local = KeychainStore(service: service, mode: .local, backend: backend)
        let shared = local.pinned(to: .shared)
        try local.set(Data("here".utf8), for: "k")
        #expect(try shared.get("k") == nil)
        try shared.set(Data("everywhere".utf8), for: "k")
        #expect(try local.get("k") == Data("here".utf8))
        try shared.remove("k")
        #expect(try local.get("k") == Data("here".utf8), "removing the shared item never touches the local one")
    }

    @Test func modeFollowsItsSource() throws {
        let backend = InMemoryKeychain()
        let flag = ModeFlag()
        let store = KeychainStore(service: service, backend: backend) { flag.value }
        try store.set(Data("a".utf8), for: "k")
        flag.value = .shared
        #expect(store.mode == .shared)
        #expect(try store.get("k") == nil, "the shared side has nothing yet")
        flag.value = .local
        #expect(try store.get("k") == Data("a".utf8))
    }

    /// The move persists every copy first and removes the originals only after (M6's spirit: a crash loses nothing).
    @Test func moveIsPersistThenRemove() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .local, backend: backend)
        try store.set(Data("e".utf8), for: "endpoint")
        try store.set(Data("c".utf8), for: "credentials")

        // Interrupted between the copy and the removal (the caller's step in between fails, as a kill would stop it):
        // both sides readable, nothing lost.
        struct Interrupted: Error {}
        #expect(throws: Interrupted.self) {
            try store.move(["endpoint", "credentials", "missing"], from: .local, to: .shared, between: { throw Interrupted() })
        }
        for (key, value) in [("endpoint", "e"), ("credentials", "c")] {
            #expect(try store.pinned(to: .local).get(key) == Data(value.utf8))
            #expect(try store.pinned(to: .shared).get(key) == Data(value.utf8))
        }

        // A removal the keychain refuses leaves the original in place (reported, not thrown: the copies are safe).
        backend.failsDeletes = true
        let stuck = try store.move(["endpoint"], from: .local, to: .shared)
        #expect(stuck.leftovers == ["endpoint"])
        #expect(try store.pinned(to: .local).get("endpoint") == Data("e".utf8))
        backend.failsDeletes = false

        // Uninterrupted: copies in place, originals gone, a missing key stays missing.
        var order: [String] = []
        let done = try store.move(["endpoint", "credentials", "missing"], from: .local, to: .shared, between: {
            order.append("between")
            let copied = try store.pinned(to: .shared).get("credentials"), kept = try store.pinned(to: .local).get("credentials")
            #expect(copied == Data("c".utf8), "copied before the step")
            #expect(kept == Data("c".utf8), "not removed before the step")
        })
        #expect(order == ["between"])
        #expect(done.moved == ["endpoint", "credentials"])
        #expect(done.leftovers.isEmpty)
        #expect(try store.pinned(to: .local).get("endpoint") == nil)
        #expect(try store.pinned(to: .local).get("credentials") == nil)
        #expect(try store.pinned(to: .shared).get("missing") == nil)
    }

    @Test func aFailedCopyRemovesNothing() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .local, backend: backend)
        try store.set(Data("e".utf8), for: "endpoint")
        try store.set(Data("c".utf8), for: "credentials")
        backend.failsWrites(synchronizable: true, after: 1)   // the second shared write fails
        var stepRan = false
        #expect(throws: KeychainError.self) {
            try store.move(["endpoint", "credentials"], from: .local, to: .shared, between: { stepRan = true })
        }
        #expect(!stepRan)
        #expect(try store.pinned(to: .local).get("endpoint") == Data("e".utf8))
        #expect(try store.pinned(to: .local).get("credentials") == Data("c".utf8))
    }

    /// K1 fix round 1 (KM2): a copy that fails part-way puts back what it overwrote and removes what it added, only
    /// where the target still holds what it wrote.
    @Test func aFailedCopyRollsBackWhatItWrote() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .local, backend: backend)
        let shared = store.pinned(to: .shared)
        try store.set(Data("e2".utf8), for: "endpoint")
        try store.set(Data("c2".utf8), for: "credentials")
        try store.set(Data("t2".utf8), for: "token")
        try shared.set(Data("e1".utf8), for: "endpoint")   // another device's, overwritten then put back
        backend.failsWrites(synchronizable: true, after: 2)   // the third shared write fails
        #expect(throws: KeychainError.self) {
            try store.move(["endpoint", "credentials", "token"], from: .local, to: .shared)
        }
        #expect(try shared.get("endpoint") == Data("e1".utf8))
        #expect(try shared.get("credentials") == nil)
        #expect(try shared.get("token") == nil)
    }

    /// K1 fix round 1 (TR-M1): an original that changed between the copy and the removal is kept.
    @Test func moveKeepsAnOriginalThatChangedMeanwhile() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .local, backend: backend)
        try store.set(Data("old".utf8), for: "k")
        let result = try store.move(["k"], from: .local, to: .shared, between: {
            try store.pinned(to: .local).set(Data("new".utf8), for: "k")
        })
        #expect(result.leftovers == ["k"])
        #expect(try store.pinned(to: .local).get("k") == Data("new".utf8))
    }

    /// K1 fix round 1 (KL5): a mode that can't be known yet (settings unreadable before first unlock) reads as locked,
    /// never as "this device only".
    @Test func anUnknownModeReadsAsLocked() throws {
        let backend = InMemoryKeychain()
        try KeychainStore(service: service, mode: .local, backend: backend).set(Data("a".utf8), for: "k")
        let store = KeychainStore(service: service, backend: backend) { nil }
        #expect(store.mode == nil)
        #expect(throws: KeychainError(status: errSecInteractionNotAllowed)) { try store.get("k") }
        #expect(throws: KeychainError(status: errSecInteractionNotAllowed)) { try store.set(Data("b".utf8), for: "k") }
        #expect(throws: KeychainError(status: errSecInteractionNotAllowed)) { try store.remove("k") }
    }

    @Test func aLockedSourceMovesNothing() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .local, backend: backend)
        try store.set(Data("e".utf8), for: "endpoint")
        backend.isLocked = true
        #expect(throws: KeychainError.self) { try store.move(["endpoint"], from: .local, to: .shared) }
        backend.isLocked = false
        #expect(try store.pinned(to: .shared).get("endpoint") == nil)
        #expect(try store.pinned(to: .local).get("endpoint") == Data("e".utf8))
    }

    @Test func copyKeepsTheSourceAndTransforms() throws {
        let backend = InMemoryKeychain()
        let store = KeychainStore(service: service, mode: .shared, backend: backend)
        try store.set(Data("secret+token".utf8), for: "a")
        try store.set(Data("skip".utf8), for: "b")
        let result = try store.move(["a", "b"], from: .shared, to: .local, removingSource: false) { key, data in
            key == "b" ? nil : Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "+token", with: "").utf8)
        }
        #expect(result.moved == ["a"])
        #expect(try store.pinned(to: .local).get("a") == Data("secret".utf8))
        #expect(try store.pinned(to: .local).get("b") == nil, "a key the transform drops is neither copied")
        #expect(try store.pinned(to: .shared).get("a") == Data("secret+token".utf8))
        #expect(try store.pinned(to: .shared).get("b") == Data("skip".utf8), "…nor removed")
    }

    /// Two devices on one iCloud Keychain: shared items are seen by both, local ones only by their own.
    @Test func twoDevicesSeeSharedItemsOnly() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = KeychainStore(service: service, mode: .shared, backend: InMemoryKeychain(cloud: cloud))
        let pad = KeychainStore(service: service, mode: .shared, backend: InMemoryKeychain(cloud: cloud))
        try phone.set(Data("s".utf8), for: "k")
        try phone.pinned(to: .local).set(Data("mine".utf8), for: "t")
        #expect(try pad.get("k") == Data("s".utf8))
        #expect(try pad.pinned(to: .local).get("t") == nil)
    }
}

private final class ModeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: KeychainStore.Mode = .local
    var value: KeychainStore.Mode {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}
