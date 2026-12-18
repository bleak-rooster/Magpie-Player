import CryptoKit
import Foundation
import HubKit
import MagpieCore
import os

/// Round 43 I1 (owner, 2026-12-18; D657): a stand-in Magpie server, in this process only, answering plan §4 the way the
/// web container does (its shapes are the shared fixtures' shapes: `HubKitTests` reads them through it).
///
/// - `GET hub/api/info`, the device sign-in (`POST hub/api/devices`), `GET hub/api/me` and the sign-out; a bearer from
///   a device it issued, checked on every other call (`signed_out` otherwise); `X-Magpie-Client: 1` on every non-GET.
/// - `hub/<kind>/…` for the five services: the clients' own credentials stripped (query `u t s p apiKey jwt token`,
///   headers `Authorization`, `Cookie`, `X-Api-Key`, `X-ND-Authorization`, `X-Magpie-AM-Session`), the stored sign-in
///   injected, and the request forwarded to the stub set for that kind (`MockTransport`, `StubAurral`,
///   `StubAurralSubsonic`, `StubAudioMuse`, `FakeSlskd`, …), which records what it was sent. Navidrome's, Aurral's and
///   AudioMuse-AI's sign-ins are answered here with the placeholder session (§4.5); Aurral's logout never leaves.
///   `Set-Cookie`, `X-ND-Authorization` and `WWW-Authenticate` never come back from a service.
/// - Media reads without a bearer: `u` (the Magpie username), `t` = md5(library key + `s`), only on the §4.2 reads.
/// - `hub/ext/{listenbrainz,labs,musicbrainz,lrclib}/…` forwarded to the outside stub at the real host (the user's
///   ListenBrainz token injected), and `hub/ext/art/<base64url>` as a plain image GET (the host list is the real
///   server's and I2's to check, not this stub's).
///
/// It answers only its own origin and fails every other request without sending it.
public final class StubHub: HTTPTransport, @unchecked Sendable {
    public static let defaultBase = URL(string: "https://music.example")!
    public static let defaultUsername = "jordan"
    public static let defaultPassword = "test-password-not-real"

    /// A service sign-in the user saved (Navidrome, Aurral, AudioMuse-AI) or the admin's key (Lidarr, slskd).
    public enum SignIn: Sendable {
        case password(username: String, password: String)
        case apiKey(String)
    }

    struct Upstream {
        var base: URL
        var transport: HTTPTransport
        var signIn: SignIn?
        var instance: String
    }

    struct Device {
        var id: String
        var token: String
        var libraryKey: String
        var name: String
        var kind: HubDeviceKind
        var revoked = false
    }

    private struct State {
        var state = "ready"
        var api = 1
        var directSignIn = true
        var isAdmin = false
        var mustChangePassword = false
        var lidarrAllowed = true
        var slskdAllowed = true
        var listenBrainz: (token: String, username: String)?
        var upstreams: [HubServiceKind: Upstream] = [:]
        var refused: Set<HubServiceKind> = []
        var devices: [Device] = []
        var outside: HTTPTransport?
        var requests: [URLRequest] = []
        /// Upstream sessions (§4.5): Navidrome's JWT (with its user), Aurral's token (with its user), AudioMuse-AI's.
        var navidrome: (jwt: String, id: String, isAdmin: Bool, name: String)?
        var aurral: (token: String, login: Data)?   // the login's expiresAt and user, as JSON
        var audioMuse: (name: String, token: String)?
    }

    public let base: URL
    public let username: String
    private let password: String
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(base: URL = StubHub.defaultBase, username: String = StubHub.defaultUsername,
                password: String = StubHub.defaultPassword) {
        self.base = base; self.username = username; self.password = password
    }

    // MARK: - How it is set up

