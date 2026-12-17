import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import AudioMuseKit

/// Round 41 A1 (D601).
@Suite struct AudioMuseClientTests {
    static func open(_ body: String, status: Int = 200) -> (StubAudioMuse, AudioMuseClient) {
        let stub = StubAudioMuse(username: nil)
        stub.override { _ in (status, Data(body.utf8), [:]) }
        return (stub, client(stub, username: "", password: ""))
    }

    static func text(_ value: Any) -> String { String(decoding: StubAudioMuse.json(value).body, as: UTF8.self) }

    @Test func badRowsAreDropped() async throws {
        func row(_ id: Any) -> [String: Any] { ["item_id": id, "title": "Title", "author": "Sam"] }
        let rows: [Any] = [row("a1"), NSNull(), 7, [Any](), [String: Any](), row(5), row(""), row(String(repeating: "x", count: 1_025)),
                           row("a\u{0}"), row("a1"), ["item_id": "a2", "title": NSNull(), "author": 7]]
        #expect(try await Self.open(Self.text(rows)).1.similar(ask)
            == [SimilarSong(id: "a1", title: "Title", artist: "Sam"), SimilarSong(id: "a2", title: "", artist: "")])
        let many = Self.text((0..<300).map { row("m\($0)") })
        #expect(try await Self.open(many).1.similar(ask).count == 200)
        let deep = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        let big = "[\"" + String(repeating: "x", count: 2 * 1_024 * 1_024) + "\"]"
        for answer in [#"{"results":[]}"#, "\"x\"", "<html>", "", "[", deep, big] {
            #expect(await failure { _ = try await Self.open(answer).1.similar(ask) } == .notAudioMuse, "\(answer.prefix(20))")
        }
    }

    @Test func nIsCapped() async throws {
        let (stub, client) = Self.open("[]")
        for n in [0, -3, 1, 200, 201, Int.max] { _ = try await client.similar(SimilarRequest(id: "s1", n: n)) }
        let asked = stub.requests.map { request -> String in
            let query = URLComponents(string: request.url?.absoluteString ?? "")?.queryItems ?? []
            return query.first { $0.name == "n" }?.value ?? ""
        }
        #expect(asked == ["1", "1", "1", "200", "200", "200"])
        #expect(await failure { _ = try await client.similar(SimilarRequest(id: "", n: 1)) } == .unknownSong)
        #expect(stub.requests.count == 6, "an id it can't take is a song it can't know: nothing is sent")
    }

    @Test func everyAnswerHasAName() async {
        let json = #"{"error":"x"}"#
        let cases: [(Int, String, AudioMuseError)] = [
            (404, json, .unknownSong), (503, json, .notReady), (403, json, .notSetUp), (500, json, .network), (429, json, .network),
            (400, json, .notAudioMuse), (418, json, .notAudioMuse), (302, "", .notAudioMuse),
            // A proxy's page while AudioMuse-AI restarts, and a 401 that isn't AudioMuse-AI's.
            (502, "<html>", .network), (503, "<html>", .network), (503, "", .network),
            (401, "Unauthorized", .notAudioMuse), (404, "<html>", .notAudioMuse),
        ]
        for (status, body, error) in cases {
            let (stub, client) = Self.open(body, status: status)
            #expect(await failure { _ = try await client.similar(ask) } == error, "\(status) \(body)")
            #expect(stub.requests.count == 1)
        }
    }

    /// 400 is AudioMuse-AI ready to be asked. The address is asked before any password is sent.
    @Test func checkAsksBeforeAnyPasswordIsSent() async throws {
        let stub = StubAudioMuse()
        try await client(stub, base: "https://music.example/audiomuse").check()
        #expect(stub.calls == ["GET api/similar_tracks", "POST auth", "GET api/similar_tracks"])
        #expect(stub.requests.allSatisfy { $0.url?.path().hasPrefix("/audiomuse/") == true })
        let json = #"{"error":"x"}"#
        let cases: [(Int, String, AudioMuseError)] = [
            (200, "[]", .notAudioMuse), (404, json, .notAudioMuse), (400, "Bad Request", .notAudioMuse), (401, "<html>", .notAudioMuse),
            (302, "", .notAudioMuse), (403, json, .notSetUp), (503, json, .notReady), (502, "<html>", .network),
        ]
        for (status, body, error) in cases {
            let stub = StubAudioMuse()
            stub.override { _ in (status, Data(body.utf8), [:]) }
            #expect(await failure { try await client(stub).check() } == error, "\(status) \(body)")
            #expect(stub.calls == ["GET api/similar_tracks"], "no password went to it")
        }
    }

    /// 15 seconds for a request, whatever trickles in; here the limit passes at once and the answer never comes.
    @Test func aSlowAnswerIsNetwork() async {
        let stub = StubAudioMuse(username: nil)
        stub.override { _ in try await Task.sleep(for: .seconds(3_600)); return nil }
        let slow = client(stub, username: "", password: "", sleep: { #expect($0 == .seconds(15)) })
        #expect(await failure { _ = try await slow.similar(ask) } == .network)
    }
}
