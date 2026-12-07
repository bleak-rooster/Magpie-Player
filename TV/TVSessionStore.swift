import Foundation
import MagpieCore
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV's sign-in, kept only in the TV's own Keychain (D459). `KeychainStore` saves
/// `AfterFirstUnlockThisDeviceOnly` and never sets `kSecAttrSynchronizable`: tvOS never syncs keychain items anyway,
/// and nothing here is meant to leave the TV (plan §4, §8.3). Its own service, so it never meets the phone's items.
struct TVSessionStore: TVSessionStoring {
    let keychain: KeychainStore

    static let standard = TVSessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tv.session"))
    static let sessionKey = "tv.session"

    func save(_ session: TVSavedSession) throws {
        try keychain.set(JSONEncoder().encode(session), for: Self.sessionKey)
    }

    /// Nil when nothing is saved, the Keychain can't be read, or what's there doesn't decode (bounded: a saved
    /// session without an address is no session).
    func load() -> TVSavedSession? {
        guard let data = try? keychain.get(Self.sessionKey),
              let session = try? JSONDecoder().decode(TVSavedSession.self, from: data),
              !session.endpoint.bases.isEmpty else { return nil }
        return session
    }

    /// R32T01 fix round 1 (M5): a failed delete is reported, not swallowed; `TVSessionClear` keeps the sign-out and
    /// finishes it at the next launch. A missing item is already cleared (`KeychainStore.remove`).
    func clear() throws {
        try keychain.remove(Self.sessionKey)
    }
}

/// Round 33 A1 (owner, 2026-12-08, R4; D514): the TV's Aurral sign-in beside the music server's: the same Keychain store
/// (its one pinned service, `AfterFirstUnlockThisDeviceOnly`, never synchronizable), its own key. Forgotten at Aurral's
/// Sign Out, at the music server's, and by the reinstall clear (H2).
extension TVSessionStore: TVAurralStoring {
    static let aurralKey = "tv.aurral"

    func saveAurral(_ saved: TVSavedAurral) throws {
        try keychain.set(JSONEncoder().encode(saved), for: Self.aurralKey)
    }

    /// Nil when nothing is saved, the Keychain can't be read, or what's there doesn't decode.
    func loadAurral() -> TVSavedAurral? {
        guard let data = try? keychain.get(Self.aurralKey) else { return nil }
        return try? JSONDecoder().decode(TVSavedAurral.self, from: data)
    }

    func clearAurral() throws {
        try keychain.remove(Self.aurralKey)
    }
}
