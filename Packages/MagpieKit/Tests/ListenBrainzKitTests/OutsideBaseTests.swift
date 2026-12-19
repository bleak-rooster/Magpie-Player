import Foundation
import Testing
@testable import MagpieCore
import MagpieTestSupport
@testable import ListenBrainzKit

/// Round 43 I1 (owner, 2026-12-18; D656; plan D-P18): ListenBrainz (api and labs), MusicBrainz and LRCLIB take an
/// optional Magpie server base; with one, every call goes to `<hub>/hub/ext/{listenbrainz,labs,musicbrainz,lrclib}/…`.
/// Without one, direct mode is byte for byte today's.
@Suite struct OutsideBaseTests {
    static let hub = URL(string: "https://music.example/magpie")!
    static let mbid = MBID("8f3471b5-7e6a-48da-86a9-c1c07a0f47ae")!

    static func everything() -> MockTransport {
        let t = MockTransport()
        t.stub(pathSuffix: "/recording-search/json", body: json("[]"))
        t.stub(pathSuffix: "/1/validate-token", body: json(#"{"valid": true, "user_name": "jordan"}"#))
        t.stub(pathSuffix: "/playlists/createdfor", body: json(#"{"playlists": []}"#))
        t.stub(pathSuffix: "/top-recordings-for-artist/\(mbid.rawValue)", body: json("[]"))
        t.stub(method: "POST", pathSuffix: "/1/submit-listens", body: json(#"{"status": "ok"}"#))
        t.stub(pathSuffix: "/ws/2/recording/\(mbid.rawValue)", body: json(#"{"id": "\#(mbid.rawValue)", "title": "Song", "releases": []}"#))
        t.stub(pathSuffix: "/ws/2/recording", body: json(#"{"recordings": []}"#))
        t.stub(pathSuffix: "/ws/2/release", body: json(#"{"releases": [], "release-count": 0}"#))
        t.stub(pathSuffix: "/api/get", body: json(#"{"plainLyrics": "la la"}"#))
        return t
    }

    static func exercise(_ t: MockTransport, hub: URL?) async throws {
        let lb = ListenBrainzClient(transport: t, token: "lb-token", limiter: nil, hubBase: hub)
        _ = try await lb.searchRecordings("song")
        _ = try await lb.tokenUser()
        _ = try await lb.createdForPlaylists(user: "jordan")
        _ = try await lb.topRecordingsForArtist(mbid)
        try await lb.submitListens([Listen(listenedAt: Date(timeIntervalSince1970: 1_700_000_000), trackName: "Song",
                                           artistName: "Artist")], type: .single)
        let mb = MusicBrainzClient(transport: t, userAgent: "Magpie/1", limiter: RateLimiter(perSecond: 1000), hubBase: hub)
        _ = try await mb.recording(mbid)
        _ = try await mb.searchRecordings(title: "Song", artist: "Artist")
        _ = try await mb.officialReleases(releaseGroup: mbid)
        let lyrics = LrcLib(transport: t, userAgent: "Magpie/1", hubBase: hub)
        #expect(await lyrics.get(title: "Song", artist: "Artist", album: nil, duration: 200) != nil)
    }

    static func lines(_ t: MockTransport) -> [String] {
        t.requests.map { r in
            let url = r.url!
            return "\(r.httpMethod ?? "") \(url.scheme!)://\(url.host()!)\(url.port.map { ":\($0)" } ?? "")\(url.path)"
        }
    }

    @Test func listenBrainzApiLabsAndSubmitUseTheHubBase() async throws {
        let t = Self.everything()
        try await Self.exercise(t, hub: Self.hub)
        let lb = Array(Self.lines(t).prefix(5))
        #expect(lb == [
            "GET https://music.example/magpie/hub/ext/labs/recording-search/json",
            "GET https://music.example/magpie/hub/ext/listenbrainz/1/validate-token",
            "GET https://music.example/magpie/hub/ext/listenbrainz/1/user/jordan/playlists/createdfor",
            "GET https://music.example/magpie/hub/ext/listenbrainz/1/popularity/top-recordings-for-artist/\(Self.mbid.rawValue)",
            "POST https://music.example/magpie/hub/ext/listenbrainz/1/submit-listens",
        ])
        // The query is today's.
        #expect(t.requests[0].url?.query == "query=song")
        #expect(t.requests[2].url?.query == "count=25")
    }

    @Test func musicBrainzAndLrcLibUseTheHubBase() async throws {
        let t = Self.everything()
        try await Self.exercise(t, hub: URL(string: "http://nas.local:8080")!)
        #expect(Array(Self.lines(t).suffix(4)) == [
            "GET http://nas.local:8080/hub/ext/musicbrainz/ws/2/recording/\(Self.mbid.rawValue)",
            "GET http://nas.local:8080/hub/ext/musicbrainz/ws/2/recording",
            "GET http://nas.local:8080/hub/ext/musicbrainz/ws/2/release",
            "GET http://nas.local:8080/hub/ext/lrclib/api/get",
        ])
        let mbQuery = try #require(t.requests[5].url?.query)
        #expect(mbQuery.hasSuffix("fmt=json"))
        #expect(t.requests.last?.url?.query == "track_name=Song&artist_name=Artist&duration=200")
        #expect(t.requests.last?.value(forHTTPHeaderField: "User-Agent") == "Magpie/1")
        // LRCLIB's request is still refused off its one route: a hub that isn't a web address builds nothing.
        #expect(LrcLib.request(title: "Song", artist: "Artist", album: nil, duration: nil, userAgent: "Magpie/1",
                               getURL: URL(string: "ftp://nas.local/hub/ext/lrclib/api/get")!) == nil)
        #expect(LrcLib.getURL(hubBase: URL(string: "ftp://nas.local")!) == nil)
    }

    @Test func defaultsUnchanged() async throws {
        let t = Self.everything()
        try await Self.exercise(t, hub: nil)
        #expect(Self.lines(t) == [
            "GET https://labs.api.listenbrainz.org/recording-search/json",
            "GET https://api.listenbrainz.org/1/validate-token",
            "GET https://api.listenbrainz.org/1/user/jordan/playlists/createdfor",
            "GET https://api.listenbrainz.org/1/popularity/top-recordings-for-artist/\(Self.mbid.rawValue)",
            "POST https://api.listenbrainz.org/1/submit-listens",
            "GET https://musicbrainz.org/ws/2/recording/\(Self.mbid.rawValue)",
            "GET https://musicbrainz.org/ws/2/recording",
            "GET https://musicbrainz.org/ws/2/release",
            "GET https://lrclib.net/api/get",
        ])
        // The token still goes only to the api, never to labs.
        #expect(t.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(t.requests[1].value(forHTTPHeaderField: "Authorization") == "Token lb-token")
        #expect(ListenBrainzClient.apiBase.absoluteString == "https://api.listenbrainz.org")
        #expect(MusicBrainzClient.base.absoluteString == "https://musicbrainz.org")
    }
}
