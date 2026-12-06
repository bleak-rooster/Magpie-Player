import Foundation
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV parses addresses and asks consent with the phone's own rules
/// (App/ServerAddress.swift, compiled into the TV target unchanged; D460): no scheme means https unless the host is at
/// home or on Tailscale, and the password never goes over plain http to a public address without "Send Anyway".
/// Consent is the TV's own (its `UserDefaults`, the phone's keys): never copied from another device.
/// R32T01 fix round 1 (M1): consent is per secret, as on the phone (`AppModel.aurralAllows`, Z1 fix M1): the Aurral
/// library's sign-in needs the address's yes and the Aurral password's own yes, so a yes given for Navidrome on an
/// address doesn't carry over to Aurral there.
extension TVAddressRules {
    static func phone(consent: PlainHTTPConsent) -> TVAddressRules {
        let aurral = consent.aurralPassword
        return TVAddressRules(
            check: { text in
                switch ServerAddress.check(text) {
                case .url(let url): .url(url)
                case .invalid: .invalid
                case .containsCredentials: .containsCredentials
                }
            },
            needsConsent: { url, source in
                switch source {
                case .navidrome: !consent.allows(url)
                case .aurral: !(consent.allows(url) && aurral.allows(url))
                }
            })
    }
}

extension PlainHTTPConsent {
    /// The phone's key for the Aurral password's own list (`AppModel.aurralPasswordConsent`).
    static let aurralPasswordKey = "magpie.plainHTTPConsent.aurralPassword"

    /// The Aurral password's consent, in the same UserDefaults.
    var aurralPassword: PlainHTTPConsent { PlainHTTPConsent(defaults: defaults, key: Self.aurralPasswordKey) }

    /// "Send Anyway" for a sign-in to `source`: the address's list, and the Aurral password's too for Aurral (as the
    /// phone's `allowAurralPassword`).
    func grant(_ urls: [URL], for source: TVLibrarySource) {
        grant(urls)
        if source == .aurral { aurralPassword.grant(urls) }
    }
}

/// `PlainHTTPConsent` reads `UserDefaults` (thread-safe) and holds nothing else mutable.
extension PlainHTTPConsent: @unchecked Sendable {}
