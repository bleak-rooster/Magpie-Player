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
/// Fix round 1 (review I1, M9): checked both ways against what the clients really send (`IOSCallsRecorder` runs each
/// one), and against MagpieKit's own tables for the rows a recording can't reach.
@Suite struct IOSCallsFixtureTests {
    struct Row {
        var kind: String
        var method: String
        var pattern: String
        var query: [String]
        var source: String?
        var sample: String?
        var hasBody: Bool
        var body: Any?
        var notRecorded: String?

        /// The key a recorded call is matched on: Aurral's API rows by their AurralRoute case.
        var key: String { "\(kind) \(method) " + ((source?.hasPrefix("AurralRoute.") == true) ? source! : pattern) }
    }

    static var url: URL { get throws { try #require(Bundle.module.url(forResource: "ios-calls", withExtension: "json", subdirectory: "Calls")) } }

    static func rows() throws -> [Row] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let calls = try #require(object?["calls"] as? [[String: Any]])
        return try calls.map { c in
            Row(kind: try #require(c["kind"] as? String), method: try #require(c["method"] as? String),
                pattern: try #require(c["pattern"] as? String), query: try #require(c["query"] as? [String]),
                source: c["source"] as? String, sample: c["sample"] as? String, hasBody: c.keys.contains("body"),
                body: (c["body"] is NSNull) ? nil : c["body"], notRecorded: c["notRecorded"] as? String)
        }
    }

    static func listed(_ rows: [Row], _ kind: String, _ method: String, _ pattern: String) -> Row? {
        rows.first { $0.kind == kind && $0.method == method && $0.pattern == pattern }
    }

    /// JSON values compared as JSON (key order and number spelling aside).
    static func sameJSON(_ a: Any?, _ b: Any?) -> Bool {
        func data(_ v: Any?) -> Data? {
            guard let v else { return nil }
            return try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed])
        }
        return data(a) == data(b)
    }

    /// Each recorded call is a row (its names a subset of the row's), and each recorded row's names and write body are
    /// exactly what the client sends.
    @Test func everyRowIsWhatTheClientsSend() async throws {
        let rows = try Self.rows()
        let recorded = await IOSCallsRecorder.all()
        #expect(recorded.count > 150)
        var assigned: [Int: [IOSCallsRecorder.Call]] = [:]
        for call in recorded {
            let key = "\(call.kind) \(call.method) \(call.pattern)"
            let candidates = rows.indices.filter { rows[$0].key == key && call.query.isSubset(of: Set(rows[$0].query)) }
            guard let index = candidates.min(by: { rows[$0].query.count < rows[$1].query.count }) else {
                Issue.record("not listed (or with other names): \(key) \(call.query.sorted())"); continue
            }
            assigned[index, default: []].append(call)
        }
        for (index, row) in rows.enumerated() {
            #expect(!row.query.contains("*"), "\(row.key)")
            if row.method != "GET" { #expect(row.hasBody, "a write without its body: \(row.key)") }
            guard let calls = assigned[index] else {
                #expect(row.notRecorded != nil, "never sent by a client, and doesn't say why: \(row.key)")
                continue
            }
            #expect(row.notRecorded == nil, "recorded, yet says it isn't: \(row.key)")
            let names = calls.reduce(into: Set<String>()) { $0.formUnion($1.query) }
            // Aurral's API rows take their names from AurralRoute (checked below); every other row is the recording's.
            if row.source?.hasPrefix("AurralRoute.") != true { #expect(Set(row.query) == names, "\(row.key): \(names.sorted())") }
            if row.method != "GET" {
                let body = try calls.first?.body.map { try JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) }
                #expect(Self.sameJSON(row.body, body), "\(row.key): the body isn't the client's")
            }
        }
    }

    @Test func everyTableEntryIsListed() throws {
        let rows = try Self.rows()
        #expect(Set(rows.map(\.kind)) == ["navidrome", "aurral", "audiomuse", "lidarr", "slskd", "ext/labs",
                                          "ext/listenbrainz", "ext/musicbrainz", "ext/lrclib", "ext/art"])

        // Aurral's JSON API: every AurralRoute case, its verb, its query names, and a sample the table reads as that case.
        for route in AurralRoute.allCases {
            let name = "\(route)"
            let row = try #require(rows.first { $0.source == "AurralRoute.\(name)" }, "\(name)")
            #expect(row.kind == "aurral" && row.method == route.method, "\(name)")
            #expect(row.query == route.queryNames, "\(name)")
            let sample = try #require(row.sample, "\(name)")
            #expect(AurralRoute.route(method: row.method, path: sample) == route, "\(name): \(sample)")
        }
        #expect(rows.filter { $0.source?.hasPrefix("AurralRoute.") == true }.count == AurralRoute.allCases.count)
        // The image proxy's body is the client's own shape (its one key).
        let proxy = try #require(rows.first { $0.source == "AurralRoute.imageProxy" })
        #expect((proxy.body as? [String: String]).map { Array($0.keys) } == ["src"])

        // Aurral's library: every AurralLibraryMethod, and the signed artist picture.
        for method in AurralLibraryMethod.allCases {
            #expect(Self.listed(rows, "aurral", "GET", "rest/\(method.rawValue)") != nil, "\(method)")
        }
        #expect(Self.listed(rows, "aurral", "GET", "rest/artistImage")?.query == ["id", "sig"])
        // The device-only row the plan names (§4.5).
        #expect(Self.listed(rows, "navidrome", "GET", "rest/download") != nil)

        // Lidarr's writes: one sample per allow-listed shape, each one the gate itself lets through.
        let writes = rows.filter { $0.kind == "lidarr" && $0.method != "GET" }
        #expect(writes.count == 15)
        for row in writes {
            let sample = try #require(row.sample)
            let body = try row.body.map { try JSONSerialization.data(withJSONObject: $0) }
            let target = try WriteTarget(method: row.method, path: String(sample.dropFirst("api/v1/".count)))
            #expect(ForbiddenWrites.reason(target, body: body) == nil, "\(row.method) \(sample)")
        }

        // slskd: every route, its verb and path shape; its writes have no body.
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
            let row = try #require(Self.listed(rows, "slskd", route.method, pattern), "\(route)")
            #expect(row.query == route.query.map(\.name), "\(route)")
            if route.method != "GET" { #expect(row.hasBody && row.body == nil, "\(route)") }
        }
        #expect(rows.filter { $0.kind == "slskd" }.count == routes.count)

        // AudioMuse-AI: its three cases.
        for route in [AudioMuseRoute.signIn, .similar(id: "a", n: 5, oneCopy: true, walk: false), .probe] {
            #expect(rows.contains { $0.kind == "audiomuse" && $0.method == route.method && $0.pattern == route.path
                                    && $0.query == route.query.map(\.name).sorted() }, "\(route)")
        }

        // Only the placeholder names; no address at all.
        let text = try String(contentsOf: Self.url, encoding: .utf8)
        #expect(!text.contains("http://") && !text.contains("https://"))
    }
}
