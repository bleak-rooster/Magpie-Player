import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
@testable import NavidromeKit

/// Round 29 D (owner, 2026-11-23): the library's pictures stay on Aurral's saved origin (D373). Aurral 3 builds
/// `artistImageUrl` from the request's Host header, and `getCoverArt` may 302 to its image proxy (plan §2.2).
@Suite struct LibraryArtOriginTests {
    let base = URL(string: "https://music.example/aurral")!

    @Test func artOrigin_rebuildsOnSavedBase() throws {
        // Behind a proxy Aurral names its own inside address and scheme; the picture is asked of the saved one.
        let raw = "http://aurral:3001/rest/artistImage?id=artist%3Aa1&sig=0f3a9c"
        let url = try #require(LibraryArtOrigin.rebuild(raw, on: base))
        #expect(url.absoluteString == "https://music.example/aurral/rest/artistImage?id=artist:a1&sig=0f3a9c")
        // A path that already carries the saved base's path, and a relative one, rebuild the same.
        #expect(LibraryArtOrigin.rebuild("https://music.example/aurral/rest/artistImage?sig=0f3a9c&id=artist%3Aa1", on: base)
                == URL(string: "https://music.example/aurral/rest/artistImage?id=artist:a1&sig=0f3a9c"))
        #expect(LibraryArtOrigin.rebuild("/rest/artistImage?id=artist%3Aa1&sig=0f3a9c", on: base) == url)
    }

    @Test func artOrigin_otherHostDropped() {
        // Another host's picture (any other path) and a refused media host, whatever the path, never load.
        for raw in ["https://cdn.music.example/artist/1.jpg",
                    "https://images.example/rest/artistImage.jpg?id=a&sig=b",
                    "https://e-cdns-images.dzcdn.net/rest/artistImage?id=a&sig=b",
                    "https://is1-ssl.mzstatic.com/rest/artistImage?id=a&sig=b",
                    "https://jordan:pw@music.example/rest/artistImage?id=a&sig=b",
                    "ftp://music.example/rest/artistImage?id=a&sig=b",
                    "https://music.example/rest/artistImage/../api/settings?id=a&sig=b",
                    "https://music.example/other/rest/artistImage?id=a&sig=b"] {
            #expect(LibraryArtOrigin.rebuild(raw, on: base) == nil, "\(raw)")
        }
    }

    @Test func artOrigin_extraQueryDropped() {
        for raw in ["/rest/artistImage?id=a&sig=b&u=jordan",
                    "/rest/artistImage?id=a&sig=b&redirect=https://cdn.example/x",
                    "/rest/artistImage?id=a",
                    "/rest/artistImage?sig=b",
                    "/rest/artistImage?id=a&id=c&sig=b",
                    "/rest/artistImage?id=&sig=b",
                    "/rest/artistImage?id=a&sig=",
                    "/rest/artistImage?id=a&sig=b#frag",
                    "/rest/artistImage",
                    "/rest/artistImage?id=" + String(repeating: "a", count: 1_025) + "&sig=b",
                    "/rest/artistImage?id=a&sig=" + String(repeating: "f", count: 513)] {
            #expect(LibraryArtOrigin.rebuild(raw, on: base) == nil, "\(raw.prefix(80))")
        }
    }

    @Test func cover_sameOriginRedirectFollowed() async throws {
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        let cover = try #require(client.coverArtURL(id: "art-album:al1", size: 300))
        let before = stub.requests.count
        let data = try await LibraryArtOrigin.fetchCover(cover, base: stub.base, transport: stub)
        #expect(stub.methods.suffix(1) == ["getCoverArt"])
        #expect(data == Data([0xFF, 0xD8, 0xFF, 0xE0]))
        #expect(stub.requests.map { $0.url?.path ?? "" }.last?.hasPrefix("/api/image-proxy/") == true)
        #expect(stub.requests.count == before + 2)
        for request in stub.requests.dropFirst(before) {
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.httpShouldHandleCookies == false)
            #expect((request.httpMethod ?? "GET") == "GET")
        }
    }

    @Test func cover_crossOriginRedirectRefused() async throws {
        let cover = URL(string: "http://nas.local:3001/rest/getCoverArt?id=art-album%3Aal1&size=300")!
        for location in ["https://cdn.music.example/cover.jpg", "https://nas.local:3001/api/image-proxy/x.jpg",
                         "http://nas.local:3002/api/image-proxy/x.jpg", "//cdn.music.example/cover.jpg",
                         "http://jordan@nas.local:3001/api/image-proxy/x.jpg"] {
            let stub = StubAurralSubsonic()
            stub.setCoverRedirect(location)
            await #expect(throws: LibraryArtOrigin.Refused.self, "\(location)") {
                _ = try await LibraryArtOrigin.fetchCover(cover, base: stub.base, transport: stub)
            }
            #expect(stub.requests.count == 1, "\(location)")   // the redirect's target was never asked
        }
    }

    @Test func cover_deezerHopRefused() async throws {
        let cover = URL(string: "http://nas.local:3001/rest/getCoverArt?id=art-album%3Aal1&size=300")!
        for location in ["https://e-cdns-images.dzcdn.net/images/cover/1/500x500.jpg", "https://api.deezer.com/album/1/image",
                         "https://is1-ssl.mzstatic.com/image/thumb/a.jpg"] {
            let stub = StubAurralSubsonic()
            stub.setCoverRedirect(location)
            await #expect(throws: LibraryArtOrigin.Refused.self) {
                _ = try await LibraryArtOrigin.fetchCover(cover, base: stub.base, transport: stub)
            }
            #expect(stub.requests.count == 1)
            #expect(!stub.requests.contains { RefusedMediaHosts.refuses($0.url!) })
        }
        // A cover URL that isn't on the saved origin is never asked at all.
        let stub = StubAurralSubsonic()
        await #expect(throws: LibraryArtOrigin.Refused.self) {
            _ = try await LibraryArtOrigin.fetchCover(URL(string: "https://e-cdns-images.dzcdn.net/a.jpg")!, base: stub.base,
                                                      transport: stub)
        }
        #expect(stub.requests.isEmpty)
    }

    @Test func cover_landedElsewhereRefused() async throws {
        // A transport that followed a redirect itself and landed off the origin: refused.
        let transport = MockTransport()
        transport.stub(pathSuffix: "/rest/getCoverArt") { _ in .init(status: 200, body: Data([1]), headers: ["Content-Type": "image/jpeg"]) }
        let landed = LandedTransport(inner: transport, landing: URL(string: "https://cdn.music.example/x.jpg")!)
        await #expect(throws: LibraryArtOrigin.Refused.self) {
            _ = try await LibraryArtOrigin.fetchCover(URL(string: "http://nas.local:3001/rest/getCoverArt?id=a")!,
                                                      base: URL(string: "http://nas.local:3001")!, transport: landed)
        }
    }

    @Test func cover_hopsBoundedAndNotAPictureRefused() async throws {
        let base = URL(string: "http://nas.local:3001")!
        let loop = MockTransport()
        loop.stub(pathSuffix: "/rest/getCoverArt") { _ in .init(status: 302, headers: ["Location": "/rest/getCoverArt?id=a"]) }
        await #expect(throws: LibraryArtOrigin.Refused.self) {
            _ = try await LibraryArtOrigin.fetchCover(URL(string: "http://nas.local:3001/rest/getCoverArt?id=a")!, base: base,
                                                      transport: loop)
        }
        #expect(loop.requests.count == LibraryArtOrigin.maxHops + 1)
        let page = MockTransport()
        page.stub(pathSuffix: "/rest/getCoverArt") { _ in .init(status: 200, body: Data("<html>".utf8), headers: ["Content-Type": "text/html"]) }
        await #expect(throws: LibraryArtOrigin.Refused.self) {
            _ = try await LibraryArtOrigin.fetchCover(URL(string: "http://nas.local:3001/rest/getCoverArt?id=a")!, base: base,
                                                      transport: page)
        }
    }

    @Test func redirects_allowsOnlyTheSavedOrigin() {
        let base = URL(string: "https://music.example/aurral")!
        #expect(LibraryArtRedirects.allows(from: base, to: URL(string: "https://music.example/api/image-proxy/k.jpg")!))
        #expect(LibraryArtRedirects.allows(from: base, to: URL(string: "https://MUSIC.example:443/x")!))
        #expect(!LibraryArtRedirects.allows(from: base, to: URL(string: "http://music.example/x")!))
        #expect(!LibraryArtRedirects.allows(from: base, to: URL(string: "https://music.example:8443/x")!))
        #expect(!LibraryArtRedirects.allows(from: base, to: URL(string: "https://cdn.music.example/x")!))
        #expect(!LibraryArtRedirects.allows(from: URL(string: "https://deezer.com")!, to: URL(string: "https://deezer.com/x")!))
    }

    @Test func redactor_sig() {
        let out = Redactor.sanitize(URL(string: "https://music.example/rest/artistImage?id=artist%3Aa1&sig=0f3a9c&size=300")!)
        #expect(out.contains("sig=•••"))
        #expect(!out.contains("0f3a9c"))
        #expect(out.contains("id=artist%3Aa1"))
    }
}

/// Answers from `inner`, as if it had followed a redirect to `landing`.
struct LandedTransport: HTTPTransport {
    let inner: MockTransport
    let landing: URL
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await inner.send(request)
        return (data, HTTPURLResponse(url: landing, statusCode: response.statusCode, httpVersion: "HTTP/1.1",
                                      headerFields: response.allHeaderFields as? [String: String])!)
    }
}
