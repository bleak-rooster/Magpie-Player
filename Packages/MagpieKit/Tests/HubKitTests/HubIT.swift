import Foundation
import Testing
import MagpieCore
@testable import HubKit
import LidarrKit
import NavidromeKit

/// Round 43 I1 (owner, 2026-12-18; D657): the app's clients against a real Magpie server, the web repo's own, started on
/// 127.0.0.1 by `dev/hub/start.sh` with the dev stack's Navidrome and Lidarr behind it. Only with `MAGPIE_IT=1`; refuses
/// anything but 127.0.0.1 and a file without the dev marker (G0).
enum HubDevStack {
    static var enabled: Bool { ProcessInfo.processInfo.environment["MAGPIE_IT"] == "1" }

    enum Failure: Error { case missingEnv, notLocal(String), notDevHub }

    static func load() throws -> (url: URL, username: String, password: String) {
        // Tests/HubKitTests/HubIT.swift → repo root is five levels up.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let text = try? String(contentsOf: root.appendingPathComponent("dev/.hub-data/hub.env"), encoding: .utf8) else {
            throw Failure.missingEnv
        }
        guard text.contains("Magpie dev hub") else { throw Failure.notDevHub }
        var env: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { env[parts[0]] = parts[1] }
        }
        guard let urlText = env["MAGPIE_HUB_URL"], let url = URL(string: urlText), let user = env["MAGPIE_HUB_USER"],
              let password = env["MAGPIE_HUB_PASSWORD"] else { throw Failure.missingEnv }
        guard url.host() == "127.0.0.1" else { throw Failure.notLocal(url.host() ?? "?") }
        return (url, user, password)
    }
}

@Suite(.enabled(if: HubDevStack.enabled, "set MAGPIE_IT=1 and run dev/hub/start.sh to run the Magpie server tests"))
struct HubIT {
    @Test func signsInReadsPlaysAndSignsOut() async throws {
        let cfg = try HubDevStack.load()
        let client = HubClient(base: cfg.url, transport: URLSessionTransport())
        let info = try await client.info()
        #expect(info.state == .ready)
        let answer = try await client.signIn(username: cfg.username, password: cfg.password, deviceName: "Magpie IT", deviceKind: .iphone)
        let transport = HubTransport(URLSessionTransport(), credential: HubCredential(base: cfg.url, token: answer.credential.deviceToken))
        #expect(answer.me.service(.navidrome).state == .ready)

        // The library through the hub, with the library key as the client's password.
        let navidrome = NavidromeClient(endpoint: ServerEndpoint(bases: [try #require(HubPlaceholders.base(.navidrome, hub: cfg.url))]),
                                        credentials: NavidromeCredentials(username: answer.me.user.username,
                                                                          password: answer.credential.libraryKey),
                                        transport: transport)
        _ = try await navidrome.connect()
        let albums = try await navidrome.albumList(.alphabeticalByName, size: 5, offset: 0)
        let album = try #require(albums.first)
        let song = try #require(try await navidrome.album(id: album.id).songs?.first)

        // A stream URL plays with no header: a HEAD with a Range, as AVPlayer starts.
        let stream = try #require(navidrome.streamURL(songId: song.id, maxBitRate: nil, format: nil))
        var head = URLRequest(url: stream)
        head.httpMethod = "HEAD"
        head.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        let (_, played) = try await URLSessionTransport().send(head)
        #expect([200, 206].contains(played.statusCode))

        // Lidarr's status through the hub, with the per-instance placeholder key.
        let instance = try #require(answer.me.service(.lidarr).instance)
        let lidarr = LidarrClient(base: try #require(HubPlaceholders.base(.lidarr, hub: cfg.url)),
                                  apiKey: HubPlaceholders.lidarrKey(instance: instance), transport: transport)
        #expect(try await lidarr.status().version.hasPrefix("3."))

        // Signed out: the device token stops working at once.
        let signedIn = HubClient(base: cfg.url, transport: URLSessionTransport(), deviceToken: answer.credential.deviceToken)
        try await signedIn.signOut()
        await #expect(throws: HubError.signedOut) { _ = try await signedIn.me() }
    }
}
