import Foundation
import MagpieCore

/// R32T01 fix round 1 (M5; D459): forgetting the TV's sign-in when the Keychain refuses the delete. Sign out still
/// signs out on screen, but the saved sign-in is still there, so a flag in the TV's UserDefaults marks the clear as
/// pending: the next launch tries the clear again before anything is restored, and restores nothing while it's
/// pending ("when in doubt, don't": a sign-out the owner asked for never comes back by itself). A new sign-in the
/// server took ends it (that's the session to keep). Logged with the OSStatus only.
public enum TVSessionClear {
    public static let pendingKey = "tv.session.pendingClear"

    /// Clears the saved sign-in; false (and pending) when the store couldn't.
    @discardableResult
    public static func clear(_ store: TVSessionStoring, defaults: UserDefaults) -> Bool {
        do {
            try store.clear()
            defaults.removeObject(forKey: pendingKey)
            return true
        } catch {
            defaults.set(true, forKey: pendingKey)
            log(error)
            return false
        }
    }

    /// The sign-in to open at launch: none while a clear is pending (tried again first), else what's saved.
    public static func restore(_ store: TVSessionStoring, defaults: UserDefaults) -> TVSavedSession? {
        guard defaults.bool(forKey: pendingKey) else { return store.load() }
        clear(store, defaults: defaults)
        return nil
    }

    /// A new sign-in was saved: nothing is pending any more.
    public static func saved(defaults: UserDefaults) {
        defaults.removeObject(forKey: pendingKey)
    }

    private static func log(_ error: Error) {
        let what = (error as? KeychainError).map { "OSStatus \($0.status)" } ?? Log.category(of: error)
        Log.logger("session").error("tv sign-in not cleared, will retry at launch: \(what, privacy: .public)")
    }
}
