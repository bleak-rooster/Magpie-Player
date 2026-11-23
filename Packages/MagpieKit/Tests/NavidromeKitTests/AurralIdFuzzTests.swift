import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
@testable import NavidromeKit

/// Round 29 D (owner, 2026-11-23): Aurral's ids are opaque `<kind>:<percent-encoded key>` strings, possibly long
/// (plan §2.2). Over 1,024 UTF-8 bytes one is refused: a row carrying it is dropped at decode, and it is never sent;
/// every id goes out percent-encoded through `URLQueryItem` (D369).
@Suite struct AurralIdFuzzTests {
    @Test func ids_longIdRefused() async throws {
        let stub = StubAurralSubsonic()
        let fits = "song:" + String(repeating: "k", count: 1_019)
        let long = fits + "k"
        stub.setExtraAlbumSongs([["id": fits, "title": "Fits"], ["id": long, "title": "Too Long"],
                                 ["id": "song:s9", "title": "Long Album", "albumId": "album:" + String(repeating: "x", count: 1_100)]])
        let client = aurralClient(stub)
        _ = try await client.connect()
        let album = try await client.album(id: "album:al1")
        let ids = album.songs?.map(\.id) ?? []
        #expect(ids.contains(fits))
        #expect(!ids.contains(long))
        #expect(ids.count == 4)   // the two stub songs, the one that fits, the one whose album id was too long
        // A referenced id that is too long is dropped from the row; the row stays.
        let song = try #require(album.songs?.first { $0.id == "song:s9" })
        #expect(song.albumId == nil)
        // And a long id is never sent.
        let before = stub.requests.count
        await #expect(throws: NavidromeError.notOnThisServer) { _ = try await client.song(id: long) }
        #expect(stub.requests.count == before)
        #expect(client.streamURL(songId: long, maxBitRate: nil, format: nil) == nil)
        #expect(client.coverArtURL(id: long, size: 300) == nil)
    }

    @Test func ids_percentEncoded() async throws {
        let stub = StubAurralSubsonic()
        let id = "song:name%3Asong%3AA%20B&x=1+2#frag?é/"
        stub.setSongs([.init(id: id, title: "Odd")])
        let client = aurralClient(stub)
        _ = try await client.connect()
        let song = try await client.song(id: id)
        #expect(song.id == id)
        let request = try #require(stub.requests.last)
        let raw = try #require(request.url?.absoluteString)
        #expect(raw.contains("id=song:name%253Asong%253AA%2520B%26x%3D1%2B2%23frag?%C3%A9/"))
        let stream = try #require(client.streamURL(songId: id, maxBitRate: nil, format: nil))
        #expect(URLComponents(url: stream, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value == id)
        #expect(stream.fragment == nil)
    }

    /// Seeded: hostile ids (every byte class, separators, percent signs, unicode, lengths around the bound) through
    /// decode, the URL builders, the allow-list and the picture rebuild. Nothing traps; every id sent decodes back to
    /// itself; nothing over the bound is sent.
    @Test func ids_fuzzNeverTraps() async throws {
        var rng = SeededRNG(seed: 0x2911_D369)
        let alphabet = Array("abcXYZ019:%&=+#?/ \\\"'<>{}[]\u{0}\u{7F}éß漢😀\u{202E}\u{FEFF}\n\t.;,")
        func randomId() -> String {
            let lengths = [0, 1, 5, 64, 1_000, 1_023, 1_024, 1_025, 1_500]
            let length = rng.chance(0.3) ? lengths.randomElement(using: &rng)! : Int.random(in: 0...80, using: &rng)
            var s = rng.chance(0.5) ? ["song:", "album:", "artist:", "flow:", "shared:", "art-album:"].randomElement(using: &rng)! : ""
            while s.unicodeScalars.count < length { s.append(alphabet.randomElement(using: &rng)!) }
            return s
        }
        let stub = StubAurralSubsonic()
        let client = aurralClient(stub)
        _ = try await client.connect()
        for round in 0..<60 {
            let ids = (0..<8).map { _ in randomId() }
            stub.setExtraAlbumSongs(ids.map { ["id": $0, "title": "t", "albumId": $0, "artistId": $0, "coverArt": $0] })
            let album = try await client.album(id: "album:al1")
            for song in album.songs ?? [] {
                #expect(song.id.utf8.count <= AurralLibraryMethod.maxIdBytes)
                for ref in [song.albumId, song.artistId, song.coverArtId].compactMap({ $0 }) {
                    #expect(ref.utf8.count <= AurralLibraryMethod.maxIdBytes)
                }
            }
            for id in ids {
                let fits = id.utf8.count <= AurralLibraryMethod.maxIdBytes
                for url in [client.streamURL(songId: id, maxBitRate: 128, format: "mp3", timeOffset: round),
                            client.coverArtURL(id: id, size: 300)] {
                    if !fits { #expect(url == nil); continue }
                    // Decoded byte for byte (Foundation's own decoding drops a leading U+FEFF; a server doesn't).
                    let sent = url.flatMap { u in
                        URLComponents(url: u, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems?
                            .first { $0.name == "id" }?.value.map(Self.percentDecoded)
                    }
                    #expect(sent == Array(id.utf8), "round \(round)")
                }
                _ = AurralLibraryMethod.allows(method: "deletePlaylist", query: [URLQueryItem(name: "id", value: id)])
                _ = LibraryArtOrigin.rebuild(id, on: stub.base)
                _ = LibraryArtOrigin.rebuild("/rest/artistImage?id=\(id)&sig=\(id)", on: stub.base)
            }
        }
        #expect(stub.requests.allSatisfy { ($0.url?.absoluteString.utf8.count ?? 0) < 8_000 })
    }

    /// `%XX` → its byte, every other byte as is.
    static func percentDecoded(_ s: String) -> [UInt8] {
        var out: [UInt8] = [], bytes = Array(s.utf8), i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "%"), i + 2 < bytes.count,
               let byte = UInt8(String(decoding: bytes[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(byte); i += 3
            } else {
                out.append(bytes[i]); i += 1
            }
        }
        return out
    }
}
