import Foundation
import MagpieCore

/// Round 29 D (owner, 2026-11-23): the library's pictures stay on Aurral's saved origin (D373; plan decision 11: no
/// direct calls to Deezer or Apple from the phone). Aurral 3 builds `artistImageUrl` from the request's Host header and
/// protocol (so behind a proxy it can name another scheme or host than Magpie's saved address), and `getCoverArt` may
/// 302-redirect to `resolveArtworkUrl`: normally its own `/api/image-proxy/<key>`, but a raw string starting with `/`
/// passes through (plan §2.2).
public enum LibraryArtOrigin {
    /// A picture refused: off the saved origin, a refused media host, too many hops, or not a picture.
    public struct Refused: Error, Sendable, Equatable {}

    /// Redirects `fetchCover` follows itself for one cover, at most. Fix round 1 (M4): over the app's
    /// `URLSessionTransport`, URLSession follows a same-origin hop on its own (`SameOriginRedirects`) and only hands back
    /// a 3xx it refused (another origin, a keyed request); only those handed-back 3xx answers (or every 3xx, from a
    /// transport that never follows) are counted here. Either way an answer is checked where it landed.
    public static let maxHops = 3
    /// A cover bigger than this isn't one.
    public static let maxBytes = 16 * 1024 * 1024
    static let artistImagePath = "/rest/artistImage"
    static let maxSigBytes = 512

    /// An `artistImageUrl` rebuilt on `base` (the saved Aurral address, its path kept): kept only when its path is
    /// `/rest/artistImage` (or that under the saved base's path) and its query is exactly one non-empty `id` (≤ 1,024
    /// bytes) and one non-empty `sig` (≤ 512 bytes); the scheme and host it named are not used. Anything else is nil: a
    /// link with a user or password, a fragment, another path, another or a repeated query item, a non-web scheme, or a
    /// host `RefusedMediaHosts` refuses (Aurral naming one is never followed, rebuilt or not).
    public static func rebuild(_ raw: String, on base: URL) -> URL? {
        guard let parts = URLComponents(string: raw), parts.user == nil, parts.password == nil, parts.fragment == nil,
              !RefusedMediaHosts.refuses(base) else { return nil }
        if let scheme = parts.scheme?.lowercased() {
            guard scheme == "http" || scheme == "https", let host = parts.host, !host.isEmpty,
                  !RefusedMediaHosts.refuses(host: host) else { return nil }
        } else if parts.host != nil {
            return nil   // `//host/…`: a host without a scheme
        }
        let basePath = URLComponents(url: base, resolvingAgainstBaseURL: false)?.path ?? ""
        let trimmed = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        guard parts.path == artistImagePath || (!trimmed.isEmpty && parts.path == trimmed + artistImagePath) else { return nil }
        let items = parts.queryItems ?? []
        guard items.count == 2, Set(items.map(\.name)) == ["id", "sig"],
              let id = items.first(where: { $0.name == "id" })?.value, !id.isEmpty, LibraryIds.fits(id),
              let sig = items.first(where: { $0.name == "sig" })?.value, !sig.isEmpty, sig.utf8.count <= maxSigBytes
        else { return nil }
        return ServerEndpoint(bases: [base]).url(base, path: "rest/artistImage",
                                                 query: [URLQueryItem(name: "id", value: id), URLQueryItem(name: "sig", value: sig)])
    }

    /// One library cover (`url`: a `coverArtURL` on `base`), through `transport` (the app's gated one). A GET with no
    /// Authorization header and no cookies. A 3xx handed back to it is followed only when `LibraryArtRedirects` allows
    /// its target (the saved origin, never a refused media host), at most `maxHops` (hops URLSession followed itself,
    /// same-origin only, aren't counted); an answer that landed off the saved origin is refused. Only a 200 `image/*`
    /// of at most `maxBytes` is a cover.
    public static func fetchCover(_ url: URL, base: URL, transport: HTTPTransport) async throws -> Data {
        var target = url
        for _ in 0...maxHops {
            guard LibraryArtRedirects.allows(from: base, to: target) else { throw Refused() }
            var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
            request.httpMethod = "GET"
            request.httpShouldHandleCookies = false
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            let (data, response) = try await transport.send(request, maxBytes: maxBytes)
            if let landed = response.url, !LibraryArtRedirects.allows(from: base, to: landed) { throw Refused() }
            switch response.statusCode {
            case 200:
                let type = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                guard type.hasPrefix("image/"), !data.isEmpty else { throw Refused() }
                return data
            case 301, 302, 303, 307, 308:
                guard let location = response.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: target)?.absoluteURL else { throw Refused() }
                target = next
            case 429:
                throw NavidromeError.busy(retryAfter: NavidromeClient.retryAfter(response, now: Date()))
            default:
                throw NavidromeError.http(status: response.statusCode)
            }
        }
        throw Refused()   // more hops than a cover takes
    }
}

/// Round 29 D (D373): the cover's redirect rule, the one place it is decided. A hop is followed only to `base`'s origin
/// (`SameOriginRedirects`' comparison: scheme, host case-insensitively, port with defaults filled in; never https down
/// to http), with no user or password in it, and never to (or from) a host `RefusedMediaHosts` refuses.
public enum LibraryArtRedirects {
    public static func allows(from base: URL, to target: URL) -> Bool {
        guard target.user == nil, target.password == nil else { return false }
        guard !RefusedMediaHosts.refuses(base), !RefusedMediaHosts.refuses(target) else { return false }
        return SameOriginRedirects.allows(from: base, to: target)
    }
}
