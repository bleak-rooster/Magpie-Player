import Foundation
import Network
import os
import Testing
@testable import MagpieCore

/// A one-shot HTTP server on 127.0.0.1: it records each request's head and answers what `respond` makes of it. Nothing
/// leaves the Mac. (MagpieCoreTests has its own; a test target can't share one.)
final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let seen = OSAllocatedUnfairLock(initialState: [String]())
    private let queue = DispatchQueue(label: "LoopbackServer")

    /// Every request's head, as it came over the wire.
    var heads: [String] { seen.withLock { $0 } }
    var base: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)")! }

    /// `respond` gets the request's path and answers its status, headers and body.
    init(respond: @escaping @Sendable (String) -> (status: String, headers: [String], body: String)) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [seen, queue] connection in
            connection.start(queue: queue)
            Self.read(connection, Data()) { head in
                seen.withLock { $0.append(head) }
                let answer = respond(head.split(separator: " ").dropFirst().first.map(String.init) ?? "/")
                let lines = ["HTTP/1.1 \(answer.status)", "Content-Length: \(answer.body.utf8.count)", "Connection: close"]
                let text = (lines + answer.headers).joined(separator: "\r\n") + "\r\n\r\n" + answer.body
                connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let started = OSAllocatedUnfairLock(initialState: false)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { state in
                let first = { started.withLock { let was = $0; $0 = true; return !was } }
                switch state {
                case .ready: if first() { continuation.resume() }
                case .failed(let error): if first() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private static func read(_ connection: NWConnection, _ buffer: Data, done: @escaping @Sendable (String) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
            let buffer = buffer + (data ?? Data())
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                done(String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if !complete, error == nil {
                read(connection, buffer, done: done)
            } else {
                connection.cancel()
            }
        }
    }

    func stop() { listener.cancel() }
}

/// Round 41 A1 (owner, 2026-12-16; D600): what AudioMuse-AI's session rests on (the plan's assumption S1), over the real
/// `URLSessionTransport` the app gives every client.
@Suite(.serialized) struct AudioMuseTransportTests {
    static let cookie = "audiomuse_jwt=head.body.sig"

    static func cookieLines(_ head: String) -> [String] {
        head.components(separatedBy: "\r\n").filter { $0.lowercased().hasPrefix("cookie:") }
    }

    /// S1: with cookies off, a hand-set `Cookie` goes out whole, `Set-Cookie` can be read, and no cookie is kept.
    @Test func handSetCookieIsSentAndSetCookieIsRead() async throws {
        let server = try await LoopbackServer { _ in
            ("200 OK", ["Content-Type: application/json", "Set-Cookie: other=1; Path=/",
                        "Set-Cookie: audiomuse_jwt=new.body.sig; Expires=Thu, 17 Dec 2026 20:00:00 GMT; HttpOnly; Path=/; SameSite=Strict"],
             "{}")
        }
        defer { server.stop() }
        let transport = URLSessionTransport()
        var request = URLRequest(url: server.base.appending(path: "api/similar_tracks"))
        request.setValue(Self.cookie, forHTTPHeaderField: "Cookie")
        let (_, capped) = try await transport.send(request, maxBytes: 1_024)
        let (_, plain) = try await transport.send(request)
        for response in [capped, plain] {
            let given = try #require(response.value(forHTTPHeaderField: "Set-Cookie"))
            #expect(given.contains("audiomuse_jwt=new.body.sig;"))
        }
        _ = try await transport.send(URLRequest(url: server.base), maxBytes: 1_024)
        #expect(server.heads.map(Self.cookieLines) == [["Cookie: \(Self.cookie)"], ["Cookie: \(Self.cookie)"], []],
                "only the cookie set by hand goes out, and none is kept")
    }

    /// A request with the session's cookie is never redirected: not to another origin, nor within its own.
    @Test func redirectNeverCarriesTheCookie() async throws {
        let other = try await LoopbackServer { _ in ("200 OK", [], "{}") }
        defer { other.stop() }
        let elsewhere = other.base.absoluteString + "/landed"
        let server = try await LoopbackServer { path in
            switch path {
            case "/away": ("302 Found", ["Location: \(elsewhere)"], "")
            case "/within": ("302 Found", ["Location: /landed"], "")
            default: ("200 OK", [], "{}")
            }
        }
        defer { server.stop() }
        for path in ["away", "within"] {
            var request = URLRequest(url: server.base.appending(path: path))
            request.setValue(Self.cookie, forHTTPHeaderField: "Cookie")
            let (_, response) = try await URLSessionTransport().send(request, maxBytes: 1_024)
            #expect(response.statusCode == 302, "the refused redirect is the answer (\(path))")
        }
        #expect(other.heads.isEmpty)
        #expect(server.heads.count == 2, "nothing follows either redirect")
    }
}
