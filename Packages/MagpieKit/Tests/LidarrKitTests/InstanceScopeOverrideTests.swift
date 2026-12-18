import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
@testable import LidarrKit

/// Round 43 I2 (owner answer 7, 2026-12-18; D-P25, D692): after a proven move to a Magpie server, the Lidarr client in
/// Magpie server mode uses the direct Lidarr's old `instanceScope`, so its ledger still confines (and only confines)
/// what Magpie did on that Lidarr. The override changes no request: the same verbs, paths, bodies and key header go out.
@Suite struct InstanceScopeOverrideTests {
    static let directBase = URL(string: "http://nas.local:8686")!
    static let directKey = "test-key"
    static let hubBase = URL(string: "https://music.example/hub/lidarr")!
    static let hubKey = "magpie-hub-c07e2b9a51d4f368"
    static let findMBID = "42424242-4242-4242-8242-424242424242"

    /// The direct Lidarr's scope, as the ledger recorded it before the move.
    static var directScope: String { LidarrClient(base: directBase, apiKey: directKey, transport: MockTransport()).instanceScope }

    /// A Lidarr behind the Magpie server: artist 42 is a find Magpie created (tagged 2, in the Finds root).
    static func hubLidarr() -> MockTransport {
        let t = MockTransport()
        func reply(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }
        t.stub(pathSuffix: "/api/v1/rootfolder", body: reply([["id": 1, "path": "/music/library"], ["id": 2, "path": "/music/samples"]]))
        t.stub(pathSuffix: "/api/v1/artist/42", body: reply([
            "id": 42, "artistName": "Find", "foreignArtistId": findMBID, "path": "/music/samples/Find",
            "rootFolderPath": "/music/samples", "monitored": true, "tags": [2]]))
        for m in ["POST", "PUT", "DELETE"] { t.stub(method: m, pathSuffix: "", body: json(#"{"id":1}"#)) }
        return t
    }

    static func gate(_ client: LidarrClient, ledgerInstance: String) async throws -> LidarrWriteGate {
        let ledger = Ledger(fileURL: nil, instance: ledgerInstance)
        try await ledger.record(LedgerEntry(lidarrArtistId: 42, albumId: 50, rgMbid: MBID("00000000-0000-0000-0000-000000000050")!,
                                            createdArtist: true, wasMonitoredBefore: false, root: "/music/samples",
                                            mode: .finds, send: .applied, artistMbid: MBID(findMBID)))
        let env = GateEnv()
        let confinement = WriteConfinement(ledger: ledger, roots: {
            WriteConfinement.Roots(mainRoot: "/music/library", findsRoot: "/music/samples", findTagId: 2)
        })
        let gate = LidarrWriteGate(client: client, logURL: env.logURL, defaultsSuite: env.defaults, confinement: confinement)
        await gate.setEnabled(true)
        return gate
    }

    static let delete = "artist/42?deleteFiles=false&addImportListExclusion=false"

    /// The carried ledger (the direct Lidarr's scope) confines the hub client only while it carries the override; the
    /// write that goes out is exactly today's, with the placeholder key the Magpie server replaces.
    @Test func confinementUsesTheOverride() async throws {
        let carried = Self.hubLidarr()
        let client = LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: carried, instanceScope: Self.directScope)
        #expect(client.instanceScope == Self.directScope)
        let gate = try await Self.gate(client, ledgerInstance: Self.directScope)
        _ = try await gate.send("DELETE", Self.delete, body: nil)
        let writes = carried.requests.filter { $0.httpMethod == "DELETE" }
        #expect(writes.count == 1)
        #expect(writes.first?.url?.absoluteString == "https://music.example/hub/lidarr/api/v1/" + Self.delete)
        #expect(writes.first?.value(forHTTPHeaderField: "X-Api-Key") == Self.hubKey)

        // Without the override the same ledger is another Lidarr's: refused, nothing written (G3/G4).
        let bare = Self.hubLidarr()
        let plain = LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: bare)
        #expect(plain.instanceScope != Self.directScope)
        let refusing = try await Self.gate(plain, ledgerInstance: Self.directScope)
        await #expect(throws: WriteGateError.self) { _ = try await refusing.send("DELETE", Self.delete, body: nil) }
        #expect(bare.requests.filter { $0.httpMethod != "GET" }.isEmpty)
    }

    /// An override that isn't a scope in today's shape (24 lowercase hex) is ignored: the client's own scope stands, so
    /// nothing a damaged record holds can make an old ledger match (when in doubt, don't carry).
    @Test func aMalformedOverrideIsIgnored() {
        for odd in ["", "ABCDEF0123456789ABCDEF01", "abc", String(repeating: "a", count: 25), "zzzzzzzzzzzzzzzzzzzzzzzz"] {
            let client = LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: MockTransport(), instanceScope: odd)
            #expect(client.instanceScope == LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: MockTransport()).instanceScope)
        }
    }

    /// No override: the scope is today's digest, byte for byte, and so is every request.
    @Test func noOverrideIsByteForByteToday() async throws {
        let client = LidarrClient(base: Self.directBase, apiKey: Self.directKey, transport: MockTransport())
        let nilOverride = LidarrClient(base: Self.directBase, apiKey: Self.directKey, transport: MockTransport(), instanceScope: nil)
        // SHA-256 of "http://nas.local:8686|test-key", first 12 bytes in hex: today's formula, written out.
        #expect(client.instanceScope == "d9c298bef9a67e75af7fb755")
        #expect(nilOverride.instanceScope == client.instanceScope)
        let a = Self.hubLidarr(), b = Self.hubLidarr()
        let gateA = try await Self.gate(LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: a),
                                        ledgerInstance: LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: a).instanceScope)
        let gateB = try await Self.gate(LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: b, instanceScope: nil),
                                        ledgerInstance: LidarrClient(base: Self.hubBase, apiKey: Self.hubKey, transport: b).instanceScope)
        _ = try await gateA.send("DELETE", Self.delete, body: nil)
        _ = try await gateB.send("DELETE", Self.delete, body: nil)
        #expect(a.requests.map(\.url) == b.requests.map(\.url))
        #expect(a.requests.map(\.httpMethod) == b.requests.map(\.httpMethod))
        #expect(a.requests.map { $0.allHTTPHeaderFields ?? [:] } == b.requests.map { $0.allHTTPHeaderFields ?? [:] })
    }
}
