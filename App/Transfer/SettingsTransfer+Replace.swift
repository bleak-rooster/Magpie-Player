import Foundation
import MagpieTransfer

/// Round 33 S1 (owner, 2026-12-08: "a button to allow you to forcibly sync the settings on your current device to replace
/// any others, or to synchronise with whatever is currently uploaded there"; controller ruling R1): the two actions in
/// Settings › Your settings (`ICloudSettingsActions`).
///
/// - **Replace iCloud's settings with this iPhone's** (D500, D501): after a confirmation, publishes this install's
///   snapshot now (no quiet time) and takes every other snapshot out of iCloud, so iCloud holds this device's settings
///   only. Sharing off: the confirmation says Replace turns it on, and Replace does. Nothing changes on another device
///   until that device copies (C1's "copy once on request" stands, D433). Signed out, or before the first unlock, there
///   is nothing to publish: hidden, as publishing is (D432).
/// - **Use the settings in iCloud** (D502): the newest usable snapshot from another device (`SnapshotShelf.newest`'s
///   rule), opened in C1's offer sheet; hidden with none listed (the none line says so); a newer Magpie's only: says so.
extension SettingsTransfer {
    /// What "Use the settings in iCloud" shows, from the snapshots as last listed.
    enum InICloud: Equatable {
        /// No other device's snapshot: hidden (the none line shows).
        case nothing
        /// Only snapshots from a newer Magpie: says so instead of a button.
        case newerOnly
        /// The newest usable snapshot: the button opens it.
        case newest(SnapshotEntry)
    }

    var inICloud: InICloud {
        if let entry = listed.first(where: { $0.record != nil }) { return .newest(entry) }
        return listed.isEmpty ? .nothing : .newerOnly
    }

    /// Replace is shown: signed in with the settings readable (what publishing needs; sharing may be off).
    var canReplaceICloud: Bool { model.navidromeScope != nil && model.preferencesReadLocked == nil }

    /// The confirmation says Replace turns sharing on.
    var replaceTurnsSharingOn: Bool { !isSharing }

    /// Lists the snapshots again (asking the store to catch up), then the newest usable one, for the offer sheet.
    func newestInICloud() async -> SnapshotEntry? {
        await refreshListed()
        if case .newest(let entry) = inICloud { return entry }
        return nil
    }

    /// Replace iCloud's settings with this device's: sharing on, this install's snapshot published now, every other
    /// snapshot removed, then `synchronize()`. False, with nothing written and sharing as it was, when there is nothing
    /// to publish or the device signs out or changes account while the key is derived. Fix round 1 (M2): false too when
    /// the record would be over the cap; then sharing is already on (as confirmed) but nothing is written or removed.
    @discardableResult
    func replaceICloud() async -> Bool {
        guard canReplaceICloud, let scope = model.navidromeScope else { return false }
        // The key first, so turning sharing on finds it ready (no second derivation under another salt).
        guard let key = await replaceAccountKey(for: scope), canReplaceICloud, model.navidromeScope == scope else {
            return false
        }
        if !isSharing { isSharing = true }   // the confirmation said so
        cancelPending()
        let snapshot = model.settingsSnapshot(accountKey: key)
        publish(snapshot)
        guard lastPublished == snapshot else { return false }   // a record over the cap: nothing written, nothing removed
        let shelf = self.shelf, installId = self.installId
        await Task.detached(priority: .userInitiated) { shelf.removeOthers(excluding: installId) }.value
        listed = []
        cloud.synchronize()
        return true
    }

    /// The signed-in account's key: the one ready, else derived off the main actor (reusing the one last published
    /// when it is this account's, as C1 does) and kept for publishing; nil when the account changed meanwhile. Fix
    /// round 1 (M1): keeping it clears C1's derivation for the same account, so that one, landing later under another
    /// salt, bails at its guard instead of replacing the key and publishing again after the quiet time.
    private func replaceAccountKey(for scope: String) async -> SnapshotAccountKey? {
        if let accountKey, accountKey.scope == scope { return accountKey.key }
        let previous = lastPublished?.account?.key
        let derived = await Task.detached(priority: .userInitiated) {
            previous.flatMap { $0.matches(accountScope: scope) ? $0 : nil } ?? SnapshotAccountKey(accountScope: scope)
        }.value
        await replaceKeyDerived?()
        guard model.navidromeScope == scope else { return nil }
        if let accountKey, accountKey.scope == scope { return accountKey.key }   // C1's landed meanwhile: that one
        accountKey = (scope, derived)
        if deriving == scope { deriving = nil }
        return derived
    }
}
