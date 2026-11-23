import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
@testable import NavidromeKit

/// Round 29 D (owner, 2026-11-23, D375): the Aurral library flavour against a real Aurral 3 on the dev stack. Runs only
/// through `scripts/it.sh --aurral3`, which starts the `aurral3` container on an internal Docker network (no route to
/// the internet or any real server) behind a relay on `127.0.0.1`, and sets `MAGPIE_AURRAL3_URL`. Guard G0: the address
/// must be local and `dev/.env.local` must carry the dev marker and the dev Aurral account
/// (`AURRAL3_ADMIN_USER`, `AURRAL3_ADMIN_PASSWORD`). Plain `scripts/it.sh` (no `MAGPIE_AURRAL3_URL`) skips it.
enum AurralDevStack {
    static var enabled: Bool {
        DevStack.enabled && ProcessInfo.processInfo.environment["MAGPIE_AURRAL3_URL"] != nil
    }

    struct Config {
        var url: URL
        var user: String
        var password: String
    }

    static func load() throws -> Config {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let text = try? String(contentsOf: root.appendingPathComponent("dev/.env.local"), encoding: .utf8) else {
            throw DevStack.Failure.missingEnv
        }
        guard text.contains("Magpie dev stack") else { throw DevStack.Failure.notDevStack }
        var env: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { env[parts[0]] = parts[1] }
        }
        guard let urlText = ProcessInfo.processInfo.environment["MAGPIE_AURRAL3_URL"], let url = URL(string: urlText),
              let user = env["AURRAL3_ADMIN_USER"], let password = env["AURRAL3_ADMIN_PASSWORD"] else {
            throw DevStack.Failure.missingEnv
        }
        guard let host = url.host, ["127.0.0.1", "localhost"].contains(host) else { throw DevStack.Failure.notLocal(url.host ?? "?") }
        return Config(url: url, user: user, password: password)
    }
}

@Suite(.enabled(if: AurralDevStack.enabled, "scripts/it.sh --aurral3 runs this (the Aurral 3 dev container)"), .serialized)
struct AurralLibraryIT {
    private func client() throws -> (NavidromeClient, AurralDevStack.Config) {
        let cfg = try AurralDevStack.load()
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [cfg.url]),
                                     credentials: NavidromeCredentials(username: "unused", password: "unused"),
                                     transport: URLSessionTransport(),
                                     flavour: .aurral(username: cfg.user.lowercased(), password: cfg.password))
        return (client, cfg)
    }

    /// The songs of the first album in name order.
    private func firstAlbumSongs(_ client: NavidromeClient) async throws -> [Song] {
        let first = try #require(try await client.albumList(.alphabeticalByName, size: 1, offset: 0).first)
        return try await client.album(id: first.id).songs ?? []
    }

    @Test func pingAndBrowse() async throws {
        let (client, _) = try client()
        let login = try await client.connect()
        #expect(login.isAdmin)
        let artists = try await client.artists()
        #expect(!artists.isEmpty, "the dev library has artists")
        let first = try #require(try await client.albumList(.alphabeticalByName, size: 5, offset: 0).first)
        let album = try await client.album(id: first.id)
        #expect(!(album.songs ?? []).isEmpty)
        let found = try await client.search(String(album.name.prefix(4)))
        #expect(!(found.albums.isEmpty && found.songs.isEmpty))
        // The four unconfirmed list types (plan §10 risk 10): reported, so LibraryCapabilities can drop an empty one.
        for type in [AlbumListType.newest, .random] {
            let list = try await client.albumList(type, size: 5, offset: 0)
            print("AurralLibraryIT: getAlbumList2 type \(type.rawValue) answered \(list.count) album(s)")
        }
        // Plan §5 E2 req 3: whether `search3` with an empty query lists every song (E2's Library › Songs), reported.
        let everything = try await client.search("", songCount: 500, albumCount: 0, artistCount: 0)
        print("AurralLibraryIT: search3 with an empty query answered \(everything.songs.count) song(s)")
        if let genre = try await client.genres().first {
            print("AurralLibraryIT: getAlbumList2 type byGenre answered \(try await client.albums(genre: genre.name, size: 5, offset: 0).count) album(s)")
        }
    }

    @Test func streamRawAndMp3WithOffset() async throws {
        let (client, _) = try client()
        _ = try await client.connect()
        let song = try #require(try await firstAlbumSongs(client).first)
        for url in [client.streamURL(songId: song.id, maxBitRate: nil, format: "raw"),
                    client.streamURL(songId: song.id, maxBitRate: 128, format: "mp3", timeOffset: 5)] {
            let (data, response) = try await URLSessionTransport(timeout: 60).send(URLRequest(url: try #require(url)),
                                                                                  maxBytes: 64 * 1024 * 1024)
            #expect(response.statusCode == 200)
            #expect(!data.isEmpty)
        }
    }

    @Test func coverStaysOnTheOrigin() async throws {
        let (client, cfg) = try client()
        _ = try await client.connect()
        let albums = try await client.albumList(.alphabeticalByName, size: 5, offset: 0)
        guard let coverId = albums.compactMap(\.coverArtId).first else { return }
        let url = try #require(client.coverArtURL(id: coverId, size: 300))
        do {
            let data = try await LibraryArtOrigin.fetchCover(url, base: cfg.url, transport: URLSessionTransport())
            #expect(!data.isEmpty)
        } catch is LibraryArtOrigin.Refused {
            Issue.record("Aurral redirected a cover off its origin (or answered no picture)")
        } catch NavidromeError.http(404) {
            // No art for this album on the dev library: nothing was fetched elsewhere.
        }
    }

    @Test func favouritesAndOwnPlaylist() async throws {
        let (client, cfg) = try client()
        _ = try await client.connect()
        let songs = try await firstAlbumSongs(client)
        let song = try #require(songs.first)
        try await client.star(id: song.id)
        #expect(try await client.starred().songs.contains { $0.id == song.id })
        try await client.unstar(id: song.id)
        let made = try #require(try await client.createPlaylist(name: "Magpie IT \(UUID().uuidString.prefix(8))", songIds: [song.id]))
        #expect(made.id.hasPrefix("shared:"))
        try await client.updatePlaylist(id: made.id, name: nil, adding: songs.dropFirst().prefix(1).map(\.id), removingIndexes: [])
        let mine = try await client.playlists().first { $0.id == made.id }
        #expect(mine?.owner == cfg.user.lowercased())
        try await client.deletePlaylist(id: made.id)
        #expect(try await client.playlists().contains { $0.id == made.id } == false)
    }
}
