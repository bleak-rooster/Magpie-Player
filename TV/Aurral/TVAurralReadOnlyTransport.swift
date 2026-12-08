import Foundation
import MagpieCore

/// Round 33 A1 fix round 1 (security S-M3; D519): the TV's run-time read-only guard for Aurral, under the source pin.
/// `TVAurral` hands `AurralClient` only this transport, which sends nothing but the exact calls the TV makes to the
/// Aurral it was made for: `GET api/health`, `GET api/playlists/status`, `POST api/auth/login` and `POST api/auth/logout`,
/// with no query, on the same scheme, host and port, under the address's own path. Anything else (a start, a download,
/// a retry, any write a later change might reach for) throws `Refused` before a request leaves the TV, whatever the
/// client was asked. The pairs are pinned whole in `scripts/check-writes.sh`.
/// Round 34 D1 (owner, 2026-12-08; proposed D527): and `GET api/health/bootstrap`, a read: its contract and user tell
/// the TV's Discover whether Aurral 3's file paths can be read as the phone reads them (D361).
struct TVAurralReadOnlyTransport: HTTPTransport {
    /// The only calls the TV sends to Aurral (method, path under the address).
    static let allowed: Set<Pair> = [
        Pair("GET", "api/health"),
        Pair("GET", "api/health/bootstrap"),   // Round 34 D1: the contract and the user (a read)
        Pair("GET", "api/playlists/status"),
        // G1 allowlist: tv aurral session (the session's sign-in and sign-out, D514)
        Pair("POST", "api/auth/login"),
        Pair("POST", "api/auth/logout"),
    ]

    struct Pair: Hashable, Sendable {
        let method: String
        let path: String
        init(_ method: String, _ path: String) { self.method = method; self.path = path }
    }

    /// What was refused (no address, user or secret in it).
    struct Refused: Error, Equatable, Sendable {
        let method: String
        let path: String
    }

    let base: URL
    private let inner: HTTPTransport

    init(base: URL, inner: HTTPTransport) {
        self.base = base
        self.inner = inner
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try check(request)
        return try await inner.send(request)
    }

    func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        try check(request)
        return try await inner.send(request, maxBytes: maxBytes)
    }

    /// Throws unless `request` is one of `allowed` to this Aurral.
    func check(_ request: URLRequest) throws {
        let method = (request.httpMethod ?? "GET").uppercased()
        guard let url = request.url,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let home = URLComponents(url: base, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == home.scheme?.lowercased(),
              parts.host?.lowercased() == home.host?.lowercased(),
              parts.port == home.port,
              parts.percentEncodedQuery == nil, parts.fragment == nil, parts.user == nil, parts.password == nil
        else { throw Refused(method: method, path: "") }
        let prefix = home.percentEncodedPath.hasSuffix("/") ? home.percentEncodedPath : home.percentEncodedPath + "/"
        let full = parts.percentEncodedPath
        guard full.hasPrefix(prefix) else { throw Refused(method: method, path: "") }
        let path = String(full.dropFirst(prefix.count))
        guard Self.allowed.contains(Pair(method, path)) else { throw Refused(method: method, path: path) }
    }
}
