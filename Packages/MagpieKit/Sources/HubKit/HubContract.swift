import Foundation
import MagpieCore

// Round 43 I1 (owner, 2026-12-18; D651): the Magpie server's answers as the apps read them (plan §4.3). Every reader
// is bounded (64 KiB, nesting `JSONNesting.limit`, names at most 256 UTF-8 bytes) and ignores keys it doesn't know, so
// the server may add fields (the controller's note of 2026-12-18: `me` will gain upstream identities) without breaking
// an older app. An unknown service state reads as `notSetUp`; an unknown service is skipped.

/// What a Magpie server is and how it is (`GET /hub/api/info`).
public struct HubInfo: Equatable, Sendable {
    public var magpie: String
    public var api: Int
    /// nil: a state this app doesn't know (treated as unavailable).
    public var state: HubServerState?
    public var directSignIn: Bool

    public init(magpie: String, api: Int, state: HubServerState?, directSignIn: Bool) {
        self.magpie = magpie; self.api = api; self.state = state; self.directSignIn = directSignIn
    }

    /// A Magpie server, whatever its contract.
    public var isMagpie: Bool { magpie == "hub" }
}

public enum HubServerState: String, Sendable { case off, setup, ready, unavailable }

/// The services a Magpie server can hold for its users (the keys of `Me.services`).
public enum HubServiceKind: String, CaseIterable, Sendable, Hashable {
    case navidrome, aurral, audiomuse, lidarr, slskd, listenbrainz
}

public enum HubServiceState: String, Sendable, Hashable {
    case ready
    /// The admin set the service; this user saved no sign-in for it.
    case needsSignIn = "needs_sign_in"
    /// The service refused the saved sign-in last time.
    case signInRefused = "sign_in_refused"
    /// No address (ListenBrainz: no token), or a state this app doesn't know.
    case notSetUp = "not_set_up"
    /// Lidarr or slskd, not allowed for this user.
    case notPermitted = "not_permitted"
}

public struct HubService: Equatable, Sendable, Hashable {
    public var state: HubServiceState
    /// Present whenever the admin has set the service (D-P15: a new one is a new library or ledger scope).
    public var instance: String?
    /// Navidrome, Aurral, AudioMuse-AI: the user's saved upstream username, whenever a sign-in is saved (ready,
    /// sign_in_refused; owner answer 7, D-P24: the move's proof reads it); never a password. ListenBrainz: whose
    /// token it is.
    public var username: String?

    public init(state: HubServiceState, instance: String? = nil, username: String? = nil) {
        self.state = state; self.instance = instance; self.username = username
    }
}

public struct HubUser: Equatable, Sendable {
    public var id: String
    public var username: String
    public var isAdmin: Bool
    public var mustChangePassword: Bool

    public init(id: String, username: String, isAdmin: Bool, mustChangePassword: Bool) {
        self.id = id; self.username = username; self.isAdmin = isAdmin; self.mustChangePassword = mustChangePassword
    }
}

public enum HubDeviceKind: String, Sendable {
    case iphone, ipad, tv, browser
    /// A kind this app doesn't know (never sent by it).
    case other
}

public struct HubDevice: Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: HubDeviceKind

    public init(id: String, name: String, kind: HubDeviceKind) { self.id = id; self.name = name; self.kind = kind }
}

/// The signed-in user's state (`GET /hub/api/me`, and inside the sign-in's answer).
public struct HubMe: Equatable, Sendable {
    public var user: HubUser
    public var services: [HubServiceKind: HubService]
    /// The calling device.
    public var device: HubDevice?

    public init(user: HubUser, services: [HubServiceKind: HubService], device: HubDevice?) {
        self.user = user; self.services = services; self.device = device
    }

    /// The service's state; one the answer didn't name is not set up.
    public func service(_ kind: HubServiceKind) -> HubService { services[kind] ?? HubService(state: .notSetUp) }
}

/// What a device keeps after signing in (I2 and I4 keep it in the Keychain, this device only, D-P11). Its description
/// and mirror never show the token or the library key.
public struct HubDeviceCredential: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var deviceId: String
    public var deviceToken: String
    public var libraryKey: String

    public init(deviceId: String, deviceToken: String, libraryKey: String) {
        self.deviceId = deviceId; self.deviceToken = deviceToken; self.libraryKey = libraryKey
    }

    public var description: String { "HubDeviceCredential(\(deviceId))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["deviceId": deviceId]) }
}

/// The answer to `POST /hub/api/devices`.
public struct HubSignIn: Equatable, Sendable {
    public var credential: HubDeviceCredential
    public var me: HubMe

    public init(credential: HubDeviceCredential, me: HubMe) { self.credential = credential; self.me = me }
}

/// One row of `GET /hub/api/me/devices`.
public struct HubDeviceRow: Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: HubDeviceKind
    public var createdAt: String
    public var lastSeenAt: String?
    public var current: Bool
}

public enum HubContract {
    /// The contract this app speaks.
    public static let api = 1
    /// The most of any `/hub/api` answer read.
    public static let maxAnswerBytes = 64 * 1024
    /// The most a name or id read from an answer may be, in UTF-8 bytes.
    public static let maxNameBytes = 256
    /// The most devices a list may hold (the server keeps 20 per user, 20 browsers).
    static let maxDevices = 100

    public static func decodeInfo(_ data: Data) throws -> HubInfo {
        let o = try object(data)
        guard let magpie = try name(o["magpie"]), let api = int(o["api"]) else { throw HubError.badAnswer }
        let state = try name(o["state"]).flatMap(HubServerState.init(rawValue:))
        return HubInfo(magpie: magpie, api: api, state: state, directSignIn: o["directSignIn"] as? Bool ?? true)
    }

