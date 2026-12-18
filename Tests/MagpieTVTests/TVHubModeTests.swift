import Foundation
import HubKit
import MagpieCore
import NavidromeKit
import Testing
import TVCore
@testable import Magpie

/// Round 43 I4 (owner, 2026-12-18; plan §5 I4; D675–D681): the Apple TV in Magpie server mode, on the model: a first
/// sign-in through the server, the library through it after a relaunch, signed out by the server back to Welcome, Sign
/// out a full one, and no library there said plainly. An in-process fake answers both the Magpie server
/// (`music.example`) and a direct Navidrome (`nas.local`); nothing leaves the process.

/// One transport for a Magpie server at `https://music.example` and a Navidrome at `http://nas.local:4533`. The server
/// answers §4's calls, emulates Navidrome's sign-in and passes `/hub/navidrome/rest/*` to its own library; the direct
/// Navidrome has its own. Each library: one recently played album of `songs`, and `folders`. Records every request.
final class TVFakeHub: HTTPTransport, @unchecked Sendable {
    struct Library {
        var songs: [(id: String, title: String, seconds: Int)]
        var folders = [(1, "Music"), (2, "Finds")]
        var failSongs = false
    }

    static let base = URL(string: "https://music.example")!
    static let direct = URL(string: "http://nas.local:4533")!
    static let deviceToken = "mgpd_" + String(repeating: "T", count: 43)
    static let libraryKey = "mgpl_" + String(repeating: "K", count: 43)
    static let instance = "9f2c41d07a6be583"

    private let lock = NSLock()
    private var seen: [URLRequest] = []
    private var revoked = false
    private var navidromeState = "ready"
    private var navidromeUser = "jordan"
    var directLibrary: Library
    var hubLibrary: Library

    init(direct: Library, hub: Library) { directLibrary = direct; hubLibrary = hub }

    static let songs: [(id: String, title: String, seconds: Int)] = [("s1", "One", 200), ("s2", "Two", 180)]

    var requests: [URLRequest] { lock.withLock { seen } }
    func revoke() { lock.withLock { revoked = true } }
    func setNavidrome(state: String, username: String = "jordan") { lock.withLock { navidromeState = state; navidromeUser = username } }

