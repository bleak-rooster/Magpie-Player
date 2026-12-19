import CoreGraphics
import Foundation
import MagpieCore
import MagpieTestSupport
import Testing

/// Round 43 I2 (owner answer 6, 2026-12-18; D-P22, D661): in Magpie server mode outside pictures go through the Magpie
/// server (`GET <hub>/hub/ext/art/<base64url of the https URL>`), only for the Cover Art Archive, archive.org and the
/// artist-picture hosts in `outsideArtHosts.json`. The phone sends nothing to an outside host, follows no redirect and
/// looks no outside name up; a host off the list isn't asked for (the placeholder). Direct mode is unchanged.
@MainActor @Suite struct OutsideArtHubTests {
    static let hub = URL(string: "https://music.example")!
    static let rg = MBID("b1392450-e666-3926-a536-22c65f834433")!
    static let artist = MBID("a74b1b7f-71a5-4011-9441-d0b5e4122711")!
    static let ua = "Magpie/9.9.9 ( https://github.com/bleak-rooster )"

    static func png() -> Data { OutsideArtTests.png() }

    /// What the phone asks the server for a given outside URL.
    static func hubURL(_ outside: String) -> String {
        let b64 = Data(outside.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "https://music.example/hub/ext/art/" + b64
    }

    func loader(_ transport: MockTransport, hub: URL? = Self.hub, artistImage: OutsideArtLoader.ArtistImage? = nil,
                lidarrCover: (@Sendable (MBID) async throws -> URL?)? = nil) -> OutsideArtLoader {
        OutsideArtLoader(transport: transport, userAgent: Self.ua, artistImage: artistImage, isOffline: { false },
                         covers: OutsideCoverFallbacks(releases: nil, lidarrCover: lidarrCover, aurralCover: nil),
                         hub: hub.map { OutsideArtHub(base: $0) })
    }

    @Test func coversAndArtistPicturesGoThroughTheHub() async throws {
        let t = MockTransport()
        t.stub(pathSuffix: "", body: Self.png(), headers: ["Content-Type": "image/png"])
        let cover = await loader(t).image(.releaseGroup(Self.rg))
        #expect(cover != nil)
        let caa = "https://coverartarchive.org/release-group/\(Self.rg.rawValue)/front-250"
        #expect(t.requests.map { $0.url?.absoluteString } == [Self.hubURL(caa)])
        let request = try #require(t.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.url?.query == nil)

        let pictures = MockTransport()
        pictures.stub(pathSuffix: "", body: Self.png())
        let picture = "https://assets.fanart.tv/fanart/music/a/artistthumb/a.jpg"
        let image = await loader(pictures, artistImage: { _ in URL(string: picture) }).image(.artist(Self.artist))
        #expect(image != nil)
        #expect(pictures.requests.map { $0.url?.absoluteString } == [Self.hubURL(picture)])
    }

    @Test func offListHostShowsThePlaceholderAndSendsNothing() async {
        let t = MockTransport()
        t.stub(pathSuffix: "", body: Self.png())
        // A public host Lidarr named that isn't on the list: direct mode would fetch it; hub mode asks nothing.
        let image = await loader(t, artistImage: { _ in URL(string: "https://img.example.net/a.jpg") }).image(.artist(Self.artist))
        #expect(image == nil)
        #expect(t.requests.isEmpty)
        // Nor a Lidarr-named album cover off the list, nor plain http on a listed host.
        let covers = MockTransport()   // every route 404s: the Cover Art Archive has none, so the fallbacks are tried
        _ = await loader(covers, lidarrCover: { _ in URL(string: "https://img.example.net/cover.jpg") }).image(.releaseGroup(Self.rg))
        _ = await loader(covers, lidarrCover: { _ in URL(string: "http://assets.fanart.tv/cover.jpg") }).image(.releaseGroup(Self.rg))
        #expect(covers.requests.allSatisfy { $0.url?.absoluteString.hasPrefix("https://music.example/hub/ext/art/") == true })
        #expect(covers.requests.count == 2)   // only the Cover Art Archive front, once per loader
    }

    /// Hub mode: every request goes to the server's origin; no outside host is contacted, looked up or redirected to.
    @Test func noOutsideHostContactedInHubMode() async {
        let t = MockTransport()
        // The server answers a cover with a redirect target in `response.url`: the phone never follows or accepts one.
        t.stub(pathSuffix: "", body: Self.png())
        let hub = OutsideArtHub(base: Self.hub)
        for outside in ["https://coverartarchive.org/release/x/front-250", "https://ia800.us.archive.org/a.jpg",
                        "https://archive.org/a.jpg", "https://www.theaudiodb.com/a.jpg", "https://r2.theaudiodb.com/a.jpg",
                        "https://lastfm.freetls.fastly.net/a.jpg"] {
            let routed = hub.url(for: URL(string: outside)!)
            #expect(routed?.absoluteString == Self.hubURL(outside))
        }
        for refused in ["http://coverartarchive.org/a", "https://user:pw@coverartarchive.org/a", "https://192.168.1.20/a.jpg",
                        "https://nas.local/a.jpg", "https://cdn-images.dzcdn.net/a.jpg", "https://is1-ssl.mzstatic.com/a.jpg",
                        "https://coverartarchive.org:8443/a", "https://evilarchive.org/a.jpg", "https://img.example.net/a.jpg"] {
            #expect(hub.url(for: URL(string: refused)!) == nil, "\(refused)")
        }
        _ = await loader(t).image(.releaseGroup(Self.rg))
        #expect(t.requests.allSatisfy { $0.url?.host() == "music.example" })
    }

    /// An answer whose final URL isn't the one asked (the transport followed a redirect) is dropped.
    @Test func aRedirectedAnswerIsDropped() async {
        let moved = Redirected(body: Self.png())
        let loader = OutsideArtLoader(transport: moved, userAgent: Self.ua, artistImage: nil, isOffline: { false },
                                      hub: OutsideArtHub(base: Self.hub))
        #expect(await loader.image(.releaseGroup(Self.rg)) == nil)
        #expect(moved.asked == 1)
    }

    /// Answers from another URL than the one asked, as a transport that followed a redirect would.
    final class Redirected: HTTPTransport, @unchecked Sendable {
        let body: Data
        private let lock = NSLock()
        private var count = 0
        init(body: Data) { self.body = body }
        var asked: Int { lock.withLock { count } }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { count += 1 }
            let moved = URL(string: "https://ia800.us.archive.org/a.png")!
            return (body, HTTPURLResponse(url: moved, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func directModeUnchanged() async {
        let t = MockTransport()
        t.stub(pathSuffix: "", body: Self.png())
        let picture = "https://img.example.net/a.jpg"
        let image = await loader(t, hub: nil, artistImage: { _ in URL(string: picture) }).image(.artist(Self.artist))
        #expect(image != nil)
        #expect(t.requests.map { $0.url?.absoluteString } == [picture])
        let covers = MockTransport()
        covers.stub(pathSuffix: "", body: Self.png())
        _ = await loader(covers, hub: nil).image(.releaseGroup(Self.rg))
        #expect(covers.requests.map { $0.url?.absoluteString }
                == ["https://coverartarchive.org/release-group/\(Self.rg.rawValue)/front-250"])
    }

    /// The list the phone reads is the web's `outsideArtHosts.json` (H3's source; the controller diffs the two files
    /// before each merge). With `MAGPIE_WEB_REPO` set, the files are compared byte for byte here too.
    @Test func hostTableMatchesTheWebCopy() throws {
        #expect(OutsideArtHub.listedHosts == ["assets.fanart.tv", "images.lidarr.audio", "lastfm.freetls.fastly.net", "r2.theaudiodb.com",
                                              "www.theaudiodb.com"])
        #expect(OutsideArtHub.listedHosts.allSatisfy { !RefusedMediaHosts.refuses(host: $0) })
        if let repo = ProcessInfo.processInfo.environment["MAGPIE_WEB_REPO"] {
            let web = URL(fileURLWithPath: repo).appending(path: "apps/server/src/hub/proxy/__fixtures__/outsideArtHosts.json")
            let ours = try #require(OutsideArtHub.tableURL)
            #expect(try Data(contentsOf: web) == Data(contentsOf: ours))
        }
    }
}
