import Foundation
import MagpieCore
import os

/// Round 43 I1 (D653): a signed-in device's Magpie server and token. Never printed whole.
public struct HubCredential: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var base: URL
    public var token: String

    public init(base: URL, token: String) { self.base = base; self.token = token }

    public var description: String { "HubCredential(\(Redactor.sanitize(base)))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["base": Redactor.sanitize(base)]) }
}

/// Round 43 I1 (owner, 2026-12-18; D653; plan §5 I1 item 2, D-P18): in Magpie server mode everything the app sends
/// goes to the Magpie server, and nowhere else.
///
/// - Inactive (no credential): every request passes through untouched; direct mode is byte for byte unchanged.
/// - Active: a request to the server's origin (scheme, host in any case, port with defaults filled in; never one with
///   a user or password) loses the clients' own credentials (`Authorization`, `Cookie`, `X-Api-Key` in any case,
///   `X-ND-Authorization`, `X-Magpie-AM-Session`) and gains `Authorization: Bearer <device token>`, and on anything but
///   a GET `X-Magpie-Client: 1`. A request to any other origin throws `HubError.offHub` and nothing is sent.
///   Fix round 1 (M1): it also loses the query items `p`, `apiKey`, `jwt` and `token` (any case); `u`, `t`, `s` stay
///   (the server strips them on a bearer's request; alone they are a media read's library-key token).
/// - Fix round 1 (M2): a credential whose token isn't `mgpd_` + 43 base64url characters is never used: the transport
///   holds none and refuses every request (`signedOut`), never falling back to sending directly.
/// - An answer saying `X-Magpie-Hub-Error: signed_out` calls `onSignedOut` once per credential.
///
/// The credential is set at run time (`AppModel.transport` is fixed at init), under a lock.
public final class HubTransport: HTTPTransport {
    private struct State {
        var credential: HubCredential?
        /// Fix round 1 (M2): a credential was set whose token isn't Magpie's: nothing is sent until another is set.
        var refusing = false
        var onSignedOut: (@Sendable (HubCredential) -> Void)?
        /// The tokens whose end has been told.
        var told: Set<String> = []
    }

    private let inner: HTTPTransport
    private let state: OSAllocatedUnfairLock<State>

    /// The headers a client sends that the server would strip anyway; never sent to it (compared case-insensitively).
    static let clientCredentialHeaders: Set<String> = ["authorization", "cookie", "x-api-key", "x-nd-authorization",
                                                       "x-magpie-am-session"]

    public init(_ inner: HTTPTransport, credential: HubCredential? = nil,
                onSignedOut: (@Sendable (HubCredential) -> Void)? = nil) {
        self.inner = inner
        let usable = credential.flatMap { HubTokens.isDeviceToken($0.token) ? $0 : nil }
        self.state = OSAllocatedUnfairLock(initialState: State(credential: usable, refusing: credential != nil && usable == nil,
                                                               onSignedOut: onSignedOut))
    }

    public var credential: HubCredential? { state.withLock { $0.credential } }

    /// Signing in sets it; signing out (or being signed out) clears it.
    /// Fix round 1 (M2): a token not in Magpie's shape sets none, and the transport then refuses to send.
    public func setCredential(_ credential: HubCredential?) {
        let usable = credential.flatMap { HubTokens.isDeviceToken($0.token) ? $0 : nil }
        state.withLock { $0.credential = usable; $0.refusing = credential != nil && usable == nil }
    }

    public func setOnSignedOut(_ handler: (@Sendable (HubCredential) -> Void)?) { state.withLock { $0.onSignedOut = handler } }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let (prepared, credential) = try prepare(request) else { return try await inner.send(request) }
        let answer = try await inner.send(prepared)
        noticeSignedOut(answer.1, credential)
        return answer
    }

    public func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        guard let (prepared, credential) = try prepare(request) else { return try await inner.send(request, maxBytes: maxBytes) }
        let answer = try await inner.send(prepared, maxBytes: maxBytes)
        noticeSignedOut(answer.1, credential)
        return answer
    }

    /// Nil while inactive (send it as it is); the request as the server is sent it; `offHub` for anywhere else.
    private func prepare(_ request: URLRequest) throws -> (URLRequest, HubCredential)? {
        let (held, refusing) = state.withLock { ($0.credential, $0.refusing) }
        if refusing { throw HubError.signedOut }
        guard let credential = held else { return nil }
        guard let url = request.url, Self.isSameOrigin(url, credential.base) else { throw HubError.offHub }
        var prepared = request
        prepared.url = Self.withoutQueryCredentials(url)
        for name in (request.allHTTPHeaderFields ?? [:]).keys where Self.clientCredentialHeaders.contains(name.lowercased()) {
            prepared.setValue(nil, forHTTPHeaderField: name)
        }
        prepared.httpShouldHandleCookies = false
        prepared.setValue("Bearer \(credential.token)", forHTTPHeaderField: "Authorization")
        if (request.httpMethod ?? "GET").uppercased() != "GET" { prepared.setValue("1", forHTTPHeaderField: "X-Magpie-Client") }
        return (prepared, credential)
    }

    /// Fix round 1 (M1): the query names dropped on the way to the server (compared case-insensitively).
    static let clientCredentialQuery: Set<String> = ["p", "apikey", "jwt", "token"]

    /// `url` without a password, key or token in its query (the rest of it as it was, encoding included).
    static func withoutQueryCredentials(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let items = parts.percentEncodedQueryItems else {
            return url
        }
        let kept = items.filter { !clientCredentialQuery.contains(($0.name.removingPercentEncoding ?? $0.name).lowercased()) }
        guard kept.count != items.count else { return url }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.url ?? url
    }

    private func noticeSignedOut(_ response: HTTPURLResponse, _ credential: HubCredential) {
        guard response.value(forHTTPHeaderField: "X-Magpie-Hub-Error")?.trimmingCharacters(in: .whitespaces)
                == HubErrorCode.signedOut.rawValue else { return }
        let handler = state.withLock { s -> (@Sendable (HubCredential) -> Void)? in
            guard s.told.insert(credential.token).inserted else { return nil }
            return s.onSignedOut
        }
        handler?(credential)
    }

    /// Scheme, host (case-insensitively) and port (defaults filled in); a URL with a user or password is never the
    /// server's.
    public static func isSameOrigin(_ url: URL, _ base: URL) -> Bool {
        guard url.user == nil, url.password == nil, let scheme = url.scheme?.lowercased(),
              scheme == base.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host()?.lowercased(), !host.isEmpty, host == base.host()?.lowercased() else { return false }
        let defaultPort = scheme == "https" ? 443 : 80
        return (url.port ?? defaultPort) == (base.port ?? defaultPort)
    }
}
