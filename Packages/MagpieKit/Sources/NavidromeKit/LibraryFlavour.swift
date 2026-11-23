import Foundation
import MagpieCore
import os

/// Round 29 D (owner, 2026-11-23, item 1 "do everything through Aurral"): which server Magpie's one Subsonic client
/// talks to (D369). Aurral 3 serves OpenSubsonic 1.16.1 at `/rest` for exactly the calls Magpie makes (plan §2.2), so
/// Aurral only is this client with another flavour, not a second client.
/// - `.navidrome`: today's client, byte for byte (sign-in at `auth/login`, the server's token, the native API).
/// - `.aurral`: no `auth/login` and no native API. Every `/rest` call is token-authenticated from the saved Aurral
///   password (`t` = md5(password + salt), a fresh salt per URL; never `p`, never `apiKey`, D370) and passes the exact
///   allow-list `AurralLibraryMethod` before a URL is built (D374).
public enum LibraryFlavour: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    case navidrome
    /// The Aurral username as saved (Aurral lower-cases it at sign-in) and the Aurral password (Keychain, D72); the
    /// Subsonic token is derived from it per URL and never stored.
    case aurral(username: String, password: String)

    public var isAurral: Bool { if case .aurral = self { true } else { false } }

    /// Section 8's line for a connect that ends `NavidromeError.unexpectedData` in `.aurral` (Aurral answered the
    /// Subsonic protocol error 20 or 30: an Aurral before 3, or one whose protocol moved on).
    public static let olderAurral = "Playing your library from Aurral needs Aurral 3 or later."

    /// Never the password (logs, test failures, `String(reflecting:)`).
    public var description: String {
        switch self {
        case .navidrome: "navidrome"
        case .aurral(let username, _): "aurral(\(username), \(Redactor.mask))"
        }
    }

    public var debugDescription: String { description }
}

extension NavidromeClient {
    /// Round 29 D (D372): the longest a busy library is waited for (Aurral's window is 15 minutes).
    public static let maxRetryAfter = 900
    /// A 429 without a readable `Retry-After`.
    public static let defaultRetryAfter = 60

    /// Round 29 D (D369, D370): Aurral's connect. The first base answering a bare `rest/ping` with a Subsonic answer
    /// (no credentials until the address proves to be a library, security H2), then an authenticated `ping` and
    /// `getUser` there, capped (16 KiB, 64 KiB, D371). Nothing is posted: there is no `auth/login`, and no token is
    /// kept (`subsonicToken` empty: `SubsonicAuth` derives a fresh salt and token per URL). A 429 is `busy` (D372),
    /// never "unreachable" (D325); 40/41 are `badCredentials` with no retry; 20/30 are `unexpectedData` (`olderAurral`).
    static func aurralConnect(endpoint: ServerEndpoint, transport: HTTPTransport, credentials: NavidromeCredentials,
                              clientName: String, now: @Sendable () -> Date) async throws -> (URL, LoginResult) {
        let bare = [URLQueryItem(name: "v", value: SubsonicAuth.apiVersion), URLQueryItem(name: "c", value: clientName),
                    URLQueryItem(name: "f", value: "json")]
        var found: URL?, busyFor: Int?
        for candidate in endpoint.bases {
            let url: URL
            do { url = try aurralConnectURL(endpoint: endpoint, base: candidate, method: "ping", query: bare) } catch NavidromeError.notOnThisServer {
                throw NavidromeError.notOnThisServer
            } catch { continue }   // no URL on this address: the next one
            guard let (data, response) = try? await transport.send(URLRequest(url: url), maxBytes: pingMaxBytes) else { continue }
            if response.statusCode == 429 { busyFor = busyFor ?? retryAfter(response, now: now()); continue }
            if (200..<300).contains(response.statusCode), SubsonicPing.isServerAnswer(data) { found = candidate; break }
        }
        guard let base = found else {
            if let busyFor { throw NavidromeError.busy(retryAfter: busyFor) }
            throw NavidromeError.noReachableServer
        }
        let provisional = LoginResult(userId: credentials.username, isAdmin: false, username: credentials.username, jwt: "",
                                      subsonicToken: "", subsonicSalt: "")
        func call(_ method: String, _ extra: [URLQueryItem], cap: Int) async throws -> Data {
            let query = SubsonicAuth.queryItems(login: provisional, password: credentials.password, clientName: clientName) + extra
            let request = URLRequest(url: try aurralConnectURL(endpoint: endpoint, base: base, method: method, query: query))
            Log.request(request)
            let (data, response): (Data, HTTPURLResponse)
            do { (data, response) = try await transport.send(request, maxBytes: cap) } catch is ResponseTooLarge {
                throw NavidromeError.unexpectedResponse
            }
            if response.statusCode == 429 { throw NavidromeError.busy(retryAfter: retryAfter(response, now: now())) }
            guard (200..<300).contains(response.statusCode) else {
                throw failure(status: response.statusCode, data, refusals: [401], needsShape: true)
            }
            let body = try decode(AurralUserEnvelope.self, data).response
            guard body.status == "ok" else { throw aurralFailure(code: body.error?.code, message: body.error?.message) }
            return data
        }
        _ = try await call("ping", [], cap: pingMaxBytes)
        let data = try await call("getUser", [URLQueryItem(name: "username", value: credentials.username)], cap: loginMaxBytes)
        guard let user = try decode(AurralUserEnvelope.self, data).response.user else { throw NavidromeError.unexpectedData }
        return (base, LoginResult(userId: user.username ?? credentials.username, isAdmin: user.adminRole ?? false,
                                  username: credentials.username, jwt: "", subsonicToken: "", subsonicSalt: ""))
    }