    /// `ready`, `setup`, `off` or `unavailable` (or anything else, to test an unknown state).
    public func setState(_ value: String) { state.withLock { $0.state = value } }
    public func setAPI(_ value: Int) { state.withLock { $0.api = value } }
    public func setMustChangePassword(_ on: Bool) { state.withLock { $0.mustChangePassword = on } }
    public func setAdmin(_ on: Bool) { state.withLock { $0.isAdmin = on } }
    /// The admin's per-user switches (D-P9).
    public func setPermissions(lidarr: Bool, slskd: Bool) { state.withLock { $0.lidarrAllowed = lidarr; $0.slskdAllowed = slskd } }
    public func setListenBrainz(token: String?, username: String = StubHub.defaultUsername) {
        state.withLock { $0.listenBrainz = token.map { ($0, username) } }
    }
    /// Where `hub/ext/…` goes (the real outside hosts, answered by a stub).
    public func setOutside(_ transport: HTTPTransport?) { state.withLock { $0.outside = transport } }

    /// The admin sets a service (a new instance id each time, D-P15); `signIn` nil: this user saved none.
    @discardableResult
    public func setUpstream(_ kind: HubServiceKind, base: URL, transport: HTTPTransport, signIn: SignIn?) -> String {
        let instance = Self.random(hex: 16)
        state.withLock { s in
            s.upstreams[kind] = Upstream(base: base, transport: transport, signIn: signIn, instance: instance)
            s.refused.remove(kind)
            switch kind {
            case .navidrome: s.navidrome = nil
            case .aurral: s.aurral = nil
            case .audiomuse: s.audioMuse = nil
            default: break
            }
        }
        return instance
    }

    public func removeUpstream(_ kind: HubServiceKind) { state.withLock { _ = $0.upstreams.removeValue(forKey: kind) } }

    public func instance(of kind: HubServiceKind) -> String? { state.withLock { $0.upstreams[kind]?.instance } }

    /// A device signed in without the sign-in call (tests that start signed in).
    public func issueDevice(name: String = "iPhone", kind: HubDeviceKind = .iphone) -> HubDeviceCredential {
        let device = Device(id: "d_" + Self.random(hex: 16), token: "mgpd_" + Self.random(base64url: 43),
                            libraryKey: "mgpl_" + Self.random(base64url: 43), name: name, kind: kind)
        state.withLock { $0.devices.append(device) }
        return HubDeviceCredential(deviceId: device.id, deviceToken: device.token, libraryKey: device.libraryKey)
    }

    /// "Sign out everywhere": every device's token and library key stop working at once.
    public func revokeAll() { state.withLock { s in for i in s.devices.indices { s.devices[i].revoked = true } } }

    /// What it was sent, in order.
    public var requests: [URLRequest] { state.withLock { $0.requests } }
    public var activeDevices: Int { state.withLock { $0.devices.filter { !$0.revoked }.count } }

