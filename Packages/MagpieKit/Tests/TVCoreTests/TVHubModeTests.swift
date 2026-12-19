import CryptoKit
import Foundation
import HubKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import TVCore

/// Round 43 I4 (owner, 2026-12-18; D675, D677): what the Apple TV builds in Magpie server mode: its library (Navidrome,
/// or the Aurral library when the server has no Navidrome) from the server's account answer, through `HubTransport`,
/// with the library key as the media-read token; the saved item read with bounds; and a carried account key used only
/// for the library it was proven against. Against `StubHub`; nothing leaves the process.

func tvMD5(_ s: String) -> String { Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }

func tvQuery(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
}

let tvSubsonicOK = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true}}"#.utf8)

/// A Navidrome behind the stub hub that knows `jordan-nd` / `nd-secret`.
func tvUpstreamNavidrome(folders: String = #"[{"id":1,"name":"Music"},{"id":2,"name":"Finds"}]"#) -> MockTransport {
    let navidrome = MockTransport()
    navidrome.stub(method: "POST", pathSuffix: "/auth/login",
                   body: Data(#"{"id":"nd-7","isAdmin":false,"name":"Jordan","username":"jordan-nd","token":"jwt-1"}"#.utf8))
    navidrome.stub(pathSuffix: "/rest/ping", body: tvSubsonicOK)
    navidrome.stub(pathSuffix: "/rest/getMusicFolders",
                   body: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","musicFolders":{"musicFolder":\#(folders)}}}"#.utf8))
    return navidrome
}

/// A signed-in hub item for `device`, its library chosen from the stub's account answer.
func tvSavedHub(_ stub: StubHub, _ device: HubDeviceCredential) async throws -> TVSavedHub {
    let account = try await HubClient(base: stub.base, transport: stub, deviceToken: device.deviceToken).account()
    return TVSavedHub(base: stub.base, username: stub.username, deviceId: device.deviceId, deviceToken: device.deviceToken,
                      libraryKey: device.libraryKey, library: TVHubLibrary.choose(account))
}

@Suite struct TVHubModeTests {
    /// Navidrome set and signed in on the server: the TV's library is `<hub>/hub/navidrome` with the Magpie username and
    /// the library key; every call carries the device's bearer and no client credential reaches Navidrome; a stream URL
    /// carries only md5(library key + salt), never `p` or the key itself.
    @Test func libraryThroughTheHub() async throws {
        let navidrome = tvUpstreamNavidrome()
        let stub = StubHub()
        let instance = stub.setUpstream(.navidrome, base: URL(string: "http://nas.local:4533")!, transport: navidrome,
                                        signIn: .password(username: "jordan-nd", password: "nd-secret"))
        let device = stub.issueDevice(name: "Apple TV", kind: .tv)
        let saved = try await tvSavedHub(stub, device)
        #expect(saved.library == TVHubLibrary(source: .navidrome, instance: instance, username: "jordan-nd"))
        let session = try #require(saved.session())
        #expect(session.source == .navidrome)
        #expect(session.endpoint.bases == [URL(string: "https://music.example/hub/navidrome")!])
        #expect(session.credentials.username == "jordan" && session.credentials.password == device.libraryKey)
        #expect(session.accountScopeOverride == nil)

        let transport = HubTransport(stub, credential: try #require(saved.credential))
        let client = session.makeClient(transport: transport)
        _ = try await client.connect()
        #expect(try await client.musicFolders().map(\.name) == ["Music", "Finds"])
        for request in stub.requests where request.url?.path.hasPrefix("/hub/navidrome") == true {
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(device.deviceToken)")
        }
        for request in navidrome.requests {
            let text = "\(request.url?.absoluteString ?? "") \(request.allHTTPHeaderFields ?? [:]) \(String(decoding: request.httpBody ?? Data(), as: UTF8.self))"
            #expect(!text.contains(device.libraryKey) && !text.contains(device.deviceToken))
        }
        let stream = try #require(client.streamURL(songId: "s1", maxBitRate: nil, format: nil))
        let q = tvQuery(stream)
        #expect(stream.path == "/hub/navidrome/rest/stream")
        #expect(q["u"] == "jordan" && q["p"] == nil && q["apiKey"] == nil && !stream.absoluteString.contains(device.libraryKey))
        #expect(q["t"] == tvMD5(device.libraryKey + (q["s"] ?? "")))
    }

    /// No Navidrome on the server but an Aurral that is: the Aurral library flavour with the Magpie username and the
    /// library key (D370 holds). Navidrome set but without this user's sign-in: no library (the TV says to set it up
    /// on the Magpie server), never a fall back to Aurral.
    @Test func aurralLibraryWhenNoNavidrome() async throws {
        let library = StubAurralSubsonic(base: URL(string: "http://nas.local:3001")!)
        library.setSongs([.init(id: "song:1", title: "One")])
        let stub = StubHub()
        let instance = stub.setUpstream(.aurral, base: URL(string: "http://nas.local:3001")!, transport: library,
                                        signIn: .password(username: StubAurralSubsonic.defaultUsername,
                                                          password: StubAurralSubsonic.defaultPassword))
        let device = stub.issueDevice(name: "Apple TV", kind: .tv)
        let saved = try await tvSavedHub(stub, device)
        #expect(saved.library?.source == .aurral && saved.library?.instance == instance)
        let session = try #require(saved.session())
        #expect(session.endpoint.bases == [URL(string: "https://music.example/hub/aurral")!])
        let client = session.makeClient(transport: HubTransport(stub, credential: try #require(saved.credential)))
        #expect(client.flavour == .aurral(username: "jordan", password: device.libraryKey))
        #expect(try await client.song(id: "song:1").title == "One")
        let stream = try #require(client.streamURL(songId: "song:1", maxBitRate: nil, format: nil))
        let q = tvQuery(stream)
        #expect(q["p"] == nil && q["u"] == "jordan" && q["t"] == tvMD5(device.libraryKey + (q["s"] ?? "")))

        stub.setUpstream(.navidrome, base: URL(string: "http://nas.local:4533")!, transport: tvUpstreamNavidrome(), signIn: nil)
        let account = try await HubClient(base: stub.base, transport: stub, deviceToken: device.deviceToken).account()
        #expect(account.service(.navidrome).state == .needsSignIn)
        #expect(TVHubLibrary.choose(account) == nil)
        #expect(TVSavedHub(base: stub.base, username: "jordan", deviceId: device.deviceId, deviceToken: device.deviceToken,
                           libraryKey: device.libraryKey, library: nil).session() == nil)
    }

    /// The carried account key (the direct account's) is used only while the server's library is the one it was proven
    /// against: same source and the same instance. `TVAccountScope` honours it, so the TV's per-account settings and
    /// waiting plays stay where they were.
    @Test func carriedKeyOnlyForTheProvenLibrary() throws {
        let direct = TVSavedSession(source: .navidrome, endpoint: ServerEndpoint(bases: [URL(string: "http://nas.local:4533")!]),
                                    credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"))
        let directScope = try #require(TVAccountScope.scope(direct))
        let carried = TVHubCarried(accountScope: directScope, source: .navidrome, instance: "9f2c41d07a6be583",
                                   provedAt: Date(timeIntervalSince1970: 1_800_000_000))
        var saved = TVSavedHub(base: URL(string: "https://music.example")!, username: "jordan", deviceId: "d_0f3a9c1e7b2d4a60",
                               deviceToken: "mgpd_" + String(repeating: "a", count: 43),
                               libraryKey: "mgpl_" + String(repeating: "b", count: 43),
                               library: TVHubLibrary(source: .navidrome, instance: "9f2c41d07a6be583", username: "jordan"),
                               carried: carried)
        let session = try #require(saved.session())
        #expect(session.accountScopeOverride == directScope)
        #expect(TVAccountScope.scope(session) == directScope)
        saved.library?.instance = "41aa07c3d9e2b816"   // the admin pointed the server at another Navidrome
        #expect(try #require(saved.session()).accountScopeOverride == nil)
        #expect(TVAccountScope.scope(try #require(saved.session())) != directScope)
        saved.library = TVHubLibrary(source: .aurral, instance: "9f2c41d07a6be583", username: "jordan")
        #expect(try #require(saved.session()).accountScopeOverride == nil)
    }

    /// The saved item round-trips and is read with bounds: tokens in Magpie's shapes only, both or neither, a plain web
    /// address, a short username; anything else reads as nothing. Its description never shows a token.
    @Test func savedItemBoundedDecode() throws {
        let good = TVSavedHub(base: URL(string: "https://music.example")!, username: "jordan", deviceId: "d_0f3a9c1e7b2d4a60",
                              deviceToken: "mgpd_" + String(repeating: "a", count: 43),
                              libraryKey: "mgpl_" + String(repeating: "b", count: 43),
                              library: TVHubLibrary(source: .navidrome, instance: "9f2c41d07a6be583", username: "jordan"))
        let data = try JSONEncoder().encode(good)
        #expect(TVSavedHub.decode(data) == good)
        #expect(!"\(good)".contains("mgpd_") && !"\(good)".contains("mgpl_") && !String(reflecting: good).contains("mgpd_"))
        var noKey = good; noKey.libraryKey = nil
        #expect(TVSavedHub.decode(try JSONEncoder().encode(noKey)) == nil)
        var odd = good; odd.deviceToken = "Bearer x"
        #expect(TVSavedHub.decode(try JSONEncoder().encode(odd)) == nil)
        var signedOut = good; signedOut.deviceToken = nil; signedOut.libraryKey = nil
        #expect(TVSavedHub.decode(try JSONEncoder().encode(signedOut))?.isSignedIn == false)
        var userInAddress = good; userInAddress.base = URL(string: "https://jordan:pw@music.example")!
        #expect(TVSavedHub.decode(try JSONEncoder().encode(userInAddress)) == nil)
        var long = good; long.username = String(repeating: "j", count: 300)
        #expect(TVSavedHub.decode(try JSONEncoder().encode(long)) == nil)
        #expect(TVSavedHub.decode(Data(repeating: 0x20, count: TVSavedHub.maxBytes + 1)) == nil)
    }
}