    /// Round 29 D (D374; fix round 1 M7): a connect URL on `base`, only for a method and items the allow-list takes; a
    /// refusal is `notOnThisServer`, like `subsonic(_:)`'s.
    static func aurralConnectURL(endpoint: ServerEndpoint, base: URL, method: String, query: [URLQueryItem]) throws -> URL {
        guard AurralLibraryMethod.allows(method: method, query: query) else { throw NavidromeError.notOnThisServer }
        guard let url = endpoint.url(base, path: "rest/\(method)", query: query) else { throw URLError(.badURL) }
        return url
    }

    /// Round 29 D (D370): a Subsonic `failed` answer from Aurral. 40 (wrong credentials) and 41 (token auth refused)
    /// are `badCredentials`, never retried (E1 shows D74's "sign in again"); 20 and 30 (protocol versions apart) are
    /// `unexpectedData`, shown as `LibraryFlavour.olderAurral`; anything else keeps its code.
    static func aurralFailure(code: Int?, message: String?) -> NavidromeError {
        switch code {
        case 40, 41: .badCredentials
        case 20, 30: .unexpectedData
        default: .api(code: code ?? 0, message: message ?? "")
        }
    }

    /// Round 29 D (D372): a 429's wait, in whole seconds: `Retry-After` as seconds or an HTTP date, held to
    /// 1…`maxRetryAfter`; `defaultRetryAfter` when it is missing or unreadable.
    static func retryAfter(_ response: HTTPURLResponse, now: Date) -> Int {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces),
              !raw.isEmpty else { return defaultRetryAfter }
        if raw.utf8.allSatisfy({ (0x30...0x39).contains($0) }) {
            return min(max(Int(raw) ?? maxRetryAfter, 1), maxRetryAfter)   // too many digits for an Int: the most
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: raw) else { return defaultRetryAfter }
        let seconds = date.timeIntervalSince(now).rounded(.up)
        guard seconds.isFinite else { return defaultRetryAfter }
        return Int(min(max(seconds, 1), Double(maxRetryAfter)))
    }
}

/// Round 29 D: `getUser`'s answer (and the connect's ping), read on its own so Navidrome's envelope is unchanged.
struct AurralUserEnvelope: Decodable {
    struct Body: Decodable {
        struct APIError: Decodable { let code: Int; let message: String? }
        struct User: Decodable { let username: String?; let adminRole: Bool? }
        let status: String
        let error: APIError?
        let user: User?
    }
    let response: Body
    enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
}

/// Round 29 D (D369): Aurral's ids are opaque `<kind>:<percent-encoded key>` strings and can be long (`name:artist:<name>`
/// keys, plan §2.2). In `.aurral`, an id over `AurralLibraryMethod.maxIdBytes` UTF-8 bytes is refused at decode: a row
/// whose own id is too long is dropped (counted in a debug log), and a too-long id it refers to (its album, artist or
/// cover) is left out of the row. Every id goes out through `URLQueryItem`, percent-encoded by `ServerEndpoint.url`.
enum LibraryIds {
    private static let log = Log.logger("navidrome")

    static func fits(_ id: String) -> Bool { id.utf8.count <= AurralLibraryMethod.maxIdBytes }

    private static func ref(_ id: String?) -> String? { id.flatMap { fits($0) ? $0 : nil } }

    private static func dropped<T>(_ rows: [T], _ kept: [T], _ kind: String) -> [T] {
        if kept.count < rows.count { log.debug("\(rows.count - kept.count, privacy: .public) \(kind, privacy: .public) row(s) dropped: id over 1,024 bytes") }
        return kept
    }

    static func songs(_ rows: [Song]) -> [Song] {
        dropped(rows, rows.filter { fits($0.id) }.map { s in
            var s = s
            s.albumId = ref(s.albumId); s.artistId = ref(s.artistId); s.coverArtId = ref(s.coverArtId)
            return s
        }, "song")
    }

    static func album(_ a: Album) -> Album? {
        guard fits(a.id) else { return nil }
        var a = a
        a.artistId = ref(a.artistId); a.coverArtId = ref(a.coverArtId)
        a.songs = a.songs.map(songs)
        return a
    }

    static func albums(_ rows: [Album]) -> [Album] { dropped(rows, rows.compactMap(album), "album") }

    static func artist(_ a: Artist) -> Artist? {
        guard fits(a.id) else { return nil }
        var a = a
        a.coverArtId = ref(a.coverArtId)
        return a
    }

    static func artists(_ rows: [Artist]) -> [Artist] { dropped(rows, rows.compactMap(artist), "artist") }

    static func playlist(_ p: Playlist) -> Playlist? {
        guard fits(p.id) else { return nil }
        var p = p
        p.coverArtId = ref(p.coverArtId)
        return p
    }

    static func playlists(_ rows: [Playlist]) -> [Playlist] { dropped(rows, rows.compactMap(playlist), "playlist") }
}
