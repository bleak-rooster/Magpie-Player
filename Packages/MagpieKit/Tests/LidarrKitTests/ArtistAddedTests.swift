import Foundation
import Testing
@testable import LidarrKit

/// Round 37 R37B fix round 1 (D580): Lidarr's artist `added` is read leniently: .NET's 7 fractional digits and plain
/// ISO 8601 parse; anything else (a number, garbage, null, missing) is nil, never a trap and never a failed artist.
@Suite struct ArtistAddedTests {
    static func decode(_ added: String?) throws -> LidarrArtist {
        let field = added.map { #","added":\#($0)"# } ?? ""
        return try JSONDecoder().decode(LidarrArtist.self, from: Data(#"{"id":42,"artistName":"Aurora Field"\#(field)}"#.utf8))
    }

    @Test func readsLidarrsDates() throws {
        let a = try Self.decode(#""2026-12-13T10:00:00.1234567Z""#)
        #expect(a.added == Date(timeIntervalSince1970: 1_797_156_000.123))
        #expect(try Self.decode(#""2026-12-13T10:00:00Z""#).added == Date(timeIntervalSince1970: 1_797_156_000))
    }

    @Test(arguments: [#""yesterday""#, "1797156000", "1e300", "null", "{}", #""""#, nil])
    func anythingElseIsNil(raw: String?) throws {
        let a = try Self.decode(raw)
        #expect(a.id == 42 && a.added == nil)
    }
}
