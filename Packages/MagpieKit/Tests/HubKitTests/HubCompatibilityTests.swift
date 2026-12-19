import CryptoKit
import Foundation
import Testing
import AudioMuseKit
import AurralKit
import MagpieCore
import MagpieTestSupport
@testable import HubKit
@testable import NavidromeKit

/// Round 43 I1 (owner, 2026-12-18; D654, D657; plan §2.3 "the no-change client trick"): every client runs unchanged
/// against the Magpie server: it gets the placeholders of §4.5, `HubTransport` strips what it sends and adds the
/// device's bearer, and the server (here `StubHub`) answers its sign-in and injects the real one. The services never
/// see a placeholder, a library key or the Magpie password.
@Suite struct HubCompatibilityTests {
    static let hub = URL(string: "https://music.example")!

    static func md5(_ s: String) -> String { Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }

    static func query(_ request: URLRequest) -> [String: String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    /// The device signed in, and its transport.
    static func signedIn(_ stub: StubHub) -> (HubDeviceCredential, HubTransport) {
        let device = stub.issueDevice()
        return (device, HubTransport(stub, credential: HubCredential(base: hub, token: device.deviceToken)))
    }

    static let subsonicOK = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)

    @Test func navidromeClientUnchangedThroughStubHub() async throws {
        let navidrome = MockTransport()
        navidrome.stub(method: "POST", pathSuffix: "/auth/login") { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]
            guard body == ["username": "jordan-nd", "password": "nd-secret"] else { return .init(status: 401) }
            return .init(status: 200, body: Data(#"{"id":"nd-7","isAdmin":false,"name":"Jordan","username":"jordan-nd","token":"jwt-1"}"#.utf8))
        }
        navidrome.stub(pathSuffix: "/rest/ping", body: Self.subsonicOK)
        navidrome.stub(pathSuffix: "/rest/getMusicFolders", body: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","musicFolders":{"musicFolder":[{"id":1,"name":"Music"}]}}}"#.utf8))
        navidrome.stub(pathSuffix: "/api/library") { request in
            let jwt = request.value(forHTTPHeaderField: "X-ND-Authorization")
            guard jwt == "Bearer jwt-1" || jwt == "Bearer jwt-2" else { return .init(status: 401) }
            return .init(status: 200, body: Data(#"[{"id":1,"name":"Music","path":"/music"}]"#.utf8),
                         headers: ["X-ND-Authorization": "Bearer jwt-2", "Set-Cookie": "nd=1"])
        }
        navidrome.stub(pathSuffix: "/rest/stream", body: Data([0x49, 0x44, 0x33]), headers: ["Content-Type": "audio/mpeg"])
        let stub = StubHub()
        stub.setUpstream(.navidrome, base: URL(string: "http://nas.local:4533")!, transport: navidrome,
                         signIn: .password(username: "jordan-nd", password: "nd-secret"))
        let (device, transport) = Self.signedIn(stub)
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [try #require(HubPlaceholders.base(.navidrome, hub: Self.hub))]),
                                     credentials: NavidromeCredentials(username: stub.username, password: device.libraryKey),
                                     transport: transport)
        let login = try await client.connect()
        #expect(login.userId == "nd-7" && login.username == "jordan" && login.jwt == HubPlaceholders.session)
        #expect(login.subsonicToken == Self.md5(device.libraryKey + login.subsonicSalt) && login.subsonicSalt.count == 12)
        #expect(try await client.musicFolders().map(\.name) == ["Music"])
        #expect(try await client.libraries().map(\.path) == ["/music"])
        _ = try await client.libraries()

        // What Navidrome was sent: its own sign-in, each /rest call with a fresh salt, the JWT kept and refreshed.
        let rest = navidrome.requests.filter { $0.url?.path.contains("/rest/") == true }
        for r in rest {
            let q = Self.query(r)
            #expect(q["u"] == "jordan-nd" && q["t"] == Self.md5("nd-secret" + (q["s"] ?? "")) && q["p"] == nil && q["apiKey"] == nil)
        }
        #expect(Set(rest.compactMap { Self.query($0)["s"] }).count == rest.count)
        let natives = navidrome.requests.filter { $0.url?.path == "/api/library" }
        #expect(natives.map { $0.value(forHTTPHeaderField: "X-ND-Authorization") } == ["Bearer jwt-1", "Bearer jwt-2"])
        for r in navidrome.requests {
            let text = "\(r.url?.absoluteString ?? "") \(r.allHTTPHeaderFields ?? [:]) \(String(decoding: r.httpBody ?? Data(), as: UTF8.self))"
            #expect(!text.contains(device.libraryKey) && !text.contains(device.deviceToken) && !text.contains(HubPlaceholders.session))
        }

        // The stream URL: the library-key token, no password, no `p`, no `apiKey`; it plays with no headers at all.
        let stream = try #require(client.streamURL(songId: "s1", maxBitRate: nil, format: nil))
        let q = Self.query(URLRequest(url: stream))
        #expect(q["u"] == "jordan" && q["t"] == Self.md5(device.libraryKey + (q["s"] ?? "")) && q["p"] == nil && q["apiKey"] == nil)
        #expect(!stream.absoluteString.contains(device.libraryKey) && !stream.absoluteString.contains(StubHub.defaultPassword))
        let (bytes, response) = try await stub.send(URLRequest(url: stream))
        #expect(response.statusCode == 200 && bytes == Data([0x49, 0x44, 0x33]))
        let upstreamStream = try #require(navidrome.requests.last)
        #expect(Self.query(upstreamStream)["u"] == "jordan-nd")
        // The library-key token is only for media: the same token on another call, or a revoked device, is signed out.
        let folders = try #require(URL(string: stream.absoluteString.replacingOccurrences(of: "/rest/stream", with: "/rest/getMusicFolders")))
        #expect(try await stub.send(URLRequest(url: folders)).1.statusCode == 401)
        stub.revokeAll()
        let (_, revoked) = try await stub.send(URLRequest(url: stream))
        #expect(revoked.statusCode == 401 && revoked.value(forHTTPHeaderField: "X-Magpie-Hub-Error") == "signed_out")
    }

    @Test func aurralClientUnchangedThroughStubHub() async throws {
        let aurral = StubAurral(host: "aurral-stub")
        let stub = StubHub()
        stub.setUpstream(.aurral, base: URL(string: "http://aurral-stub")!, transport: aurral,
                         signIn: .password(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword))
        let (_, transport) = Self.signedIn(stub)
        let base = try #require(HubPlaceholders.base(.aurral, hub: Self.hub))
        let login = try await AurralClient.signIn(base: base, username: stub.username, password: HubPlaceholders.aurralPassword,
                                                  transport: transport)
        #expect(login.token == HubPlaceholders.session)
        #expect(login.user.username == StubAurral.defaultUsername)
        let session = AurralSession(username: stub.username, password: HubPlaceholders.aurralPassword, login: login)
        let client = AurralClient(base: base, session: session, transport: transport)
        _ = try await client.health()
        _ = try await client.status()
        try await client.logout()
        let calls = aurral.requests.map { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" }
        #expect(calls == ["POST /api/auth/login", "GET /api/health", "GET /api/playlists/status"])
        let body = try #require(try JSONSerialization.jsonObject(with: aurral.requests[0].httpBody ?? Data()) as? [String: String])
        #expect(body == ["username": StubAurral.defaultUsername, "password": StubAurral.defaultPassword])
        #expect(aurral.requests[1].value(forHTTPHeaderField: "Authorization") == nil)   // open
        let bearer = try #require(aurral.requests[2].value(forHTTPHeaderField: "Authorization"))
        #expect(bearer.hasPrefix("Bearer ") && bearer != "Bearer \(HubPlaceholders.session)")
        // A refused saved sign-in comes back as the server's own refusal, which the client reads as a wrong password.
        let refused = StubHub()
        refused.setUpstream(.aurral, base: URL(string: "http://aurral-stub")!, transport: aurral,
                            signIn: .password(username: StubAurral.defaultUsername, password: "old-password"))
        let (_, other) = Self.signedIn(refused)
        await #expect(throws: AurralError.badLogin) {
            _ = try await AurralClient.signIn(base: base, username: refused.username, password: HubPlaceholders.aurralPassword,
                                              transport: other)
        }
    }

    @Test func audioMuseClientUnchangedThroughStubHub() async throws {
        let audioMuse = StubAudioMuse(username: "jordan-am", password: "am-secret")
        audioMuse.setSimilar(["b", "c"], to: "a")
        let stub = StubHub()
        stub.setUpstream(.audiomuse, base: URL(string: "http://nas.local:8000")!, transport: audioMuse,
                         signIn: .password(username: "jordan-am", password: "am-secret"))
        let (_, transport) = Self.signedIn(stub)
        let client = AudioMuseClient(base: try #require(HubPlaceholders.base(.audiomuse, hub: Self.hub)), username: stub.username,
                                     password: HubPlaceholders.audioMusePassword, transport: transport)
        try await client.check()
        #expect(try await client.similar(SimilarRequest(id: "a", n: 5)).map(\.id) == ["b", "c"])
        // The emulated sign-in's cookie never reaches AudioMuse-AI; its own does.
        for r in audioMuse.requests where r.httpMethod == "GET" {
            let cookie = r.value(forHTTPHeaderField: "Cookie") ?? ""
            #expect(!cookie.isEmpty && !cookie.contains(HubPlaceholders.session))
        }
        #expect(audioMuse.signIns >= 1)
        let signIn = try #require(audioMuse.requests.first { $0.httpMethod == "POST" })
        #expect(try JSONSerialization.jsonObject(with: signIn.httpBody ?? Data()) as? [String: String] == ["user": "jordan-am", "password": "am-secret"])
        // A session that ended is signed in again once, without the client knowing.
        audioMuse.endSessions()
        #expect(try await client.similar(SimilarRequest(id: "a", n: 5)).map(\.id) == ["b", "c"])
    }

    @Test func aurralLibraryFlavourWithTheLibraryKey() async throws {
        let library = StubAurralSubsonic(base: URL(string: "http://nas.local:3001")!)
        library.setSongs([.init(id: "song:1", title: "One")])
        let stub = StubHub()
        stub.setUpstream(.aurral, base: URL(string: "http://nas.local:3001")!, transport: library,
                         signIn: .password(username: StubAurralSubsonic.defaultUsername, password: StubAurralSubsonic.defaultPassword))
        let (device, transport) = Self.signedIn(stub)
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [try #require(HubPlaceholders.base(.aurral, hub: Self.hub))]),
                                     credentials: NavidromeCredentials(username: "", password: ""), transport: transport,
                                     flavour: .aurral(username: stub.username, password: device.libraryKey))
        _ = try await client.connect()
        _ = try await client.song(id: "song:1")
        // D370 holds: no `p`, no `apiKey`, a fresh salt each URL, the library key only as md5(key + salt).
        let stream = try #require(client.streamURL(songId: "song:1", maxBitRate: nil, format: nil))
        let q = Self.query(URLRequest(url: stream))
        #expect(q["p"] == nil && q["apiKey"] == nil && q["u"] == "jordan" && q["t"] == Self.md5(device.libraryKey + (q["s"] ?? "")))
        let second = try #require(client.streamURL(songId: "song:1", maxBitRate: nil, format: nil))
        #expect(Self.query(URLRequest(url: second))["s"] != q["s"])
        #expect(try await stub.send(URLRequest(url: stream)).1.statusCode == 200)
        // Aurral's library saw only the stored sign-in, salted per call.
        for r in library.requests {
            let rq = Self.query(r)
            #expect(rq["u"] == StubAurralSubsonic.defaultUsername && rq["p"] == nil && rq["apiKey"] == nil)
            #expect(rq["t"] == Self.md5(StubAurralSubsonic.defaultPassword + (rq["s"] ?? "")))
        }
        #expect(library.methods.contains("stream"))
    }

    /// The stub's own answers have the shared fixtures' shapes (the app's UI tests and I2 run against it).
    @Test func stubHubAnswersInTheFixturesShapes() async throws {
        let stub = StubHub()
        stub.setUpstream(.navidrome, base: URL(string: "http://nas.local:4533")!, transport: MockTransport(),
                         signIn: .password(username: "jordan", password: "x"))
        stub.setListenBrainz(token: "lb-token")
        let client = HubClient(base: Self.hub, transport: stub)
        let info = try await client.info()
        let fixture = try HubContract.decodeInfo(HubFixtures.data("info.json"))
        #expect(info == fixture)
        let answer = try await client.signIn(username: "Jordan", password: StubHub.defaultPassword, deviceName: "iPhone", deviceKind: .iphone)
        #expect(answer.me.service(.navidrome).state == .ready && answer.me.service(.navidrome).username == "jordan")
        #expect(answer.me.service(.listenbrainz) == HubService(state: .ready, username: "jordan"))
        #expect(answer.me.service(.lidarr).state == .notSetUp)
        let me = try await HubClient(base: Self.hub, transport: stub, deviceToken: answer.credential.deviceToken).me()
        #expect(me == answer.me)
        await #expect(throws: HubError.wrongSignIn) {
            _ = try await client.signIn(username: "jordan", password: "nope-nope", deviceName: "iPhone", deviceKind: .iphone)
        }
        try await HubClient(base: Self.hub, transport: stub, deviceToken: answer.credential.deviceToken).signOut()
        await #expect(throws: HubError.signedOut) {
            _ = try await HubClient(base: Self.hub, transport: stub, deviceToken: answer.credential.deviceToken).me()
        }
    }

    /// Fix round 1 (M5): the stub's own answers have exactly the fixtures' keys, at every level (`me` and the sign-in),
    /// set up as the fixtures are. One known difference: the stub names slskd's instance when it isn't permitted, as
    /// §4.3 says ("instance: present whenever the admin has set the service"), where `me.json` has none.
    @Test func stubHubAnswersCarryTheFixturesKeys() async throws {
        let stub = StubHub()
        stub.setUpstream(.navidrome, base: URL(string: "http://nas.local:4533")!, transport: MockTransport(),
                         signIn: .password(username: "jordan", password: "x"))
        stub.setUpstream(.aurral, base: URL(string: "http://nas.local:3001")!, transport: MockTransport(), signIn: nil)
        stub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8686")!, transport: MockTransport(), signIn: .apiKey("test-key"))
        stub.setUpstream(.slskd, base: URL(string: "http://nas.local:5030")!, transport: MockTransport(), signIn: .apiKey("test-key"))
        stub.setPermissions(lidarr: true, slskd: false)
        stub.setListenBrainz(token: "lb-token")
        // The raw answers, as the client got them.
        let seen = Captured(stub)
        let client = HubClient(base: Self.hub, transport: seen)
        let answer = try await client.signIn(username: "jordan", password: StubHub.defaultPassword, deviceName: "iPhone", deviceKind: .iphone)
        _ = try await HubClient(base: Self.hub, transport: seen, deviceToken: answer.credential.deviceToken).me()
        let meData = try #require(seen.answer(for: "/hub/api/me"))
        let signInData = try #require(seen.answer(for: "/hub/api/devices"))
        let infoData = try #require(seen.answer(for: "/hub/api/info"))
        func shape(_ value: Any, at path: String = "") -> [String] {
            guard let o = value as? [String: Any] else { return [path] }
            return o.keys.sorted().flatMap { key -> [String] in
                path.hasSuffix(".services.slskd") && key == "instance" ? [] : shape(o[key] ?? NSNull(), at: path + "." + key)
            }
        }
        for (data, fixture) in [(meData, "me.json"), (signInData, "devices-sign-in.json"), (infoData, "info.json")] {
            let got = shape(try JSONSerialization.jsonObject(with: data))
            let want = shape(try JSONSerialization.jsonObject(with: HubFixtures.data(fixture)))
            #expect(got == want, "\(fixture): \(Set(got).symmetricDifference(want).sorted())")
        }
    }

    /// Lidarr and slskd only with the admin's permission, with the admin's key, never the placeholder.
    @Test func lidarrAndSlskdThroughStubHub() async throws {
        let lidarr = MockTransport()
        lidarr.stub(pathSuffix: "/api/v1/system/status", body: Data(#"{"version":"3.1.0"}"#.utf8))
        let slskd = FakeSlskd()
        let stub = StubHub()
        let lidarrInstance = stub.setUpstream(.lidarr, base: URL(string: "http://nas.local:8686")!, transport: lidarr, signIn: .apiKey("test-key"))
        stub.setUpstream(.slskd, base: URL(string: "http://nas.local:5030")!, transport: slskd, signIn: .apiKey(slskd.with { $0.apiKey }))
        let (_, transport) = Self.signedIn(stub)
        var status = URLRequest(url: URL(string: "https://music.example/hub/lidarr/api/v1/system/status")!)
        status.setValue(HubPlaceholders.lidarrKey(instance: lidarrInstance), forHTTPHeaderField: "X-Api-Key")
        #expect(try await transport.send(status).1.statusCode == 200)
        #expect(lidarr.requests.last?.value(forHTTPHeaderField: "X-Api-Key") == "test-key")
        let downloads = URLRequest(url: URL(string: "https://music.example/hub/slskd/api/v0/transfers/downloads")!)
        #expect(try await transport.send(downloads).1.statusCode == 200)
        #expect(slskd.requests.last?.value(forHTTPHeaderField: "X-API-Key") == slskd.with { $0.apiKey })
        stub.setPermissions(lidarr: false, slskd: false)
        let (_, refused) = try await transport.send(status)
        #expect(refused.statusCode == 403 && refused.value(forHTTPHeaderField: "X-Magpie-Hub-Error") == "not_permitted")
        #expect(try await transport.send(downloads).1.statusCode == 403)
        #expect(lidarr.requests.count == 1 && slskd.requests.count == 1)
    }
}

/// Keeps the last answer body per path (the stub's raw JSON).
final class Captured: HTTPTransport, @unchecked Sendable {
    private let inner: HTTPTransport
    private let lock = NSLock()
    private var answers: [String: Data] = [:]

    init(_ inner: HTTPTransport) { self.inner = inner }

    func answer(for path: String) -> Data? { lock.withLock { answers[path] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await inner.send(request)
        lock.withLock { answers[request.url?.path ?? ""] = data }
        return (data, response)
    }
}
