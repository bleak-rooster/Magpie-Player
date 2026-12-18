import Foundation
import Testing
import MagpieCore
@testable import AudioMuseKit
@testable import AurralKit
@testable import LidarrKit
@testable import NavidromeKit
@testable import SlskdKit

/// Round 43 I1 (owner, 2026-12-18; D657; plan §4.8): `ios-calls.json` lists every call the apps' clients may send
/// through a Magpie server (the controller copies it to the web repo, where H3's `everyIosCallIsAccepted` reads it).
/// It is checked here against MagpieKit's own tables, so a call added to a client without a line here fails.
@Suite struct IOSCallsFixtureTests {
    struct Call: Decodable {
        var kind: String
        var method: String
        var pattern: String
        var query: [String]
        var source: String?
        var sample: String?
    }

    struct Document: Decodable { var version: Int; var calls: [Call] }

    static func calls() throws -> [Call] {
        let url = try #require(Bundle.module.url(forResource: "ios-calls", withExtension: "json", subdirectory: "Calls"))
        return try JSONDecoder().decode(Document.self, from: Data(contentsOf: url)).calls
    }

    static func listed(_ calls: [Call], _ kind: String, _ method: String, _ pattern: String) -> Call? {
        calls.first { $0.kind == kind && $0.method == method && $0.pattern == pattern }
    }

    /// MagpieKit's sources, read for the calls no table lists (Navidrome's methods, Lidarr's reads).
    static func source(_ folder: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/\(folder)")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".swift") }
        return try files.map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
    }

    @Test func everyTableEntryIsListed() throws {
        let calls = try Self.calls()
        #expect(Set(calls.map(\.kind)) == ["navidrome", "aurral", "audiomuse", "lidarr", "slskd", "ext/labs",
                                           "ext/listenbrainz", "ext/musicbrainz", "ext/lrclib", "ext/art"])

        // Aurral's JSON API: every AurralRoute case, its verb, its query names, and a sample the table reads as that case.
        for route in AurralRoute.allCases {
            let name = "\(route)"
            let call = try #require(calls.first { $0.source == "AurralRoute.\(name)" }, "\(name)")
            #expect(call.kind == "aurral" && call.method == route.method, "\(name)")
            #expect(call.query == route.queryNames, "\(name)")
            let sample = try #require(call.sample, "\(name)")
            #expect(AurralRoute.route(method: call.method, path: sample) == route, "\(name): \(sample)")
        }
        #expect(calls.filter { $0.source?.hasPrefix("AurralRoute.") == true }.count == AurralRoute.allCases.count)

        // Aurral's library: every AurralLibraryMethod, and the signed artist picture.
        for method in AurralLibraryMethod.allCases {
            #expect(Self.listed(calls, "aurral", "GET", "rest/\(method.rawValue)") != nil, "\(method)")
        }
        #expect(Self.listed(calls, "aurral", "GET", "rest/artistImage")?.query == ["id", "sig"])

        // Navidrome: every Subsonic method and native path the client names, and its sign-in.
        let navidrome = try Self.source("NavidromeKit")
        let methods = Set(navidrome.matches(of: /(?:subsonic\(|method: )"([A-Za-z0-9]+)"/).map { String($0.output.1) })
        #expect(methods.count >= 25)
        for method in methods where method != "artistImage" {
            #expect(Self.listed(calls, "navidrome", "GET", "rest/\(method)") != nil, "navidrome rest/\(method)")
        }
        #expect(Self.listed(calls, "navidrome", "GET", "rest/ping") != nil)
        let natives = Set(navidrome.matches(of: /native\("(api\/[a-z]+)"/).map { String($0.output.1) })
        #expect(natives.count == 6)
        for path in natives { #expect(Self.listed(calls, "navidrome", "GET", path) != nil, "navidrome \(path)") }
        #expect(Self.listed(calls, "navidrome", "POST", "auth/login") != nil)
        // The device-only row the plan names (§4.5).
        #expect(Self.listed(calls, "navidrome", "GET", "rest/download") != nil)

        // Lidarr: every read the client names (an interpolated id reads `:id`).
        let lidarr = try Self.source("LidarrKit")
        let reads = Set(lidarr.matches(of: /(?:decode|list|json|ok|get)\((?:[A-Za-z<>]+(?:\.self)?, )?"([a-z][^"]*)"/).map {
            String($0.output.1).replacingOccurrences(of: #"\(id)"#, with: ":id")
        })
        #expect(reads.count >= 25)
        for path in reads { #expect(Self.listed(calls, "lidarr", "GET", "api/v1/\(path)") != nil, "lidarr \(path)") }

        // Lidarr's writes: one sample per allow-listed shape, each one the gate itself lets through.
        let writes = calls.filter { $0.kind == "lidarr" && $0.method != "GET" }
        #expect(writes.count == 15)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: try #require(
            Bundle.module.url(forResource: "ios-calls", withExtension: "json", subdirectory: "Calls")))) as? [String: Any]
        let rows = (raw?["calls"] as? [[String: Any]] ?? []).filter { $0["kind"] as? String == "lidarr" && $0["method"] as? String != "GET" }
        for row in rows {
            let method = try #require(row["method"] as? String), sample = try #require(row["sample"] as? String)
            let body = try row["body"].map { try JSONSerialization.data(withJSONObject: $0) }
            let target = try WriteTarget(method: method, path: String(sample.dropFirst("api/v1/".count)))
            #expect(ForbiddenWrites.reason(target, body: body) == nil, "\(method) \(sample)")
        }

        // slskd: every route, its verb and path shape.
        let routes: [SlskdRoute] = [.downloads, .downloadsFolder("Album"), .removeTransfer(username: "sam", id: UUID()),
                                    .deleteFile(folder: "Album", file: "01.flac"), .deleteFolder("Album"), .serverState, .connect]
        for route in routes {
            let segments = try #require(route.segments)
            let pattern = "api/v0/" + segments.enumerated().map { i, s in
                switch (route, i) {
                case (.downloadsFolder, 3), (.deleteFolder, 3): ":base64Folder"
                case (.deleteFile, 3): ":base64File"
                case (.removeTransfer, 2): ":username"
                case (.removeTransfer, 3): ":id"
                default: s
                }
            }.joined(separator: "/")
            let call = try #require(Self.listed(calls, "slskd", route.method, pattern), "\(route)")
            #expect(call.query == route.query.map(\.name), "\(route)")
        }
        #expect(calls.filter { $0.kind == "slskd" }.count == routes.count)

        // AudioMuse-AI: its three cases.
        for route in [AudioMuseRoute.signIn, .similar(id: "a", n: 5, oneCopy: true, walk: false), .probe] {
            let call = try #require(calls.first { $0.kind == "audiomuse" && $0.method == route.method && $0.pattern == route.path
                                                    && $0.query == route.query.map(\.name) }, "\(route)")
            #expect(call.source?.hasPrefix("AudioMuseRoute.") == true)
        }

        // Only the placeholder names and hosts.
        let text = try String(contentsOf: try #require(Bundle.module.url(forResource: "ios-calls", withExtension: "json",
                                                                            subdirectory: "Calls")), encoding: .utf8)
        #expect(!text.contains("http://") && !text.contains("https://"))
    }
}
