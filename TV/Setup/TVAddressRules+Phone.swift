import Foundation
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV parses addresses and asks consent with the phone's own rules
/// (App/ServerAddress.swift, compiled into the TV target unchanged; D460): no scheme means https unless the host is at
/// home or on Tailscale, and the password never goes over plain http to a public address without "Send Anyway".
/// Consent is the TV's own (its `UserDefaults`, the phone's key): never copied from another device.
extension TVAddressRules {
    static func phone(consent: PlainHTTPConsent) -> TVAddressRules {
        TVAddressRules(
            check: { text in
                switch ServerAddress.check(text) {
                case .url(let url): .url(url)
                case .invalid: .invalid
                case .containsCredentials: .containsCredentials
                }
            },
            needsConsent: { url in !consent.allows(url) })
    }
}

/// `PlainHTTPConsent` reads `UserDefaults` (thread-safe) and holds nothing else mutable.
extension PlainHTTPConsent: @unchecked Sendable {}
