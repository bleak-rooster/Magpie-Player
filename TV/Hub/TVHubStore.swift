import Foundation
import MagpieCore
import TVCore

/// Round 43 I4 (owner, 2026-12-18; D676, D-P11): the TV's Magpie server item, beside its direct sign-in in the same
/// Keychain store (its one pinned service, `AfterFirstUnlockThisDeviceOnly`, never synchronizable: tvOS never syncs
/// keychain items, and the device token is this TV's alone). Its own key, so the direct sign-in stays untouched under
/// `tv.session` for "Sign in directly instead" (D-P27). Read with bounds (`TVSavedHub.decode`).
extension TVSessionStore: TVHubStoring {
    static let hubKey = "tv.hub"

    func saveHub(_ saved: TVSavedHub) throws {
        try keychain.set(JSONEncoder().encode(saved), for: Self.hubKey)
    }

    /// Nil when nothing is saved, the Keychain can't be read, or what's there doesn't read as an item.
    func loadHub() -> TVSavedHub? {
        guard let data = try? keychain.get(Self.hubKey) else { return nil }
        return TVSavedHub.decode(data)
    }

    func clearHub() throws {
        try keychain.remove(Self.hubKey)
    }
}

extension PlainHTTPConsent {
    /// Round 43 I4 (D676; D74, D460): the Magpie password's own list, as the Aurral password's: a yes given for a music
    /// server on an address doesn't carry over to a Magpie server there. The TV's own UserDefaults.
    static let hubPasswordKey = "magpie.plainHTTPConsent.hubPassword"

    var hubPassword: PlainHTTPConsent { PlainHTTPConsent(defaults: defaults, key: Self.hubPasswordKey) }

    /// The Magpie password may not go to `url` yet: plain http to a public address without both yeses.
    func hubNeedsConsent(_ url: URL) -> Bool {
        !(allows(url) && hubPassword.allows(url))
    }

    /// "Send Anyway" for a Magpie server sign-in.
    func grantHub(_ urls: [URL]) {
        grant(urls)
        hubPassword.grant(urls)
    }
}
