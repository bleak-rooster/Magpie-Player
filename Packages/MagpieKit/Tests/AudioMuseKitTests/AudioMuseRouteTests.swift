import Foundation
import Testing
@testable import AudioMuseKit

/// Round 41 A1 (D600).
@Suite struct AudioMuseRouteTests {
    static let base = URL(string: "https://music.example")!

    @Test func exactlyTwoRoutes() throws {
        let routes: [AudioMuseRoute] = [.signIn, .probe, .similar(id: "s1", n: 24, oneCopy: true, walk: false)]
        #expect(Set(routes.map { "\($0.method) \($0.path)" }) == ["POST auth", "GET api/similar_tracks"])
        let urls = routes.map { $0.url(base: Self.base)?.absoluteString }
        #expect(urls == ["https://music.example/auth", "https://music.example/api/similar_tracks",
                         "https://music.example/api/similar_tracks?item_id=s1&n=24&eliminate_duplicates=true&radius_similarity=false"])
    }

    /// The plan's S6: a path under a reverse proxy is kept.
    @Test func basePathIsKept() {
        for base in ["https://music.example/audiomuse", "https://music.example/audiomuse/"] {
            #expect(AudioMuseRoute.signIn.url(base: URL(string: base)!)?.absoluteString == "https://music.example/audiomuse/auth")
            #expect(AudioMuseRoute.probe.url(base: URL(string: base)!)?.path() == "/audiomuse/api/similar_tracks")
        }
    }

    @Test func anIdStaysOneValue() {
        let url = AudioMuseRoute.similar(id: "a/b c&n=9+#%", n: 1, oneCopy: true, walk: true).url(base: Self.base)
        #expect(url?.query(percentEncoded: true) == "item_id=a/b%20c%26n%3D9%2B%23%25&n=1&eliminate_duplicates=true&radius_similarity=true")
        for id in ["", "a\u{0}", "a\n", String(repeating: "x", count: 1_025), String(repeating: "é", count: 513)] {
            #expect(AudioMuseRoute.similar(id: id, n: 1, oneCopy: true, walk: false).url(base: Self.base) == nil)
        }
        #expect(AudioMuseRoute.similar(id: String(repeating: "x", count: 1_024), n: 1, oneCopy: true, walk: false).url(base: Self.base) != nil)
    }
}
