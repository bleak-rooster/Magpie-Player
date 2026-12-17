import Foundation
import MagpieCore

/// What can go wrong with AudioMuse-AI (Round 41 A1, D601). No case carries an address, a name or an answer.
public enum AudioMuseError: Error, Sendable, Equatable {
    /// The password was refused, or the server wants one and none is saved. Never retried by itself.
    case needsSignIn
    /// 503: it hasn't listened to the music yet.
    case notReady
    /// 404: it doesn't know this song (yet).
    case unknownSong
    /// 403: its own first-run setup isn't finished.
    case notSetUp
    /// Whatever answered isn't AudioMuse-AI.
    case notAudioMuse
    /// It couldn't be reached, was too slow, or failed.
    case network

    /// What a status that isn't the one hoped for means.
    init(status: Int) {
        self = switch status {
        case 403: .notSetUp
        case 404: .unknownSong
        case 503: .notReady
        case 429, 500...: .network
        default: .notAudioMuse
        }
    }
}

/// Round 41 A1 (owner, 2026-12-16; D600, D601): AudioMuse-AI, the optional server that knows which songs sound alike.
/// It only reads, beside the sign-in. Keep the one client for as long as the connection is the same: it holds the
/// session, in memory only. Calls throw `AudioMuseError`, or `CancellationError` when the caller leaves. The caller asks
/// before a password goes over plain http to a public address, as for the other servers; this client doesn't know.
public struct AudioMuseClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Its address, a path included.
    public let base: URL
    private let channel: AudioMuseChannel
    private let session: AudioMuseSession

    /// `username` and `password` are both empty when it has no sign-in. `onRefused` is told once that the password was
    /// refused: forget it (this client then refuses every call with `needsSignIn`). It can come from a client that has been
    /// replaced since (a sign-in under way then), so tie it to its connection: never forget a newer password for it. A new or edited address goes through
    /// `check` first: `similar` signs in on its first use, which is for an address that has passed it.
    public init(base: URL, username: String, password: String, transport: any HTTPTransport,
                onRefused: @escaping @Sendable () -> Void = {}, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(base: base, username: username, password: password, transport: transport, onRefused: onRefused, now: now,
                  sleep: { try await Task.sleep(for: $0) })
    }

    /// `sleep` is the clock of each request's time limit (the tests').
    init(base: URL, username: String, password: String, transport: any HTTPTransport,
         onRefused: @escaping @Sendable () -> Void, now: @escaping @Sendable () -> Date, sleep: @escaping Deadline.Sleep) {
        let channel = AudioMuseChannel(base: base, transport: transport, sleep: sleep)
        self.base = base
        self.channel = channel
        session = AudioMuseSession(username: username, password: password,
                                   signIn: { try await channel.signIn(username: $0, password: $1) },
                                   onRefused: onRefused, now: now)
    }

    /// The password was refused, or the server wants one and there is none: say "Sign in again" and ask nothing.
    public var needsSignIn: Bool { get async { await session.needsSignIn } }

    /// Whether AudioMuse-AI is there and may be asked, signing in when it wants that. Returns when it is; otherwise
    /// throws why. It is asked before the password is sent, so an address that answers like anything else never gets it.
    public func check() async throws {
        let (_, status) = try await ask(.probe, token: signedIn { try await session.held() })
        guard status != 400 else { return }
        throw status == 404 ? AudioMuseError.notAudioMuse : AudioMuseError(status: status)
    }

    /// Songs that sound like one song, in AudioMuse-AI's order, by the library's own ids (at most 200). They may not be in
    /// the library any more: look each up before showing it. `unknownSong`: it hasn't listened to this one.
    public func similar(_ request: SimilarRequest) async throws -> [SimilarSong] {
        guard AudioMuseRoute.isSongId(request.id) else { throw AudioMuseError.unknownSong }
        let route = AudioMuseRoute.similar(id: request.id, n: request.n, oneCopy: request.oneCopy, walk: request.walk)
        let (data, status) = try await ask(route, token: signedIn { try await session.current() })
        guard status == 200 else { throw AudioMuseError(status: status) }
        return try Self.songs(data)
    }

    /// The read with a token, asked again once after a 401 with a new one.
    private func ask(_ route: AudioMuseRoute, token: String?) async throws -> (Data, Int) {
        let first = try await channel.read(route, token: token)
        guard first.1 == 401 else { return first }
        let fresh = try await signedIn { try await session.renew(after: token) }
        let second = try await channel.read(route, token: fresh)
        if second.1 == 401 { throw await session.refusedAgain(fresh) }
        return second
    }

    /// What the session answers. A caller that left while it waited for the shared sign-in hears only that it left, however
    /// that ended for the others.
    private func signedIn(_ token: () async throws -> String?) async throws -> String? {
        do { return try await token() } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    /// `[{item_id, title, author, …}]`; an odd row is dropped alone, a repeated id used once.
    private static func songs(_ data: Data) throws -> [SimilarSong] {
        guard let rows = JSONNesting.object(with: data) as? [Any] else { throw AudioMuseError.notAudioMuse }
        func name(_ value: Any?) -> String { (value as? String).flatMap { $0.utf16.count <= 1_000 ? $0 : nil } ?? "" }
        var songs: [SimilarSong] = []
        var seen = Set<String>()
        for case let row as [String: Any] in rows {
            guard songs.count < AudioMuseRoute.maxSongs else { break }
            guard let id = row["item_id"] as? String, AudioMuseRoute.isSongId(id), seen.insert(id).inserted else { continue }
            songs.append(SimilarSong(id: id, title: name(row["title"]), artist: name(row["author"])))
        }
        return songs
    }

    // Never the address, the name, the password or the token.
    public var description: String { "AudioMuseClient" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The one HTTP channel to an AudioMuse-AI. The token goes out only here, only as the `Cookie` of a read under `base`;
/// `SameOriginRedirects` never redirects a request that carries it.
private struct AudioMuseChannel: Sendable {
    let base: URL
    let transport: any HTTPTransport
    let sleep: Deadline.Sleep

    static let maxAnswerBytes = 2 * 1_024 * 1_024
    static let maxSignInBytes = 16 * 1_024
    static let timeLimit: Duration = .seconds(15)

    func read(_ route: AudioMuseRoute, token: String?) async throws -> (Data, Int) {
        let (data, response) = try await send(route, maxBytes: Self.maxAnswerBytes) { request in
            if let token { request.setValue(AudioMuseSession.cookie(token), forHTTPHeaderField: "Cookie") }
        }
        return (data, response.statusCode)
    }

    /// The session's token, or nil when the server has no sign-in. Without `X-Requested-With` AudioMuse-AI answers a
    /// browser's redirect instead of a 200 or 401.
    func signIn(username: String, password: String) async throws -> String? {
        let body = try JSONSerialization.data(withJSONObject: ["user": username, "password": password], options: .sortedKeys)
        let (_, response) = try await send(.signIn, maxBytes: Self.maxSignInBytes) { request in
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            request.httpBody = body
        }
        switch response.statusCode {
        case 200:
            let given = response.value(forHTTPHeaderField: "Set-Cookie")
            guard let token = AudioMuseSession.token(fromSetCookie: given) else { throw AudioMuseError.notAudioMuse }
            return token
        case 401: throw AudioMuseError.needsSignIn
        case 404: return nil
        default: throw AudioMuseError(status: response.statusCode)
        }
    }

    /// One request within its time, answered in JSON; anything else is an `AudioMuseError`.
    private func send(_ route: AudioMuseRoute, maxBytes: Int,
                      prepare: (inout URLRequest) -> Void) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard let url = route.url(base: base) else { throw AudioMuseError.notAudioMuse }
        var built = URLRequest(url: url)
        // G1 allowlist: audiomuse sign-in (only `AudioMuseRoute`'s methods)
        built.httpMethod = route.method
        built.setValue("application/json", forHTTPHeaderField: "Accept")
        prepare(&built)
        let request = built
        Log.request(request, category: "audiomuse")
        let answer = await Deadline.run(Self.timeLimit, sleep: sleep) { try await transport.send(request, maxBytes: maxBytes) }
        do {
            let (data, response) = try answer.get()
            // A page instead of JSON is another server's, or a proxy's own sign-in: it never draws the password out.
            // A proxy's page while AudioMuse-AI restarts (a 5xx) only says it can't be reached now.
            guard Self.looksLikeJSON(data) else {
                throw response.statusCode >= 500 ? AudioMuseError.network : .notAudioMuse
            }
            return (data, response)
        } catch let error as AudioMuseError {
            throw error
        } catch is ResponseTooLarge {
            throw AudioMuseError.notAudioMuse
        } catch {
            if Task.isCancelled { throw CancellationError() }
            Log.logger("audiomuse").error("request failed: \(Log.category(of: error), privacy: .public)")
            throw AudioMuseError.network
        }
    }

    /// Whether the first character that isn't a space opens an object or a list.
    private static func looksLikeJSON(_ data: Data) -> Bool {
        let first = data.first { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }
        return first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
    }
}
