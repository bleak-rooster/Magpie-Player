import Foundation
import ImageIO
import MagpieCore
import NavidromeKit
import Observation
import UIKit

/// Round 32 TV security fix round (H1, M3, L4; D454): the TV's covers, by the phone's rule (`ArtworkCache`,
/// App/Screens/Shared/Artwork.swift). A cover URL carries the Subsonic sign-in (`u`, `t`, `s`), so it never goes through
/// `AsyncImage` or the shared URLSession (whose URL cache is on disk and which keeps cookies): only through an ephemeral
/// session with no URL cache and no cookies, under `SameOriginRedirects`. The decoded images alone are kept, in memory
/// (PD12), keyed by account, cover and size, and dropped whenever the session changes. A body over 8 MB is refused
/// (a Content-Length over it at once, a streamed one as it passes it) and the image is decoded straight down to the
/// pixel size asked for, so a hostile cover can't fill the TV's memory. The URL is built when the cover is fetched,
/// through the session's client then, so a restored session that signs in later still gets authenticated covers.
@MainActor @Observable
final class TVArtworkLoader {
    static let shared = TVArtworkLoader()

    /// M3: the most a cover may be.
    static let maxBytes = 8_000_000

    /// Ephemeral, no URL cache, no cookies (`URLSessionTransport.defaultConfiguration()`; hosted tests pin it).
    nonisolated static let sessionConfiguration: URLSessionConfiguration = URLSessionTransport.defaultConfiguration()
    private nonisolated static let defaultTransport: HTTPTransport =
        URLSessionTransport(timeout: 20, session: SameOriginRedirects.session(configuration: sessionConfiguration))

    /// Bumped on every session change: views reload, and a fetch started before it isn't kept.
    private(set) var generation = 0
    @ObservationIgnored private let transport: HTTPTransport
    @ObservationIgnored private var client: NavidromeClient?
    @ObservationIgnored private let cache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init(transport: HTTPTransport? = nil) {
        self.transport = transport ?? Self.defaultTransport
        cache.countLimit = 300
        cache.totalCostLimit = 120_000_000
    }

    /// Sign-in, restore or sign-out: the old account's covers leave memory and its fetches are dropped.
    func sessionChanged(client: NavidromeClient?) {
        self.client = client
        cache.removeAllObjects()
        inFlight.values.forEach { $0.cancel() }
        inFlight = [:]
        generation += 1
    }

    /// The cover `coverId` at about `pixelSize` pixels square; nil signed out, on any failure, or when the session
    /// changed while it loaded.
    func image(_ coverId: String, pixelSize: Int) async -> UIImage? {
        guard let client else { return nil }
        let size = min(max(pixelSize, 1), 2000)
        let key = "\(ObjectIdentifier(client).hashValue)|\(coverId)@\(size)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let task = inFlight[key] { return await task.value }
        guard let url = client.coverArtURL(id: coverId, size: size) else { return nil }
        let started = generation
        let transport = transport
        let task = Task<UIImage?, Never> {
            guard let (data, response) = try? await transport.send(URLRequest(url: url), maxBytes: Self.maxBytes),
                  response.statusCode == 200, !Task.isCancelled else { return nil }
            return await Task.detached(priority: .utility) { Self.downsample(data, maxPixel: size) }.value
        }
        inFlight[key] = task
        let image = await task.value
        guard generation == started else { return nil }   // signed out or in meanwhile
        inFlight[key] = nil
        if let image {
            let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
            cache.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    /// M3: decoded straight to at most `maxPixel` on the longer side (never the full bitmap first); nil if it isn't an
    /// image.
    nonisolated static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel)] as [CFString: Any] as CFDictionary
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}
