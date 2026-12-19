import Foundation
import MagpieCore

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 1, D74/D460; D662): the Magpie server's address follows Navidrome's
/// rules: plain http to a public address asks once per address before the password (and then the device's token) is
/// sent. The consent is kept per address under its own secret name, `hubPassword` (D74's per-secret rule: another
/// service's yes never counts). In Magpie server mode every request goes to that one address, so this is the consent
/// every client's check reads there (`plainHTTPConsent`, `aurralPasswordConsent`).
extension AppModel {
    nonisolated static let hubPasswordConsentKey = "magpie.plainHTTPConsent.hubPassword"

    var hubPasswordConsent: PlainHTTPConsent { PlainHTTPConsent(defaults: appDefaults, key: Self.hubPasswordConsentKey) }

    /// The owner said yes to sending the Magpie server password and the device's token to `url` over plain http.
    func allowHubPassword(_ url: URL) {
        hubPasswordConsent.grant([url])
        plainHTTPConsentRevision += 1
    }
}
