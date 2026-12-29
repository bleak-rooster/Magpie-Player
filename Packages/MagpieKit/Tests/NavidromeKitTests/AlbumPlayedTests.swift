import Foundation
import Testing
import MagpieCore
@testable import NavidromeKit

/// Round 47 C2 (D739): the server's recently played albums say when each was last played (OpenSubsonic `played`), so
/// Jump back in can put them in time order with what was played here, and tell an album played on its own from one
/// heard inside a playlist (D738). An older server says nothing: no time.
@Suite struct AlbumPlayedTests {
    private func album(_ json: String) throws -> Album {
        Mapping.album(try JSONDecoder().decode(SubsonicAlbum.self, from: Data(json.utf8)))
    }

    @Test func playedIsDecoded() throws {
        let a = try album(#"{"id":"al-1","name":"Night Drive","played":"2026-12-29T10:15:30.123Z","playCount":3}"#)
        let played = try #require(a.played)
        #expect(abs(played.timeIntervalSince1970 - 1_798_539_330.123) < 0.0005, "the server's time, to the millisecond")
        let b = try album(#"{"id":"al-2","name":"Day Trip","played":"2026-12-29T10:15:30Z"}"#)
        #expect(b.played == Date(timeIntervalSince1970: 1_798_539_330))
    }

    @Test func noPlayedIsNoTime() throws {
        #expect(try album(#"{"id":"al-1","name":"Night Drive"}"#).played == nil)
        #expect(try album(#"{"id":"al-1","name":"Night Drive","played":"not a date"}"#).played == nil)
        #expect(try album(#"{"id":"al-1","name":"Night Drive","played":""}"#).played == nil)
    }

    /// C2 fix round 1 (M2): a server's "never" (Go's zero time, or anything before 1970) is no time, so it never
    /// sorts as a real play.
    @Test func zeroPlayedIsNoTime() throws {
        #expect(try album(#"{"id":"al-1","name":"Night Drive","played":"0001-01-01T00:00:00Z"}"#).played == nil)
        #expect(try album(#"{"id":"al-1","name":"Night Drive","played":"1969-12-31T23:59:59Z"}"#).played == nil)
        #expect(try album(#"{"id":"al-1","name":"Night Drive","played":"1970-01-01T00:00:00Z"}"#).played == nil)
        #expect(try album(#"{"id":"al-1","name":"Night Drive","played":"1970-01-01T00:00:01Z"}"#).played != nil)
    }
}
