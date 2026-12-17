import Foundation
import MagpieCore
import os

/// Round 41 A1 (owner, 2026-12-16; D604): a stand-in for AudioMuse-AI that answers as v3.8 does, in this process only.
/// Its sign-in is on unless `username` is nil. Tests set what it knows, end its sessions and make it fail.
public final class StubAudioMuse: HTTPTransport {
    public typealias Answer = (status: Int, body: Data, headers: [String: String])

    private struct State {
        var requests: [URLRequest] = []
        var similar: [String: [String]] = [:]
        var sessions: Set<String> = []
        var signIns = 0
        var refusals = 0
        var status: Int?
        var override: (@Sendable (URLRequest) async throws -> Answer?)?
    }

    private let username: String?
    private let password: String
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(username: String? = "jordan", password: String = "test-key") {
        self.username = username
        self.password = password
    }

    // MARK: - What it knows and how it behaves

    /// The songs like `id`, best first (titles and artists made up from their ids); a song not set is one it hasn't heard.
    public func setSimilar(_ ids: [String], to id: String) { state.withLock { $0.similar[id] = ids } }

    /// Every session ends, as after 8 hours.
    public func endSessions() { state.withLock { $0.sessions = [] } }

    /// Every read answers `status` (503: no music heard yet; 403: its setup isn't finished); nil: as usual.
    public func setStatus(_ status: Int?) { state.withLock { $0.status = status } }

    /// Asked first for every request; nil lets the stub answer. It may wait, or throw as a dead network does.
    public func override(_ answer: (@Sendable (URLRequest) async throws -> Answer?)?) { state.withLock { $0.override = answer } }

    // MARK: - What it was asked

    public var requests: [URLRequest] { state.withLock { $0.requests } }
    /// "POST auth", "GET api/similar_tracks?item_id=…", under whatever path it sits at.
    public var calls: [String] {
        requests.map { request in
            let path = request.url?.path() ?? ""
            let tail = ["auth", "api/similar_tracks"].first { path.hasSuffix("/" + $0) } ?? path
            return "\(request.httpMethod ?? "") \(tail)" + (request.url?.query().map { "?" + $0 } ?? "")
        }
    }
    public var signIns: Int { state.withLock { $0.signIns } }
    /// Reads answered 401.
    public var refusals: Int { state.withLock { $0.refusals } }

    // MARK: - HTTPTransport

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let override = state.withLock { $0.requests.append(request); return $0.override }
        let answer = try await override?(request) ?? respond(request)
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                                                    headerFields: answer.headers) else { throw URLError(.badURL) }
        return (answer.body, response)
    }

    private func respond(_ request: URLRequest) -> Answer {
        let path = request.url?.path() ?? "", isRead = request.httpMethod == "GET"
        if path.hasSuffix("/auth"), !isRead { return signIn(request) }
        guard path.hasSuffix("/api/similar_tracks"), isRead else { return Self.says(404) }
        return state.withLock { state in
            if username != nil {
                let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
                guard state.sessions.contains(cookie) else { state.refusals += 1; return Self.says(401) }
            }
            if let status = state.status { return Self.says(status) }
            let query = URLComponents(string: request.url?.absoluteString ?? "")?.queryItems ?? []
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            guard let id = value("item_id") else { return Self.says(400) }
            guard let songs = state.similar[id] else { return Self.says(404) }
            return Self.songs(Array(songs.prefix(value("n").flatMap { Int($0) } ?? 10)))
        }
    }

    private func signIn(_ request: URLRequest) -> Answer {
        guard let username else { return Self.says(404) }
        guard request.value(forHTTPHeaderField: "X-Requested-With") == "XMLHttpRequest" else {
            return (302, Data(), ["Location": "/login"])
        }
        let body = request.httpBody.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        guard body == ["user": username, "password": password] else { return Self.says(401) }
        let cookie = state.withLock { state in
            state.signIns += 1
            let cookie = "audiomuse_jwt=head.\(state.signIns).sig"
            state.sessions.insert(cookie)
            return cookie
        }
        return (200, Data(#"{"status":"ok"}"#.utf8), ["Set-Cookie": "\(cookie); HttpOnly; Path=/; SameSite=Strict"])
    }

    // MARK: - Answers

    public static func says(_ status: Int) -> Answer { (status, Data(#"{"error":"x"}"#.utf8), [:]) }

    public static func songs(_ ids: [String]) -> Answer {
        json(ids.map { ["item_id": $0, "title": "Title \($0)", "author": "Artist \($0)", "album": "An Album", "distance": 0.1] })
    }

    public static func json(_ value: Any) -> Answer {
        (200, (try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)) ?? Data(), [:])
    }
}
