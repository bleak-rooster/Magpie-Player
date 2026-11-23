import Foundation
import MagpieCore

public enum LibraryArtOrigin {
    public struct Refused: Error {}
    public static let maxHops = 3
    public static func rebuild(_ raw: String, on base: URL) -> URL? { URL(string: raw) }
    public static func fetchCover(_ url: URL, base: URL, transport: HTTPTransport) async throws -> Data {
        try await transport.send(URLRequest(url: url)).0
    }
}

public enum LibraryArtRedirects { public static func allows(from: URL, to: URL) -> Bool { true } }