    /// "METHOD /path" of each request to the Magpie server.
    var hubCalls: [String] {
        requests.filter { $0.url?.host == "music.example" }.map { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen.append(request) }
        let url = try #require(request.url)
        let (status, body, headers) = answer(request, url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
        return (Data(body.utf8), response)
    }

    private func answer(_ request: URLRequest, _ url: URL) -> (Int, String, [String: String]) {
        let method = request.httpMethod ?? "GET", path = url.path
        if url.host == "nas.local" { return library(directLibrary, path: path, url: url) }
        guard url.host == "music.example" else { return (404, "", [:]) }
        if path == "/hub/api/info" { return (200, #"{"magpie":"hub","api":1,"state":"ready","directSignIn":true}"#, [:]) }
        if method == "POST", path == "/hub/api/devices" {
            return (201, #"{"deviceId":"d_0f3a9c1e7b2d4a60","deviceToken":"\#(Self.deviceToken)","libraryKey":"\#(Self.libraryKey)","me":\#(account)}"#, [:])
        }
        let gone = lock.withLock { revoked }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.deviceToken)", !gone else {
            return (401, #"{"magpieHubError":"signed_out"}"#, ["X-Magpie-Hub-Error": "signed_out", "X-Magpie-Refusal": "1"])
        }
        if path == "/hub/api/me" { return (200, account, [:]) }
        if method == "DELETE", path == "/hub/api/devices/current" { return (204, "", [:]) }
        if method == "POST", path == "/hub/navidrome/auth/login" {
            return (200, #"{"id":"nd-7","isAdmin":false,"name":"Jordan","username":"jordan","token":"magpie.hub.session","subsonicToken":"0123456789abcdef0123456789abcdef","subsonicSalt":"abcdefghijkl"}"#, [:])
        }
        if path.hasPrefix("/hub/navidrome/") { return library(hubLibrary, path: path, url: url) }
        return (404, "", [:])
    }

    private var account: String {
        let (state, user) = lock.withLock { (navidromeState, navidromeUser) }
        let navidrome = state == "ready" ? #"{"state":"ready","instance":"\#(Self.instance)","username":"\#(user)"}"#
            : #"{"state":"\#(state)","instance":"\#(Self.instance)"}"#
        return #"{"user":{"id":"u_5d1c0e9a2b7f4c38","username":"jordan","isAdmin":false,"mustChangePassword":false},"services":{"navidrome":\#(navidrome),"aurral":{"state":"not_set_up"},"audiomuse":{"state":"not_set_up"},"lidarr":{"state":"not_set_up"},"slskd":{"state":"not_set_up"},"listenbrainz":{"state":"not_set_up"}},"device":{"id":"d_0f3a9c1e7b2d4a60","name":"Apple TV","kind":"tv"}}"#
    }

    private func library(_ library: Library, path: String, url: URL) -> (Int, String, [String: String]) {
        let ok = #""status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true"#
        func song(_ s: (id: String, title: String, seconds: Int)) -> String {
            #"{"id":"\#(s.id)","title":"\#(s.title)","album":"First","albumId":"al1","artist":"Jordan","duration":\#(s.seconds),"suffix":"flac"}"#
        }
        if path.hasSuffix("/auth/login") {
            return (200, #"{"id":"nd-7","isAdmin":false,"name":"Jordan","username":"jordan","token":"jwt","subsonicToken":"t","subsonicSalt":"s"}"#, [:])
        }
        if path.hasPrefix("/api/") || path.contains("/hub/navidrome/api/") { return (200, "[]", [:]) }
        if path.hasSuffix("/getAlbumList2") {
            return (200, #"{"subsonic-response":{\#(ok),"albumList2":{"album":[{"id":"al1","name":"First","artist":"Jordan","songCount":\#(library.songs.count)}]}}}"#, [:])
        }
        if path.hasSuffix("/getAlbum") {
            return (200, #"{"subsonic-response":{\#(ok),"album":{"id":"al1","name":"First","artist":"Jordan","song":[\#(library.songs.map(song).joined(separator: ","))]}}}"#, [:])
        }
        if path.hasSuffix("/getSong") {
            if library.failSongs { return (503, "", [:]) }
            let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
            guard let found = library.songs.first(where: { $0.id == id }) else {
                return (200, #"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":70,"message":"Song not found"}}}"#, [:])
            }
            return (200, #"{"subsonic-response":{\#(ok),"song":\#(song(found))}}"#, [:])
        }
        if path.hasSuffix("/getMusicFolders") {
            let folders = library.folders.map { #"{"id":\#($0.0),"name":"\#($0.1)"}"# }.joined(separator: ",")
            return (200, #"{"subsonic-response":{\#(ok),"musicFolders":{"musicFolder":[\#(folders)]}}}"#, [:])
        }
        return (200, #"{"subsonic-response":{\#(ok)}}"#, [:])
    }
}

/// Polls `condition` on the main actor until it holds or `seconds` pass (no sleeps standing in for an answer).
@MainActor
func tvEventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@MainActor
func tvHubDefaults() -> UserDefaults {
    let name = "tv-hub-tests-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    d.set(true, forKey: TVModel.installedKey)   // not a fresh install: nothing is cleared at launch
    return d
}

func tvHubStore() -> TVSessionStore {
    let s = TVSessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tv.tests.\(UUID().uuidString)"))
    try? s.clear()
    try? s.clearHub()
    return s
}

let tvHubForm = TVHubForm(address: "https://music.example", username: "jordan", password: "test-password-not-real")

@MainActor
@Suite struct TVHubModeTests {
    /// A first sign-in (no direct sign-in on the TV): kept in the TV's Keychain, the library through the server with the
    /// device's bearer; a relaunch opens it again at once; direct mode's transport was untouched before.
    @Test func libraryThroughTheHub() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        let store = tvHubStore(), d = tvHubDefaults()
        let model = TVModel(store: store, transport: fake, defaults: d)
        #expect(model.hubTransport.credential == nil)
        #expect(try await model.connectHub(tvHubForm) == .signedIn)
        #expect(model.phase == .signedIn)
        #expect(model.hubMode?.username == "jordan")
        #expect(model.session?.endpoint.bases == [URL(string: "https://music.example/hub/navidrome")!])
        #expect(model.session?.credentials.password == TVFakeHub.libraryKey)
        #expect(store.loadHub()?.isSignedIn == true && store.load() == nil)
        #expect(model.hubTransport.credential?.token == TVFakeHub.deviceToken)
        #expect(Array(fake.hubCalls.prefix(2)) == ["GET /hub/api/info", "POST /hub/api/devices"])
        #expect(await tvEventually { fake.hubCalls.contains("GET /hub/navidrome/rest/getMusicFolders") })
        for r in fake.requests where r.url?.path.hasPrefix("/hub/navidrome") == true {
            #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer \(TVFakeHub.deviceToken)")
        }
        let stream = try #require(model.client?.streamURL(songId: "s1", maxBitRate: nil, format: nil))
        #expect(stream.host == "music.example" && !stream.absoluteString.contains(TVFakeHub.libraryKey))

        let relaunched = TVModel(store: store, transport: fake, defaults: d)
        #expect(relaunched.phase == .signedIn && relaunched.hubMode != nil)
        #expect(relaunched.session?.endpoint.bases == [URL(string: "https://music.example/hub/navidrome")!])
        #expect(await tvEventually { fake.hubCalls.filter { $0 == "GET /hub/api/me" }.count >= 1 })
    }

    /// The server signs the TV out: back to Welcome with §6's notice, the music stopped, the token and library key gone
    /// (the address and username kept for the form), and nothing more sent with the old token.
    @Test func signedOutReturnsToWelcome() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        let store = tvHubStore(), d = tvHubDefaults()
        let model = TVModel(store: store, transport: fake, defaults: d)
        _ = try await model.connectHub(tvHubForm)
        fake.revoke()
        _ = try? await model.transport.send(URLRequest(url: URL(string: "https://music.example/hub/navidrome/rest/ping")!))
        #expect(await tvEventually { model.phase == .signedOut })
        #expect(model.hubState.notice == "Your Magpie server signed this Apple TV out. Sign in again to carry on.")
        #expect(model.hubMode == nil && model.hubTransport.credential == nil && model.session == nil)
        let kept = try #require(store.loadHub())
        #expect(!kept.isSignedIn && kept.username == "jordan" && kept.base == TVFakeHub.base)
        #expect(model.hubState.prefill == TVHubPrefill(address: "https://music.example", username: "jordan"))
        // A relaunch stays on Welcome with the form filled in; nothing is sent.
        let before = fake.requests.count
        let relaunched = TVModel(store: store, transport: fake, defaults: d)
        #expect(relaunched.phase == .signedOut && relaunched.hubState.prefill?.username == "jordan")
        #expect(fake.requests.count == before)
        // The account answer saying so does the same.
        let fake2 = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        let model2 = TVModel(store: tvHubStore(), transport: fake2, defaults: tvHubDefaults())
        _ = try await model2.connectHub(tvHubForm)
        fake2.revoke()
        await model2.refreshHub()
        #expect(await tvEventually { model2.phase == .signedOut && model2.hubState.notice != nil })
    }

    /// Sign out in Magpie server mode is a full one: the device signed out at the server, its item forgotten, the
    /// Welcome screen without a notice.
    @Test func signOutIsFull() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        let store = tvHubStore()
        let model = TVModel(store: store, transport: fake, defaults: tvHubDefaults())
        _ = try await model.connectHub(tvHubForm)
        model.signOut()
        #expect(model.phase == .signedOut && model.hubMode == nil && model.hubState.notice == nil)
        #expect(store.loadHub() == nil && store.load() == nil)
        #expect(await tvEventually { fake.hubCalls.contains("DELETE /hub/api/devices/current") })
        let signOut = try #require(fake.requests.last { $0.url?.path == "/hub/api/devices/current" })
        #expect(signOut.value(forHTTPHeaderField: "Authorization") == "Bearer \(TVFakeHub.deviceToken)")
    }

    /// No library ready for this user on the server: the sign-in says to set it up there, the device is signed out
    /// again and nothing is kept.
    @Test func noLibrarySaysSetItUpThere() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        fake.setNavidrome(state: "needs_sign_in")
        let store = tvHubStore()
        let model = TVModel(store: store, transport: fake, defaults: tvHubDefaults())
        await #expect(throws: TVHubSignInError.libraryNotReady) { _ = try await model.connectHub(tvHubForm) }
        #expect(TVHubCopy.message(for: TVHubSignInError.libraryNotReady, address: "") == "Set this up on your Magpie server.")
        #expect(model.phase == .signedOut && store.loadHub() == nil && model.hubTransport.credential == nil)
        #expect(await tvEventually { fake.hubCalls.contains("DELETE /hub/api/devices/current") })
    }
}
