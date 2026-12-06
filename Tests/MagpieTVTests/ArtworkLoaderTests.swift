import Foundation
import MagpieCore
import NavidromeKit
import Testing
import TVCore
import UIKit
@testable import Magpie

/// Round 32 TV security fix round (H1, M3, L4; D454): the TV's covers. Cover URLs carry the Subsonic sign-in
/// (`u`, `t`, `s`), so they go only through an ephemeral session with no URL cache and no cookies; the images are kept
/// in memory alone, keyed by account, cover and size, and dropped when the session changes. A body over 8 MB is
/// refused; what comes back is decoded down to the size asked for.

/// Answers every request with `body`; records the requests and the byte cap each was sent with.
private final class FakeCovers: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(URLRequest, Int?)] = []
    let body: Data
    init(body: Data) { self.body = body }
    var requests: [URLRequest] { lock.withLock { seen.map(\.0) } }
    var caps: [Int?] { lock.withLock { seen.map(\.1) } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append((request, nil)) }
        return (body, try ok(request))
    }

    func send(_ request: URLRequest, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append((request, maxBytes)) }
        guard body.count <= maxBytes else { throw ResponseTooLarge() }
        return (body, try ok(request))
    }

    private func ok(_ request: URLRequest) throws -> HTTPURLResponse {
        let url = try #require(request.url)
        return try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))
    }
}

private func png(side: Int) -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
        UIColor.systemTeal.setFill()
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    }
}

private func client() -> NavidromeClient {
    NavidromeClient(endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                    credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"),
                    transport: FakeCovers(body: Data()))
}

@MainActor
@Suite struct TVArtworkLoaderTests {
    /// H1: the session keeps nothing on disk and carries no cookies.
    @Test func sessionKeepsNoCacheAndNoCookies() {
        let config = TVArtworkLoader.sessionConfiguration
        #expect(config.urlCache == nil)
        #expect(config.httpCookieStorage == nil)
        #expect(config.httpShouldSetCookies == false)
        #expect(config.httpCookieAcceptPolicy == .never)
        #expect(config.requestCachePolicy == URLRequest.CachePolicy.reloadIgnoringLocalCacheData)
    }

    /// H1: at launch the shared URL cache keeps nothing on disk (the app's `init`, which hosts these tests).
    @Test func sharedURLCacheHasNoDisk() {
        #expect(URLCache.shared.diskCapacity == 0)
    }

    /// M3: a body over 8 MB is refused (the cap goes to the transport, which stops reading past it).
    @Test func oversizedBodyIsRefused() async {
        let transport = FakeCovers(body: Data(count: TVArtworkLoader.maxBytes + 1))
        let loader = TVArtworkLoader(transport: transport)
        loader.sessionChanged(client: client())
        #expect(await loader.image("c1", pixelSize: 300) == nil)
        #expect(transport.caps == [TVArtworkLoader.maxBytes])
    }

    /// M3: a big cover is decoded down to the size asked for; L4: the address is built when it's fetched (through
    /// the session's client: `getCoverArt` with the cover and size), and a second ask comes from memory.
    @Test func coverIsDownsampledAndHeldInMemory() async throws {
        let transport = FakeCovers(body: png(side: 1200))
        let loader = TVArtworkLoader(transport: transport)
        loader.sessionChanged(client: client())
        let image = try #require(await loader.image("c1", pixelSize: 300))
        #expect(max(image.size.width * image.scale, image.size.height * image.scale) <= 300)
        let url = try #require(transport.requests.first?.url?.absoluteString)
        #expect(url.contains("getCoverArt") && url.contains("id=c1") && url.contains("size=300"))
        #expect(await loader.image("c1", pixelSize: 300) != nil)
        #expect(transport.requests.count == 1, "the second ask came from memory")
    }

    /// The memory is cleared when the session changes; signed out, nothing is asked.
    @Test func sessionChangeClearsTheCache() async throws {
        let transport = FakeCovers(body: png(side: 100))
        let loader = TVArtworkLoader(transport: transport)
        loader.sessionChanged(client: client())
        #expect(await loader.image("c1", pixelSize: 120) != nil)
        let before = loader.generation
        loader.sessionChanged(client: nil)
        #expect(loader.generation != before)
        #expect(await loader.image("c1", pixelSize: 120) == nil)
        #expect(transport.requests.count == 1)
        loader.sessionChanged(client: client())
        #expect(await loader.image("c1", pixelSize: 120) != nil)
        #expect(transport.requests.count == 2, "another account's covers are read again")
    }

    /// Bytes that aren't an image give no image.
    @Test func garbageIsNoImage() async {
        let loader = TVArtworkLoader(transport: FakeCovers(body: Data("not an image".utf8)))
        loader.sessionChanged(client: client())
        #expect(await loader.image("c1", pixelSize: 120) == nil)
    }
}
