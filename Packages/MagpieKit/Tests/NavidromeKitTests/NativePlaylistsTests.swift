import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import NavidromeKit

/// Round 29 B (owner, 2026-11-23): Navidrome's native playlist list (`/api/playlist`, v0.64.2 `model/playlist.go`) with
/// each playlist's file `path` and `sync`, read only, so Aurral 3's file copies can be told from older ones (D360).
@Suite struct NativePlaylistsTests {
    private func connected(_ stubs: (MockTransport) -> Void) async throws -> (NavidromeClient, MockTransport) {
        let (client, transport) = makeClient()
        stubs(transport)
        _ = try await client.connect()
        return (client, transport)
    }

    private static func row(_ id: String, path: Any = "/music/_playlists/Chill.m3u", sync: Any = true) -> [String: Any] {
        ["id": id, "name": "Chill", "comment": "", "duration": 400.5, "size": 1234, "songCount": 2, "ownerName": "admin",
         "ownerId": "u1", "public": false, "path": path, "sync": sync, "createdAt": "2026-11-20T10:00:00.123456789Z",
         "updatedAt": "2026-11-20T10:00:00Z", "rules": NSNull()]
    }

    @Test func native_readsPathAndSync() async throws {
        let body = try JSONSerialization.data(withJSONObject: [Self.row("p1"), Self.row("p2", path: "", sync: false)])
        let (client, transport) = try await connected {
            $0.stub(pathSuffix: "/api/playlist", body: body, headers: ["X-Total-Count": "2"])
        }
        let rows = try await client.nativePlaylists()
        #expect(rows.map(\.id) == ["p1", "p2"])
        #expect(rows[0].path == "/music/_playlists/Chill.m3u" && rows[0].sync == true)
        // Fix round 1 (M2): listed with an empty path is "no file" (""), told apart from a path not sent (nil).
        #expect(rows[1].path == "" && rows[1].sync == false, "an empty path is no file")
        #expect(rows[1].hasNoFile && !rows[0].hasNoFile)
        #expect(rows[0].name == "Chill" && rows[0].ownerId == "u1" && rows[0].ownerName == "admin" && rows[0].songCount == 2)
        #expect(rows[0].createdAt != nil)
        let request = try #require(transport.requests.last { $0.url?.path.hasSuffix("/api/playlist") == true })
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "X-ND-Authorization")?.hasPrefix("Bearer ") == true)
        #expect(queryValue(request, "_start") == "0" && queryValue(request, "_end") == "500")
        #expect(transport.requests.allSatisfy { ($0.httpMethod ?? "GET") == "GET" || $0.url?.path.hasSuffix("/auth/login") == true },
                "read only")
    }

    @Test func native_pagesAtMostTwentyTimes() async throws {
        let page = (0..<500).map { Self.row("p\($0)") }
        let body = try JSONSerialization.data(withJSONObject: page)
        let (client, transport) = try await connected {
            $0.stub(pathSuffix: "/api/playlist", body: body, headers: ["X-Total-Count": "100000"])
        }
        let rows = try await client.nativePlaylists()
        #expect(transport.requests.filter { $0.url?.path.hasSuffix("/api/playlist") == true }.count == 20)
        #expect(rows.count == 500, "the same ids once: \(rows.count)")
    }

    @Test func native_failureMeansNoEvidence() async throws {
        let (client, _) = try await connected { $0.stub(pathSuffix: "/api/playlist", status: 403) }
        await #expect(throws: (any Error).self) { try await client.nativePlaylists() }
    }

    /// Hostile or odd rows: a row without an id is dropped; a wrong type or an overlong path or id is no file.
    @Test func native_lenientAndBounded() async throws {
        let long = String(repeating: "a", count: 5000)
        var noId = Self.row("x")
        noId["id"] = nil
        let rows: [[String: Any]] = [Self.row("p1", path: 42, sync: "yes"), noId, Self.row("p3", path: "/m/_playlists/\(long).m3u"),
                                     Self.row(String(repeating: "i", count: 2000))]
        let body = try JSONSerialization.data(withJSONObject: rows)
        let (client, _) = try await connected { $0.stub(pathSuffix: "/api/playlist", body: body) }
        let read = try await client.nativePlaylists()
        #expect(read.map(\.id) == ["p1", "p3"])
        #expect(read.allSatisfy { $0.path == nil && !$0.hasNoFile }, "a path that can't be read is unknown, not no file")
        #expect(read[0].sync == nil)
    }
}
