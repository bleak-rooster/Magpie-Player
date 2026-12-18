import Foundation
import MagpieCore
import NavidromeKit

/// Round 32 T1 (owner, 2026-12-06): where the TV's library comes from, as the phone's Connect (R29 E1): Navidrome, or
/// Aurral 3's `/rest` with the Aurral sign-in (D369, D370; PD18; D458).
public enum TVLibrarySource: String, Codable, Sendable, CaseIterable {
    case navidrome
    case aurral

    /// The client's flavour for these credentials (the Aurral token is derived per URL, never stored).
    public func flavour(_ credentials: NavidromeCredentials) -> LibraryFlavour {
        switch self {
        case .navidrome: .navidrome
        case .aurral: .aurral(username: credentials.username, password: credentials.password)
        }
    }
}

/// Round 32 T1 (D459): what the TV keeps after a sign-in the server took: the address, the source and the sign-in.
/// Only ever in the TV's own Keychain (local, this device only, never synchronizable: tvOS never syncs keychain
/// items, and nothing here is meant to leave the TV).
public struct TVSavedSession: Codable, Sendable {
    public var source: TVLibrarySource
    public var endpoint: ServerEndpoint
    public var credentials: NavidromeCredentials
    /// Round 43 I4 (owner answer 7, D-P23; D678): through a Magpie server after the "same library" proof, the direct
    /// account's key, so the TV's per-account settings stay where they were (`TVAccountScope`). Never set on a direct
    /// sign-in, so a saved one encodes byte for byte as before.
    public var accountScopeOverride: String?

    public init(source: TVLibrarySource, endpoint: ServerEndpoint, credentials: NavidromeCredentials) {
        self.source = source; self.endpoint = endpoint; self.credentials = credentials
    }

    /// A client for this session (the TV's transport; Aurral's flavour in Aurral).
    public func makeClient(transport: HTTPTransport) -> NavidromeClient {
        NavidromeClient(endpoint: endpoint, credentials: credentials, transport: transport,
                        flavour: source.flavour(credentials))
    }
}

/// Round 32 T1 (D459): where the TV's session is kept. `TVSessionStore` (the TV app) is the Keychain; tests use their own.
public protocol TVSessionStoring: Sendable {
    func save(_ session: TVSavedSession) throws
    func load() -> TVSavedSession?
    /// Throws when the sign-in couldn't be forgotten (R32T01 fix round 1, M5): `TVSessionClear` then finishes it at launch.
    func clear() throws
}

/// Round 32 T1 (D458): what was typed on the TV's sign-in screen.
public struct TVSignInForm: Sendable, Equatable {
    public var source: TVLibrarySource
    public var address: String
    public var username: String
    public var password: String

    public init(source: TVLibrarySource, address: String, username: String, password: String) {
        self.source = source; self.address = address; self.username = username; self.password = password
    }
}

/// Round 32 T1 (D460): the phone's address rules, injected: the TV app wires `ServerAddress.check` and
/// `PlainHTTPConsent.allows` (App/ServerAddress.swift, compiled into the TV target unchanged), so the TV parses and
/// asks consent exactly as the phone does.
public struct TVAddressRules: Sendable {
    public enum Parsed: Equatable, Sendable {
        case url(URL)
        case invalid
        /// `user:password@host` (security M5).
        case containsCredentials
    }

    public var check: @Sendable (String) -> Parsed
    /// The password may not go to `url` yet: plain http to a public address without the owner's say-so (security H2).
    /// R32T01 fix round 1 (M1): asked per source, since consent is per secret as on the phone (Z1 fix M1): the Aurral
    /// library's password needs the Aurral password's own yes as well as the address's.
    public var needsConsent: @Sendable (URL, TVLibrarySource) -> Bool

    public init(check: @escaping @Sendable (String) -> Parsed,
                needsConsent: @escaping @Sendable (URL, TVLibrarySource) -> Bool) {
        self.check = check; self.needsConsent = needsConsent
    }
}

/// Round 32 T1 (D458, D460): why a sign-in stopped before anything was sent.
public enum TVSignInError: Error, Equatable, Sendable {
    case noAddress
    case invalidAddress(String)
    case credentialsInAddress
    case missingCredentials
    /// Plain http to a public address: ask first ("Send Anyway"), then sign in again (security H2).
    case consentRequired([URL])
}

/// Round 32 T1 (D458): the TV's typed sign-in. Checks the form, asks consent for a public plain-http address before
/// anything is sent, connects (a bare ping proves the address is a library before the password goes, as on the
/// phone), and saves only once the server took the sign-in.
public struct TVSignIn: Sendable {
    public struct Result: Sendable {
        public let client: NavidromeClient
        public let session: TVSavedSession
        public let login: LoginResult
    }

    /// The phone's login deadline (`AppModel.loginDeadline`, round 28 SN5): the sign-in ends whatever the transport does.
    public static let loginDeadline: Duration = .seconds(16)

    let transport: HTTPTransport
    let store: TVSessionStoring
    let rules: TVAddressRules
    let sleep: Deadline.Sleep

    public init(transport: HTTPTransport, store: TVSessionStoring, rules: TVAddressRules,
                sleep: @escaping Deadline.Sleep = { try await Task.sleep(for: $0) }) {
        self.transport = transport; self.store = store; self.rules = rules; self.sleep = sleep
    }

    public func signIn(_ form: TVSignInForm) async throws -> Result {
        let typed = form.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw TVSignInError.noAddress }
        let url: URL
        switch rules.check(typed) {
        case .url(let parsed): url = parsed
        case .invalid: throw TVSignInError.invalidAddress(typed)
        case .containsCredentials: throw TVSignInError.credentialsInAddress
        }
        let username = form.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !form.password.isEmpty else { throw TVSignInError.missingCredentials }
        guard !rules.needsConsent(url, form.source) else { throw TVSignInError.consentRequired([url]) }

        let credentials = NavidromeCredentials(username: username, password: form.password)
        let session = TVSavedSession(source: form.source, endpoint: ServerEndpoint(bases: [url]), credentials: credentials)
        let client = session.makeClient(transport: transport)
        let login: LoginResult
        switch await Deadline.run(Self.loginDeadline, sleep: sleep, { try await client.connect() }) {
        case .success(let value): login = value
        case .failure(let error): throw error is Deadline.Exceeded ? URLError(.timedOut) : error
        }
        try store.save(session)
        return Result(client: client, session: session, login: login)
    }
}
