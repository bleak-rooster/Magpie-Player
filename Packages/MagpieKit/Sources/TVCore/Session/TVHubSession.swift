import Foundation
import HubKit
import MagpieCore
import NavidromeKit

/// Round 43 I4 (owner, 2026-12-18; D675, D676): the TV's sign-in choices. The source picker gains **Magpie server**
/// (D-P19): a typed sign-in like the other two, but to the Magpie server, which keeps the sign-ins for the music.
public enum TVSignInChoice: String, CaseIterable, Sendable {
    case navidrome, aurral, magpieServer

    public var title: String {
        switch self {
        case .navidrome: "Navidrome"
        case .aurral: "Aurral"
        case .magpieServer: "Magpie server"
        }
    }

    /// The library source a direct sign-in uses; nil for the Magpie server (it says which, in its account answer).
    public var source: TVLibrarySource? {
        switch self {
        case .navidrome: .navidrome
        case .aurral: .aurral
        case .magpieServer: nil
        }
    }
}

/// Round 43 I4 (D677): the library the Magpie server offers this user, as its account answer last said: Navidrome when
/// it is ready for them; else, when the server has no Navidrome at all, the Aurral library when that is ready (plan §5
/// I2 item 3's rule). `instance` is the service's id on the server (D-P15: new whenever the admin points it elsewhere);
/// `username` the user's upstream username there (owner answer 7: the move's proof compares it).
public struct TVHubLibrary: Codable, Sendable, Equatable {
    public var source: TVLibrarySource
    public var instance: String?
    public var username: String?

    public init(source: TVLibrarySource, instance: String?, username: String?) {
        self.source = source; self.instance = instance; self.username = username
    }

    /// Nil when neither is ready, and when Navidrome is set but not ready for this user (never a fall back to Aurral
    /// then: the TV says to set it up on the Magpie server).
    public static func choose(_ account: HubMe) -> TVHubLibrary? {
        let navidrome = account.service(.navidrome)
        if navidrome.state == .ready {
            return TVHubLibrary(source: .navidrome, instance: navidrome.instance, username: navidrome.username)
        }
        guard navidrome.state == .notSetUp else { return nil }
        let aurral = account.service(.aurral)
        guard aurral.state == .ready else { return nil }
        return TVHubLibrary(source: .aurral, instance: aurral.instance, username: aurral.username)
    }
}

/// Round 43 I4 (owner answer 7, D-P23; D678): the direct account's key, carried to the Magpie server after the "same
/// library" proof: the TV's per-account settings (library roles, Playlists All or Yours, waiting plays) stay under it.
/// Bound to the library source and instance it was proven against; another one is a new library, and the key goes.
public struct TVHubCarried: Codable, Sendable, Equatable {
    public var accountScope: String
    public var source: TVLibrarySource
    public var instance: String?
    public var provedAt: Date

    public init(accountScope: String, source: TVLibrarySource, instance: String?, provedAt: Date) {
        self.accountScope = accountScope; self.source = source; self.instance = instance; self.provedAt = provedAt
    }
}

/// Round 43 I4 (owner, 2026-12-18; D676, D-P11): what the TV keeps for its Magpie server, only in its own Keychain
/// (this device only, never synchronizable, never shared). The device token and library key are dropped together when
/// the server signs this TV out; the address and username stay for the form.
public struct TVSavedHub: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var base: URL
    public var username: String
    public var deviceId: String?
    public var deviceToken: String?
    public var libraryKey: String?
    public var library: TVHubLibrary?
    public var carried: TVHubCarried?

    public init(base: URL, username: String, deviceId: String?, deviceToken: String?, libraryKey: String?,
                library: TVHubLibrary?, carried: TVHubCarried? = nil) {
        self.base = base; self.username = username; self.deviceId = deviceId; self.deviceToken = deviceToken
        self.libraryKey = libraryKey; self.library = library; self.carried = carried
    }

    /// The most a saved item may be; anything larger is refused unread.
    public static let maxBytes = 16 * 1024

    public var isSignedIn: Bool { deviceToken != nil && libraryKey != nil }

    /// What `HubTransport` sends as the bearer while signed in.
    public var credential: HubCredential? { deviceToken.map { HubCredential(base: base, token: $0) } }

    /// The library session the TV's clients run on, through the Magpie server (plan §4.5's placeholders): the endpoint
    /// `<hub>/hub/navidrome` (or `/hub/aurral`), the Magpie username, and the library key as the password (Navidrome's
    /// emulated sign-in answers with md5(key + salt); the Aurral library derives each URL's token from it, D370).
    /// The carried key only for the library it was proven against. Nil without a library or signed out.
    public func session() -> TVSavedSession? {
        guard let library, let libraryKey,
              let endpoint = HubPlaceholders.base(library.source == .aurral ? .aurral : .navidrome, hub: base) else { return nil }
        var session = TVSavedSession(source: library.source, endpoint: ServerEndpoint(bases: [endpoint]),
                                     credentials: NavidromeCredentials(username: username, password: libraryKey))
        if let carried, carried.source == library.source, carried.instance != nil, carried.instance == library.instance {
            session.accountScopeOverride = carried.accountScope
        }
        return session
    }

    /// Bounded: a plain web address (no user, password, query or fragment), a username of 1–256 bytes, and either both
    /// tokens in Magpie's shapes or neither. Anything else reads as nothing.
    public static func decode(_ data: Data) -> TVSavedHub? {
        guard data.count <= maxBytes, let saved = try? JSONDecoder().decode(TVSavedHub.self, from: data),
              saved.isWellFormed else { return nil }
        return saved
    }

    var isWellFormed: Bool {
        guard let scheme = base.scheme?.lowercased(), scheme == "http" || scheme == "https", base.host()?.isEmpty == false,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              !username.isEmpty, username.utf8.count <= HubContract.maxNameBytes else { return false }
        switch (deviceToken, libraryKey) {
        case (nil, nil): return true
        case let (token?, key?): return HubTokens.isDeviceToken(token) && HubTokens.isLibraryKey(key)
        default: return false
        }
    }

    /// Never a token or key.
    public var description: String { "TVSavedHub(\(Redactor.sanitize(base)), signedIn: \(isSignedIn))" }
    public var debugDescription: String { description }
}