    // MARK: - HTTPTransport

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        state.withLock { $0.requests.append(request) }
        guard let url = request.url, HubTransport.isSameOrigin(url, base) else { throw URLError(.cannotFindHost) }
        let full = url.path(percentEncoded: true)
        let prefix = base.path(percentEncoded: true).hasSuffix("/") ? base.path(percentEncoded: true) : base.path(percentEncoded: true) + "/"
        guard full.hasPrefix(prefix) else { return Self.reply(url, 404) }
        let path = String(full.dropFirst(prefix.count))
        let method = (request.httpMethod ?? "GET").uppercased()
        guard path.hasPrefix("hub/") else { return Self.reply(url, 404) }
        if method != "GET", request.value(forHTTPHeaderField: "X-Magpie-Client") != "1" { return Self.refusal(url, .badRequest) }
        let snapshot = state.withLock { ($0.state, $0.api, $0.directSignIn) }
        if path == "hub/api/info", method == "GET" {
            return Self.json(url, 200, ["magpie": "hub", "api": snapshot.1, "state": snapshot.0, "directSignIn": snapshot.2])
        }
        guard snapshot.0 == "ready" || snapshot.0 == "setup" else { return Self.refusal(url, .hubUnavailable) }
        if path == "hub/api/devices", method == Self.verbs.post { return signIn(request, url) }
        guard let device = principal(request, path: path, method: method) else { return Self.refusal(url, .signedOut) }
        switch (method, path) {
        case ("GET", "hub/api/me"): return Self.json(url, 200, me(device))
        case (Self.verbs.delete, "hub/api/devices/current"):
            state.withLock { s in if let i = s.devices.firstIndex(where: { $0.id == device.id }) { s.devices[i].revoked = true } }
            return Self.reply(url, 204)
        default: break
        }
        let parts = path.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return Self.reply(url, 404) }
        if parts[1] == "ext" { return try await outside(request, rest: parts[2]) }
        guard let kind = HubServiceKind(rawValue: parts[1]), kind != .listenbrainz else { return Self.reply(url, 404) }
        return try await proxy(request, kind: kind, rest: parts[2])
    }

    // MARK: - Accounts

    // G1 allowlist: stub hub (the verbs it answers and the sign-ins it sends to in-process stubs; nothing leaves)
    static let verbs = (post: "POST", delete: "DELETE")

    private func signIn(_ request: URLRequest, _ url: URL) -> (Data, HTTPURLResponse) {
        guard let body = request.httpBody, let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let user = o["username"] as? String, let pass = o["password"] as? String,
              let name = o["deviceName"] as? String, let kind = (o["deviceKind"] as? String).flatMap(HubDeviceKind.init(rawValue:)),
              kind != .browser, kind != .other else { return Self.refusal(url, .badRequest) }
        guard user.lowercased() == username, pass == password else { return Self.refusal(url, .wrongSignIn) }
        if state.withLock({ $0.mustChangePassword }) { return Self.refusal(url, .passwordChangeRequired) }
        let credential = issueDevice(name: name, kind: kind)
        let device = state.withLock { $0.devices.first { $0.id == credential.deviceId } }
        guard let device else { return Self.reply(url, 500) }
        return Self.json(url, 201, ["deviceId": device.id, "deviceToken": device.token, "libraryKey": device.libraryKey,
                                    "me": me(device)])
    }

    /// The device a request comes from: its bearer, or on a media read without one, the library-key token (§4.2).
    private func principal(_ request: URLRequest, path: String, method: String) -> Device? {
        let devices = state.withLock { $0.devices.filter { !$0.revoked } }
        if let header = request.value(forHTTPHeaderField: "Authorization") {
            guard header.hasPrefix("Bearer ") else { return nil }
            let token = String(header.dropFirst(7))
            return devices.first { $0.token == token }
        }
        guard method == "GET", Self.isMediaRead(path), let url = request.url else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("u")?.lowercased() == username, let t = value("t"), let s = value("s"),
              (6...64).contains(s.count), s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return devices.first { Self.md5Hex($0.libraryKey + s) == t.lowercased() }
    }

    static func isMediaRead(_ path: String) -> Bool {
        func strip(_ s: String) -> String { s.hasSuffix(".view") ? String(s.dropLast(5)) : s }
        let p = strip(path)
        return ["stream", "download", "getCoverArt"].contains { p == "hub/navidrome/rest/\($0)" }
            || ["stream", "download", "getCoverArt", "artistImage"].contains { p == "hub/aurral/rest/\($0)" }
    }

    private func me(_ device: Device) -> [String: Any] {
        let s = state.withLock { $0 }
        var services: [String: Any] = [:]
        for kind in HubServiceKind.allCases {
            if kind == .listenbrainz {
                services[kind.rawValue] = s.listenBrainz.map { ["state": "ready", "username": $0.username] } ?? ["state": "not_set_up"]
                continue
            }
            guard let upstream = s.upstreams[kind] else { services[kind.rawValue] = ["state": "not_set_up"]; continue }
            var entry: [String: Any] = ["instance": upstream.instance]
            if (kind == .lidarr && !s.lidarrAllowed) || (kind == .slskd && !s.slskdAllowed) {
                entry["state"] = "not_permitted"
            } else if let signIn = upstream.signIn {
                entry["state"] = s.refused.contains(kind) ? "sign_in_refused" : "ready"
                if case .password(let user, _) = signIn { entry["username"] = user }
            } else {
                entry["state"] = "needs_sign_in"
            }
            services[kind.rawValue] = entry
        }
        return ["user": ["id": "u_5d1c0e9a2b7f4c38", "username": username, "isAdmin": s.isAdmin,
                         "mustChangePassword": s.mustChangePassword],
                "services": services,
                "device": ["id": device.id, "name": device.name, "kind": device.kind.rawValue]]
    }

    // MARK: - The five services

    static let strippedQuery: Set<String> = ["u", "t", "s", "p", "apikey", "jwt", "token"]
    static let strippedHeaders: Set<String> = ["authorization", "cookie", "x-api-key", "x-nd-authorization", "x-magpie-am-session"]
    static let strippedAnswerHeaders: Set<String> = ["set-cookie", "x-nd-authorization", "www-authenticate"]

    private func proxy(_ request: URLRequest, kind: HubServiceKind, rest: String) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? base
        let (upstream, allowed, refused) = state.withLock { s in
            (s.upstreams[kind], kind == .lidarr ? s.lidarrAllowed : kind == .slskd ? s.slskdAllowed : true, s.refused.contains(kind))
        }
        guard let upstream else { return Self.refusal(url, .notSetUp) }
        guard allowed else { return Self.refusal(url, .notPermitted) }
        guard let signIn = upstream.signIn else { return Self.refusal(url, .serviceSignInNeeded) }
        _ = refused
        let method = (request.httpMethod ?? "GET").uppercased()
        guard var forward = stripped(request, to: upstream.base, rest: rest) else { return Self.reply(url, 400) }
        switch (kind, signIn) {
        case (.lidarr, .apiKey(let key)):
            forward.setValue(key, forHTTPHeaderField: "X-Api-Key")
            return try await relay(forward, upstream, answeringAt: url)
        case (.slskd, .apiKey(let key)):
            forward.setValue(key, forHTTPHeaderField: "X-API-Key")
            return try await relay(forward, upstream, answeringAt: url)
        case (.navidrome, .password(let user, let pass)):
            if rest == "auth/login", method == Self.verbs.post { return try await navidromeSignIn(upstream, user, pass, url, request) }
            if rest.hasPrefix("rest/") { return try await relay(Self.subsonic(forward, user, pass), upstream, answeringAt: url) }
            if rest.hasPrefix("api/") {
                return try await withSession(url, kind) { fresh in
                    guard let jwt = try await self.navidromeJWT(upstream, user, pass, fresh: fresh) else { return nil }
                    forward.setValue("Bearer \(jwt)", forHTTPHeaderField: "X-ND-Authorization")
                    let (data, response) = try await forwardSend(upstream, forward)
                    if let refreshed = response.value(forHTTPHeaderField: "X-ND-Authorization")?.replacingOccurrences(of: "Bearer ", with: ""),
                       !refreshed.isEmpty {
                        self.state.withLock { s in s.navidrome?.jwt = refreshed }
                    }
                    return (data, response)
                }
            }
            return try await relay(forward, upstream, answeringAt: url)
        case (.aurral, .password(let user, let pass)):
            if rest == "api/auth/login", method == Self.verbs.post { return try await aurralSignIn(upstream, user, pass, url) }
            if rest == "api/auth/logout", method == Self.verbs.post { return Self.json(url, 200, [String: Any]()) }
            if rest.hasPrefix("rest/") { return try await relay(Self.subsonic(forward, user, pass), upstream, answeringAt: url) }
            if Self.isOpenAurral(rest, method: method) { return try await relay(forward, upstream, answeringAt: url) }
            return try await withSession(url, kind) { fresh in
                guard let token = try await self.aurralToken(upstream, user, pass, fresh: fresh) else { return nil }
                forward.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                return try await forwardSend(upstream, forward)
            }
        case (.audiomuse, .password(let user, let pass)):
            if rest == "auth", method == Self.verbs.post { return try await audioMuseSignIn(upstream, user, pass, url) }
            return try await withSession(url, kind) { fresh in
                guard let cookie = try await self.audioMuseCookie(upstream, user, pass, fresh: fresh) else { return nil }
                forward.setValue(cookie, forHTTPHeaderField: "Cookie")
                return try await forwardSend(upstream, forward)
            }
        default:
            return Self.refusal(url, .serviceSignInNeeded)
        }
    }

    /// Aurral's open routes (§4.5): its health, image-proxy files and preview clips go without a credential.
    static func isOpenAurral(_ rest: String, method: String) -> Bool {
        method == "GET" && (rest == "api/health" || rest.hasPrefix("api/image-proxy/") || rest.hasPrefix("api/deezer/preview/"))
    }

    /// Sends with the upstream session; a 401 (or a refused sign-in: nil) signs in again once, then the service's
    /// sign-in counts as refused (`service_sign_in_refused`).
    private func withSession(_ url: URL, _ kind: HubServiceKind,
                             _ send: (Bool) async throws -> (Data, HTTPURLResponse)?) async throws -> (Data, HTTPURLResponse) {
        for fresh in [false, true] {
            guard let (data, response) = try await send(fresh) else { break }
            if response.statusCode == 401 { continue }
            return Self.cleaned(data, response, at: url)
        }
        state.withLock { _ = $0.refused.insert(kind) }
        return Self.refusal(url, .serviceSignInRefused)
    }

    /// `request` aimed at the service: under its base, without the clients' own credentials.
    private func stripped(_ request: URLRequest, to upstreamBase: URL, rest: String) -> URLRequest? {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems } ?? []
        let kept = items.filter { !Self.strippedQuery.contains(($0.name.removingPercentEncoding ?? $0.name).lowercased()) }
        var text = upstreamBase.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        text += "/" + rest
        if !kept.isEmpty { text += "?" + kept.map { item in item.value.map { "\(item.name)=\($0)" } ?? item.name }.joined(separator: "&") }
        guard let target = URL(string: text) else { return nil }
        var forward = request
        forward.url = target
        for name in (request.allHTTPHeaderFields ?? [:]).keys where Self.strippedHeaders.contains(name.lowercased()) {
            forward.setValue(nil, forHTTPHeaderField: name)
        }
        forward.setValue(nil, forHTTPHeaderField: "X-Magpie-Client")
        return forward
    }

    /// A `/rest` call signed with the stored sign-in: `u`, a fresh 12-character salt, `t` = md5(password + salt).
    static func subsonic(_ request: URLRequest, _ user: String, _ pass: String) -> URLRequest {
        guard let url = request.url, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return request }
        let salt = random(alphanumeric: 12)
        c.queryItems = [URLQueryItem(name: "u", value: user), URLQueryItem(name: "t", value: md5Hex(pass + salt)),
                        URLQueryItem(name: "s", value: salt)] + (c.queryItems ?? [])
        var signed = request
        signed.url = c.url
        return signed
    }

    /// One request to the service's stub.
    private func forwardSend(_ upstream: Upstream, _ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let transport = upstream.transport
        return try await transport.send(request)
    }

    private func relay(_ request: URLRequest, _ upstream: Upstream, answeringAt url: URL) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await forwardSend(upstream, request)
        return Self.cleaned(data, response, at: url)
    }

    // MARK: - Emulated sign-ins (§4.5)

    private func navidromeSignIn(_ upstream: Upstream, _ user: String, _ pass: String, _ url: URL,
                                 _ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard try await navidromeJWT(upstream, user, pass, fresh: true) != nil,
              let login = state.withLock({ $0.navidrome }) else {
            state.withLock { _ = $0.refused.insert(.navidrome) }
            return Self.refusal(url, .serviceSignInRefused)
        }
        let device = principalDevice(request)
        let salt = Self.random(alphanumeric: 12)
        return Self.json(url, 200, ["id": login.id, "isAdmin": login.isAdmin, "name": login.name, "username": username,
                                    "token": HubPlaceholders.session,
                                    "subsonicToken": Self.md5Hex((device?.libraryKey ?? "") + salt), "subsonicSalt": salt])
    }

    private func principalDevice(_ request: URLRequest) -> Device? {
        guard let header = request.value(forHTTPHeaderField: "Authorization"), header.hasPrefix("Bearer ") else { return nil }
        let token = String(header.dropFirst(7))
        return state.withLock { $0.devices.first { $0.token == token && !$0.revoked } }
    }

    /// Navidrome's JWT: the kept one, or a fresh `auth/login`; nil when the service refused the sign-in.
    private func navidromeJWT(_ upstream: Upstream, _ user: String, _ pass: String, fresh: Bool) async throws -> String? {
        if !fresh, let jwt = state.withLock({ $0.navidrome?.jwt }) { return jwt }
        let (data, response) = try await forwardSend(upstream, post(upstream, "auth/login", ["username": user, "password": pass]))
        guard (200..<300).contains(response.statusCode), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let jwt = o["token"] as? String else { return nil }
        let id = o["id"] as? String ?? "", isAdmin = o["isAdmin"] as? Bool ?? false, name = o["name"] as? String ?? user
        state.withLock { $0.navidrome = (jwt, id, isAdmin, name) }
        return jwt
    }

    private func aurralSignIn(_ upstream: Upstream, _ user: String, _ pass: String, _ url: URL) async throws -> (Data, HTTPURLResponse) {
        guard try await aurralToken(upstream, user, pass, fresh: true) != nil, let login = state.withLock({ $0.aurral }) else {
            state.withLock { _ = $0.refused.insert(.aurral) }
            return Self.refusal(url, .serviceSignInRefused)
        }
        let kept = (try? JSONSerialization.jsonObject(with: login.login)) as? [String: Any] ?? [:]
        return Self.json(url, 200, ["token": HubPlaceholders.session, "expiresAt": kept["expiresAt"] ?? NSNull(),
                                    "user": kept["user"] ?? NSNull()])
    }

    private func aurralToken(_ upstream: Upstream, _ user: String, _ pass: String, fresh: Bool) async throws -> String? {
        if !fresh, let token = state.withLock({ $0.aurral?.token }) { return token }
        let (data, response) = try await forwardSend(upstream, post(upstream, "api/auth/login", ["username": user, "password": pass]))
        guard (200..<300).contains(response.statusCode), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = o["token"] as? String, let who = o["user"] else { return nil }
        let login = (try? JSONSerialization.data(withJSONObject: ["expiresAt": o["expiresAt"] ?? NSNull(), "user": who])) ?? Data()
        state.withLock { $0.aurral = (token, login) }
        return token
    }

    private func audioMuseSignIn(_ upstream: Upstream, _ user: String, _ pass: String, _ url: URL) async throws -> (Data, HTTPURLResponse) {
        var sign = post(upstream, "auth", ["user": user, "password": pass])
        sign.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        let (_, response) = try await forwardSend(upstream, sign)
        if response.statusCode == 404 { return Self.reply(url, 404) }
        guard (200..<300).contains(response.statusCode), let cookie = Self.cookie(response.value(forHTTPHeaderField: "Set-Cookie")) else {
            state.withLock { _ = $0.refused.insert(.audiomuse) }
            return Self.refusal(url, .serviceSignInRefused)
        }
        state.withLock { $0.audioMuse = cookie }
        let secure = base.scheme?.lowercased() == "https" ? "; Secure" : ""
        let given = "audiomuse_jwt=\(HubPlaceholders.session); Path=\(base.path(percentEncoded: true).hasSuffix("/") ? base.path(percentEncoded: true) : base.path(percentEncoded: true) + "/")hub/audiomuse; HttpOnly; SameSite=Strict; Max-Age=28800\(secure)"
        return Self.json(url, 200, ["session": HubPlaceholders.session], headers: ["Set-Cookie": given])
    }

    private func audioMuseCookie(_ upstream: Upstream, _ user: String, _ pass: String, fresh: Bool) async throws -> String? {
        if !fresh, let kept = state.withLock({ $0.audioMuse }) { return "\(kept.name)=\(kept.token)" }
        var sign = post(upstream, "auth", ["user": user, "password": pass])
        sign.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        let (_, response) = try await forwardSend(upstream, sign)
        guard (200..<300).contains(response.statusCode), let cookie = Self.cookie(response.value(forHTTPHeaderField: "Set-Cookie")) else {
            return nil
        }
        state.withLock { $0.audioMuse = cookie }
        return "\(cookie.name)=\(cookie.token)"
    }

    /// The one `name=value` a sign-in's `Set-Cookie` gives.
    static func cookie(_ header: String?) -> (name: String, token: String)? {
        let pair = (header ?? "").prefix { $0 != ";" }.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { return nil }
        return (pair[0], pair[1])
    }

    private func post(_ upstream: Upstream, _ path: String, _ body: [String: String]) -> URLRequest {
        var text = upstream.base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        var request = URLRequest(url: URL(string: text + "/" + path) ?? upstream.base)
        let method = Self.verbs.post
        // G1 allowlist: stub hub (its sign-in to an in-process stub service)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: - Outside services (D-P18, D-P22)

    static func outsideBase(_ service: String) -> URL? {
        switch service {
        case "listenbrainz": URL(string: "https://api.listenbrainz.org")
        case "labs": URL(string: "https://labs.api.listenbrainz.org")
        case "musicbrainz": URL(string: "https://musicbrainz.org")
        case "lrclib": URL(string: "https://\(LrcLib.getURL.host() ?? "")")
        default: nil
        }
    }

    private func outside(_ request: URLRequest, rest: String) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? base
        guard let outside = state.withLock({ $0.outside }) else { return Self.reply(url, 502) }
        let parts = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return Self.reply(url, 404) }
        if parts[0] == "art" {
            guard request.httpMethod ?? "GET" == "GET", let picture = Self.base64url(parts[1]), picture.scheme == "https" else {
                return Self.json(url, 403, ["magpieProxyError": "not_allowed"])
            }
            var get = URLRequest(url: picture)
            get.setValue("image/*", forHTTPHeaderField: "Accept")
            let transport = outside
            let (data, response) = try await transport.send(get)
            return Self.cleaned(data, response, at: url)
        }
        guard let target = Self.outsideBase(parts[0]), var forward = stripped(request, to: target, rest: parts[1]) else {
            return Self.reply(url, 404)
        }
        if parts[0] == "listenbrainz" {
            guard let token = state.withLock({ $0.listenBrainz?.token }) else { return Self.refusal(url, .notSetUp) }
            forward.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        }
        let transport = outside
        let (data, response) = try await transport.send(forward)
        return Self.cleaned(data, response, at: url)
    }

    static func base64url(_ text: String) -> URL? {
        var b = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b).flatMap { String(data: $0, encoding: .utf8) }.flatMap(URL.init(string:))
    }

    // MARK: - Answers

    static func cleaned(_ data: Data, _ response: HTTPURLResponse, at url: URL) -> (Data, HTTPURLResponse) {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let k = key as? String, let v = value as? String, !strippedAnswerHeaders.contains(k.lowercased()) else { continue }
            headers[k] = v
        }
        return (data, http(url, response.statusCode, headers))
    }

    static func refusal(_ url: URL, _ code: HubErrorCode) -> (Data, HTTPURLResponse) {
        var headers = ["X-Magpie-Hub-Error": code.rawValue, "X-Magpie-Refusal": "1", "Content-Type": "application/json"]
        if code == .busy { headers["Retry-After"] = "60" }
        return (Data("{\"magpieHubError\":\"\(code.rawValue)\"}".utf8), http(url, code.status, headers))
    }

    static func json(_ url: URL, _ status: Int, _ object: Any, headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return (data, http(url, status, headers.merging(["Content-Type": "application/json"]) { a, _ in a }))
    }

    static func reply(_ url: URL, _ status: Int) -> (Data, HTTPURLResponse) { (Data(), http(url, status, [:])) }

    static func http(_ url: URL, _ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
            ?? HTTPURLResponse()
    }

    // MARK: - Helpers

    static func md5Hex(_ s: String) -> String { Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }

    static func random(hex count: Int) -> String { random(from: "0123456789abcdef", count) }
    static func random(alphanumeric count: Int) -> String { random(from: "abcdefghijklmnopqrstuvwxyz0123456789", count) }
    static func random(base64url count: Int) -> String {
        random(from: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_", count)
    }

    private static func random(from alphabet: String, _ count: Int) -> String {
        let letters = Array(alphabet)
        var generator = SystemRandomNumberGenerator()
        return String((0..<count).map { _ in letters[Int(generator.next(upperBound: UInt64(letters.count)))] })
    }
}
