import AurralKit
import Foundation
import MagpieCore

/// Round 33 A1 (owner, 2026-12-08): what the TV keeps after an Aurral sign-in Aurral took (D514): the address, the
/// username, the password (kept only to log in again when Aurral ends the session: 2.10 has no refresh route, as the
/// phone's `AurralConnection`) and the session Aurral handed out. Only ever in the TV's own Keychain (`TVSessionStore`,
/// its own key beside the music server's sign-in); never printed: the description names the user alone.
public struct TVSavedAurral: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
                             CustomReflectable {
    public var base: URL
    public var username: String
    /// Nil once Aurral refused it: nothing is sent again until the owner signs in (the phone's Z1 fix I1).
    public var password: String?
    public var login: AurralLogin?

    public init(base: URL, username: String, password: String?, login: AurralLogin?) {
        self.base = base; self.username = username; self.password = password; self.login = login
    }

    public var description: String { "TVSavedAurral(\(Redactor.sanitize(base)), \(username))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["base": Redactor.sanitize(base), "username": username]) }
}

/// Round 33 A1 (D514): where the TV keeps its Aurral sign-in. `TVSessionStore` (the TV app's Keychain) conforms; tests
/// and stores that aren't the Keychain use `TVMemoryAurralStore`.
public protocol TVAurralStoring: Sendable {
    func saveAurral(_ saved: TVSavedAurral) throws
    func loadAurral() -> TVSavedAurral?
    func clearAurral() throws
}

/// Round 33 A1: an Aurral store in memory only (tests; and the TV model's store when its sign-in store isn't one).
public final class TVMemoryAurralStore: TVAurralStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: TVSavedAurral?

    public init() {}

    public func saveAurral(_ saved: TVSavedAurral) throws { lock.withLock { self.saved = saved } }
    public func loadAurral() -> TVSavedAurral? { lock.withLock { saved } }
    public func clearAurral() throws { lock.withLock { saved = nil } }
}

/// Round 33 A1 (D514, D460): the Aurral sign-in form, checked by the TV's address rules (the phone's
/// `ServerAddress.check` and consent, through `TVAddressRules`, as the music server's sign-in) before anything is sent.
public enum TVAurralForm {
    /// The address and trimmed username to sign in with. Throws `TVSignInError` (`noAddress`, `invalidAddress`,
    /// `credentialsInAddress`, `missingCredentials`, or `consentRequired` for a public plain-http address the owner
    /// hasn't allowed for the Aurral password).
    public static func check(address: String, username: String, password: String,
                             rules: TVAddressRules) throws -> (base: URL, username: String) {
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw TVSignInError.noAddress }
        let url: URL
        switch rules.check(typed) {
        case .url(let parsed): url = parsed
        case .invalid: throw TVSignInError.invalidAddress(typed)
        case .containsCredentials: throw TVSignInError.credentialsInAddress
        }
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !password.isEmpty else { throw TVSignInError.missingCredentials }
        guard !rules.needsConsent(url, .aurral) else { throw TVSignInError.consentRequired([url]) }
        return (url, name)
    }
}