/// Round 43 I4 (D676): where the TV's Magpie server item is kept. `TVSessionStore` (the TV app) is the Keychain, beside
/// the direct sign-in (which stays, D-P27); tests use their own.
public protocol TVHubStoring: Sendable {
    func saveHub(_ saved: TVSavedHub) throws
    func loadHub() -> TVSavedHub?
    func clearHub() throws
}

/// Round 43 I4: what was typed on the TV's Magpie server sign-in.
public struct TVHubForm: Sendable, Equatable {
    public var address: String
    public var username: String
    public var password: String

    public init(address: String, username: String, password: String) {
        self.address = address; self.username = username; self.password = password
    }
}

/// Round 43 I4: a device sign-in the server took, held in memory until the caller keeps it (first run) or the move's
/// proof decides (owner answer 7, §4.9 step 2).
public struct TVHubSignedIn: Sendable, Equatable {
    public let base: URL
    public let username: String
    public let credential: HubDeviceCredential
    public let account: HubMe

    public init(base: URL, username: String, credential: HubDeviceCredential, account: HubMe) {
        self.base = base; self.username = username; self.credential = credential; self.account = account
    }

    /// The item to keep for it (`carried` after a proof).
    public func saved(carried: TVHubCarried? = nil) -> TVSavedHub {
        TVSavedHub(base: base, username: username, deviceId: credential.deviceId, deviceToken: credential.deviceToken,
                   libraryKey: credential.libraryKey, library: TVHubLibrary.choose(account), carried: carried)
    }
}

/// Round 43 I4 (owner, 2026-12-18; D-P19; D676): the TV's typed sign-in to a Magpie server. The form's checks and the
/// address rules come first (the TV's other sign-ins' own, D460); a public plain-http address asks before anything is
/// sent (the Magpie password's own consent, D74/D460); then `HubClient` asks `info` and sends the password only once the
/// address proved itself a ready Magpie server, as device kind `tv`. Nothing is kept here: the caller decides.
public struct TVHubSignIn: Sendable {
    let transport: HTTPTransport
    let rules: TVAddressRules
    let needsConsent: @Sendable (URL) -> Bool
    let deviceName: String
    let sleep: Deadline.Sleep

    public init(transport: HTTPTransport, rules: TVAddressRules, needsConsent: @escaping @Sendable (URL) -> Bool,
                deviceName: String, sleep: @escaping Deadline.Sleep = { try await Task.sleep(for: $0) }) {
        self.transport = transport; self.rules = rules; self.needsConsent = needsConsent
        self.deviceName = deviceName; self.sleep = sleep
    }

    /// The checked address of a form (the TV's rules), or why not.
    public func address(_ form: TVHubForm) throws -> URL {
        let typed = form.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw TVSignInError.noAddress }
        switch rules.check(typed) {
        case .url(let url): return url
        case .invalid: throw TVSignInError.invalidAddress(typed)
        case .containsCredentials: throw TVSignInError.credentialsInAddress
        }
    }

    public func signIn(_ form: TVHubForm) async throws -> TVHubSignedIn {
        let url = try address(form)
        let username = form.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !form.password.isEmpty else { throw TVSignInError.missingCredentials }
        guard !needsConsent(url) else { throw TVSignInError.consentRequired([url]) }
        let client = HubClient(base: url, transport: transport)
        let password = form.password, deviceName = deviceName
        switch await Deadline.run(TVSignIn.loginDeadline, sleep: sleep, {
            try await client.signIn(username: username, password: password, deviceName: deviceName, deviceKind: .tv)
        }) {
        case .success(let result):
            return TVHubSignedIn(base: url, username: result.account.user.username, credential: result.credential,
                                 account: result.account)
        case .failure(let error):
            throw error is Deadline.Exceeded ? HubError.transport(.timedOut) : error
        }
    }
}

/// Round 43 I4: a store that keeps the item in memory (a session store that isn't the Keychain, and tests).
public final class TVMemoryHubStore: TVHubStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: TVSavedHub?

    public init() {}

    public func saveHub(_ saved: TVSavedHub) throws { lock.withLock { self.saved = saved } }
    public func loadHub() -> TVSavedHub? { lock.withLock { saved } }
    public func clearHub() throws { lock.withLock { saved = nil } }
}
