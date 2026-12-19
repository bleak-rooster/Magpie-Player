import Foundation
import MagpieCore

/// Round 43 I1 (owner, 2026-12-18; D652; plan §5 I1 item 1): signing a device in to a Magpie server, and out.
///
/// `info()` always comes first: nothing else is sent (no password, no token) until the address has answered as a
/// Magpie server (`"magpie": "hub"`) speaking api 1. A newer contract says so (`newerServer`); a server without
/// accounts, or without them yet, says so before any password is sent. Every answer is read capped at 64 KiB with the
/// bounded decoders of `HubContract`. The sign-in and sign-out are the only writes (pinned in `scripts/check-writes.sh`),
/// each carrying `X-Magpie-Client: 1`.
public actor HubClient {
    public nonisolated let base: URL
    private let transport: HTTPTransport
    private let deviceToken: String?
    /// The address proved itself a Magpie server speaking this contract. Fix round 1 (M4): only that is kept; the
    /// server's state is read afresh for every sign-in.
    private var proven = false

    /// `deviceToken`: sent as the bearer on `me()` and `signOut()` (in the app `HubTransport` adds it too).
    public init(base: URL, transport: HTTPTransport, deviceToken: String? = nil) {
        self.base = base
        self.transport = transport
        self.deviceToken = deviceToken.flatMap { HubTokens.isDeviceToken($0) ? $0 : nil }
    }

    /// What the address is: throws `notMagpie` (anything else answered, or not a web address), `newerServer`,
    /// `misdirected`, `transport`, `badAnswer`. A Magpie server in any state answers; the state is the caller's to read.
    public func info() async throws -> HubInfo {
        let (data, response) = try await send(get("hub/api/info", bearer: false))
        if let refusal = HubError.from(response, body: data), refusal == .misdirected { throw refusal }
        guard response.statusCode == 200, let info = try? HubContract.decodeInfo(data), info.isMagpie, info.api >= 1 else {
            throw HubError.notMagpie
        }
        guard info.api == HubContract.api else { throw HubError.newerServer }
        proven = true
        return info
    }

    /// Signs this device in (`POST /hub/api/devices`), after `info()` says the server is ready.
    public func signIn(username: String, password: String, deviceName: String,
                       deviceKind: HubDeviceKind) async throws -> HubSignIn {
        let current = try await info()
        switch current.state {
        case .ready: break
        case .setup: throw HubError.setupNeeded
        case .off: throw HubError.hubOff
        case .unavailable, nil: throw HubError.unavailable
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "username": username, "password": password, "deviceName": Self.deviceName(deviceName, kind: deviceKind),
            "deviceKind": deviceKind.rawValue,
        ], options: [.sortedKeys])
        var request = try request("hub/api/devices")
        // G1 allowlist: hub sign-in (the device's own sign-in to the Magpie server; changes only its devices list)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Magpie-Client")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await send(request)
        guard response.statusCode == 201 || response.statusCode == 200 else { throw Self.failure(response, data) }
        return try HubContract.decodeSignIn(data)
    }

    /// The signed-in user's state (`GET /hub/api/me`).
    public func me() async throws -> HubMe {
        try await proveOnce()
        let (data, response) = try await send(get("hub/api/me", bearer: true))
        guard response.statusCode == 200 else { throw Self.failure(response, data) }
        return try HubContract.decodeMe(data)
    }

    /// Signs this device out at the server (`DELETE /hub/api/devices/current`). Already signed out counts as done.
    /// Fix round 1 (M3): without a device token there is nothing to sign out: `signedOut`, and nothing is sent.
    public func signOut() async throws {
        guard let deviceToken else { throw HubError.signedOut }
        try await proveOnce()
        var request = try request("hub/api/devices/current")
        // G1 allowlist: hub sign-out (the device's own sign-out from the Magpie server)
        request.httpMethod = "DELETE"
        request.setValue("1", forHTTPHeaderField: "X-Magpie-Client")
        request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        if (200..<300).contains(response.statusCode) { return }
        let failure = Self.failure(response, data)
        if failure as? HubError == .signedOut { return }
        throw failure
    }

    // MARK: - Plumbing

    /// The most a device name may be (the server's limit, §4.7).
    static let maxDeviceName = 64

    /// Printable, trimmed, at most 64 characters; the kind's own name when nothing is left.
    static func deviceName(_ name: String, kind: HubDeviceKind) -> String {
        let kept = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format }
        let trimmed = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = String(trimmed.prefix(maxDeviceName))
        if !cut.isEmpty { return cut }
        switch kind {
        case .ipad: return "iPad"
        case .tv: return "Apple TV"
        default: return "iPhone"
        }
    }

    private func proveOnce() async throws {
        if !proven { _ = try await info() }
    }

    /// A request to `path` under the base; `notMagpie` when the base isn't a plain web address (nothing is sent).
    private func request(_ path: String) throws -> URLRequest {
        guard let scheme = base.scheme?.lowercased(), scheme == "http" || scheme == "https", base.host()?.isEmpty == false,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              let url = ServerEndpoint(bases: [base]).url(base, path: path) else { throw HubError.notMagpie }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func get(_ path: String, bearer: Bool) throws -> URLRequest {
        var request = try request(path)
        request.httpMethod = "GET"
        if bearer, let deviceToken { request.setValue("Bearer \(deviceToken)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        Log.request(request, category: "hub")   // method, redacted URL and headers only; never the body
        do { return try await transport.send(request, maxBytes: HubContract.maxAnswerBytes) } catch {
            throw HubError.from(transport: error)
        }
    }

    /// The server's own refusal, or `badAnswer` for anything it didn't name.
    private static func failure(_ response: HTTPURLResponse, _ data: Data) -> any Error {
        HubError.from(response, body: data) ?? HubError.badAnswer
    }
}
