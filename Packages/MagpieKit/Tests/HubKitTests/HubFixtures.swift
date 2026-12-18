import Foundation
import Testing

/// Round 43 I1 (D651): the shared contract fixtures (§4.8), byte for byte the web's `packages/core/src/hub/__fixtures__`.
enum HubFixtures {
    static var folder: URL {
        get throws { try #require(Bundle.module.resourceURL?.appendingPathComponent("Fixtures", isDirectory: true)) }
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: folder.appendingPathComponent(name))
    }

    static func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted()
    }
}

/// An HTTPURLResponse for tests.
func hubResponse(_ url: URL, _ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
}