    public static func decodeMe(_ data: Data) throws -> HubMe { try me(object(data)) }

    public static func decodeSignIn(_ data: Data) throws -> HubSignIn {
        let o = try object(data)
        guard let id = try name(o["deviceId"]), isId(id),
              let token = o["deviceToken"] as? String, HubTokens.isDeviceToken(token),
              let key = o["libraryKey"] as? String, HubTokens.isLibraryKey(key),
              let me = o["me"] as? [String: Any] else { throw HubError.badAnswer }
        return HubSignIn(credential: HubDeviceCredential(deviceId: id, deviceToken: token, libraryKey: key), me: try self.me(me))
    }

    public static func decodeDevices(_ data: Data) throws -> [HubDeviceRow] {
        let o = try object(data)
        guard let rows = o["devices"] as? [Any], rows.count <= maxDevices else { throw HubError.badAnswer }
        return try rows.map { row in
            guard let r = row as? [String: Any], let device = try device(r), let created = try name(r["createdAt"]) else {
                throw HubError.badAnswer
            }
            return HubDeviceRow(id: device.id, name: device.name, kind: device.kind, createdAt: created,
                                lastSeenAt: try name(r["lastSeenAt"]), current: r["current"] as? Bool ?? false)
        }
    }

    /// The refusal code a body names (`{"magpieHubError": …}`), if it is one this app knows.
    public static func errorCode(in data: Data) -> HubErrorCode? { errorCodeText(in: data).flatMap(HubErrorCode.init(rawValue:)) }

    static func errorCodeText(in data: Data) -> String? {
        guard !data.isEmpty, data.count <= maxAnswerBytes,
              let o = JSONNesting.object(with: data) as? [String: Any], let code = o["magpieHubError"] as? String,
              code.utf8.count <= 64 else { return nil }
        return code
    }

    // MARK: - Readers

    private static func object(_ data: Data) throws -> [String: Any] {
        guard data.count <= maxAnswerBytes, let o = JSONNesting.object(with: data) as? [String: Any] else {
            throw HubError.badAnswer
        }
        return o
    }

    private static func me(_ o: [String: Any]) throws -> HubMe {
        guard let u = o["user"] as? [String: Any], let id = try name(u["id"]), isId(id),
              let username = try name(u["username"]), !username.isEmpty else { throw HubError.badAnswer }
        let user = HubUser(id: id, username: username, isAdmin: u["isAdmin"] as? Bool ?? false,
                           mustChangePassword: u["mustChangePassword"] as? Bool ?? false)
        var services: [HubServiceKind: HubService] = [:]
        if let raw = o["services"] {
            guard let s = raw as? [String: Any] else { throw HubError.badAnswer }
            for kind in HubServiceKind.allCases {
                guard let entry = s[kind.rawValue] else { continue }
                guard let e = entry as? [String: Any] else { throw HubError.badAnswer }
                let state = try name(e["state"]).flatMap(HubServiceState.init(rawValue:)) ?? .notSetUp
                let instance = try name(e["instance"])
                if let instance, !HubTokens.isInstance(instance) { throw HubError.badAnswer }
                services[kind] = HubService(state: state, instance: instance, username: try name(e["username"]))
            }
        }
        let device = try (o["device"] as? [String: Any]).flatMap(device)
        return HubMe(user: user, services: services, device: device)
    }

    private static func device(_ d: [String: Any]) throws -> HubDevice? {
        guard let id = try name(d["id"]), isId(id), let name = try name(d["name"]) else { return nil }
        return HubDevice(id: id, name: name, kind: try self.name(d["kind"]).flatMap(HubDeviceKind.init(rawValue:)) ?? .other)
    }

    /// A string of at most `maxNameBytes`; nil when absent or null; an odd answer when it's another type or too long.
    private static func name(_ value: Any?) throws -> String? {
        guard let value, !(value is NSNull) else { return nil }
        guard let s = value as? String, s.utf8.count <= maxNameBytes else { throw HubError.badAnswer }
        return s
    }

    /// A whole number sent as a JSON number (never a string or a boolean).
    private static func int(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              Double(n.int64Value) == n.doubleValue, abs(n.int64Value) < 1_000_000 else { return nil }
        return Int(exactly: n.int64Value)
    }

    /// An id: 1–64 of letters, digits, `_` and `-`.
    static func isId(_ s: String) -> Bool { HubTokens.isPlain(s, maxLength: 64, extra: "_-") }
}

/// Round 43 I1 (D651; plan D-P5): the shapes of what the server issues. A token or key in any other shape is refused,
/// so nothing a server sends can end a header or carry another value.
public enum HubTokens {
    static let tokenLength = 43

    /// `mgpd_` and 43 base64url characters.
    public static func isDeviceToken(_ s: String) -> Bool { isIssued(s, prefix: "mgpd_") }
    /// `mgpl_` and 43 base64url characters.
    public static func isLibraryKey(_ s: String) -> Bool { isIssued(s, prefix: "mgpl_") }
    /// A service's instance id: 1–64 letters and digits (the server sends 16 hex).
    public static func isInstance(_ s: String) -> Bool { isPlain(s, maxLength: 64, extra: "") }

    private static func isIssued(_ s: String, prefix: String) -> Bool {
        s.hasPrefix(prefix) && isPlain(String(s.dropFirst(prefix.count)), maxLength: tokenLength, extra: "_-")
            && s.utf8.count == prefix.utf8.count + tokenLength
    }

    static func isPlain(_ s: String, maxLength: Int, extra: String) -> Bool {
        let extras = Set(extra.unicodeScalars)
        return (1...maxLength).contains(s.utf8.count) && s.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || extras.contains($0)
        }
    }
}
