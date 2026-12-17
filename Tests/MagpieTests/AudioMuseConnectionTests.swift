import AudioMuseKit
import Foundation
import MagpieCore
import MagpieTestSupport
import os
import Testing
@testable import Magpie

/// Round 41 A2 (owner, 2026-12-16; D605–D607): the AudioMuse-AI connection. The address is checked before any password
/// is sent; the connection is saved only after the test; the password is in the Keychain item and nowhere else. A fake
/// AudioMuse-AI only (`StubAudioMuse`).
@MainActor
@Suite(.serialized) struct AudioMuseConnectionTests {
    let stub = StubAudioMuse()
    let store = InMemoryAudioMuseStore()
    let defaults = UserDefaults(suiteName: "AudioMuseConnectionTests.\(UUID().uuidString)")!
    static let base = URL(string: "https://music.example/muse")!

    func makeModel(stub: StubAudioMuse? = nil, songs: [String] = ["s1", "s2", "s3"]) -> AppModel {
        makeModel(stub: stub, library: songs.map(Self.song))
    }

    func makeModel(stub: StubAudioMuse? = nil, library: @autoclosure @escaping @Sendable () -> [Song]) -> AppModel {
        let model = AppModel(store: SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)")),
                             lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(), matchIndexDirectory: nil,
                             dataDirectory: nil, gateDefaultsSuite: "magpie-tests-gate-\(UUID().uuidString)",
                             transport: stub ?? self.stub, probeTransport: stub ?? self.stub, engine: FakeEngine(),
                             defaults: defaults, systemNowPlaying: false, notifications: false)
        model.audioMuseState.store = store
        model.audioMuseState.testSongs = { library() }
        model.readAudioMuseConnection()
        return model
    }

    nonisolated static func song(_ id: String) -> Song { Song(id: id, title: "Song " + id, artist: "Artist", album: "Album", duration: 180) }

    @Test func savedOnlyAfterTheTest() async throws {
        stub.setSimilar(["s9"], to: "s1")
        let model = makeModel()
        #expect(model.audioMuse == nil && store.load() == nil)
        // A wrong password: said, and nothing saved.
        await #expect(throws: AudioMuseError.needsSignIn) {
            try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "wrong")
        }
        #expect(store.load() == nil && model.audioMuse == nil)
        // Another thing at the address: it never gets the password.
        let other = StubAudioMuse()
        other.override { _ in (status: 404, body: Data("{}".utf8), headers: ["Content-Type": "application/json"]) }
        let model2 = makeModel(stub: other)
        await #expect(throws: AudioMuseError.notAudioMuse) {
            try await model2.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        }
        #expect(!other.calls.contains("POST auth") && store.load() == nil)
        // The right one: saved, and the probe came before the sign-in.
        let finding = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        #expect(finding == .listening)
        #expect(store.load() == AudioMuseConnection(base: Self.base, username: "jordan", password: "test-key"))
        #expect(model.audioMuse != nil)
        #expect(stub.calls.first?.hasPrefix("GET api/similar_tracks") == true)
        #expect(stub.calls.contains("POST auth"))
    }

    @Test func threeFindingsAllSave() async throws {
        // 404 for every song tried (up to three).
        let model = makeModel(songs: ["a", "b", "c", "d"])
        #expect(try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key") == .unknownSongs)
        #expect(store.load() != nil)
        #expect(stub.calls.filter { $0.hasPrefix("GET api/similar_tracks?item_id") }.count == 3, "three songs at most")
        #expect(stub.requests.allSatisfy { !($0.url?.query() ?? "").contains("n=2") })
        // 503: it hasn't listened yet.
        let busy = StubAudioMuse()
        busy.setStatus(503)
        let model2 = makeModel(stub: busy)
        #expect(try await model2.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key") == .notListenedYet)
        #expect(model2.audioMuseState.finding == .notListenedYet)
        // Any 200 wins, an empty answer included.
        let known = StubAudioMuse()
        known.setSimilar([], to: "b")
        let model3 = makeModel(stub: known, songs: ["a", "b"])
        #expect(try await model3.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key") == .listening)
    }

    @Test func noSignInIsAValidAnswer() async throws {
        let open = StubAudioMuse(username: nil)
        open.setSimilar(["x"], to: "s1")
        let model = makeModel(stub: open)
        _ = try await model.connectAudioMuse(base: Self.base, username: "", password: "")
        #expect(store.load()?.username == "" && !open.calls.contains("POST auth"))
        #expect(!model.audioMuseNeedsSignIn)
    }

    @Test func plainHttpPublicAsksFirst() async throws {
        let model = makeModel()
        let open = URL(string: "http://music.example.com:8000")!
        await #expect(throws: PlainHTTPConsentRequired.self) {
            try await model.connectAudioMuse(base: open, username: "jordan", password: "test-key")
        }
        #expect(stub.requests.isEmpty, "nothing was sent")
        #expect(model.audioMuse == nil && store.load() == nil)
        model.allowPlainHTTP([open])
        _ = try await model.connectAudioMuse(base: open, username: "jordan", password: "test-key")
        #expect(model.audioMuse != nil)
    }

    @Test func aRefusedPasswordIsForgottenAndSaysSignInAgain() async throws {
        stub.setSimilar(["x"], to: "s1")
        let model = makeModel()
        try store.save(AudioMuseConnection(base: Self.base, username: "jordan", password: "changed-since"))
        model.readAudioMuseConnection()
        let client = try #require(model.audioMuse)
        await #expect(throws: AudioMuseError.needsSignIn) { _ = try await client.similar(SimilarRequest(id: "s1", n: 1)) }
        for _ in 0..<200 where store.load()?.password != "" { try await Task.sleep(for: .milliseconds(10)) }   // the hop to the main actor
        #expect(store.load() == AudioMuseConnection(base: Self.base, username: "jordan", password: ""))
        #expect(model.audioMuseNeedsSignIn && !model.audioMuseReady)
        #expect(AudioMuseCopy.rowSummary(model) == SettingsSummary("Sign in again", symbol: "key"))
    }

    /// A refusal from a replaced client must not delete the password saved since.
    @Test func aStaleRefusalKeepsTheNewPassword() async throws {
        stub.setSimilar(["x"], to: "s1")
        let model = makeModel()
        try store.save(AudioMuseConnection(base: Self.base, username: "jordan", password: "old-pw"))
        model.readAudioMuseConnection()
        let old = try #require(model.audioMuse)
        // The owner saves a new, working password while the old client is still in use.
        _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        await #expect(throws: AudioMuseError.needsSignIn) { _ = try await old.similar(SimilarRequest(id: "s1", n: 1)) }
        for _ in 0..<20 { await Task.yield(); try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.load()?.password == "test-key" && !model.audioMuseNeedsSignIn)
    }

    @Test func readsReportWhatTheyLearned() async throws {
        stub.setSimilar(["x"], to: "s1")
        let model = makeModel()
        model.noteAudioMuse(.failure(.notReady), for: model.audioMuseConnection)
        #expect(model.audioMuseState.finding == .listening, "nothing connected: nothing kept")
        _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        model.noteAudioMuse(.failure(.notReady), for: model.audioMuseConnection)
        #expect(model.audioMuseState.finding == .notListenedYet)
        model.noteAudioMuse(.failure(.network), for: model.audioMuseConnection)
        #expect(model.audioMuseState.finding == .notListenedYet, "another failure says nothing")
        model.noteAudioMuse(.success(()), for: model.audioMuseConnection)
        #expect(model.audioMuseState.finding == .listening)
        // An outcome from a replaced connection is ignored (M4).
        let old = model.audioMuseConnection
        _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        model.noteAudioMuse(.failure(.notReady), for: AudioMuseConnection(base: Self.base, username: "jordan", password: "other"))
        #expect(model.audioMuseState.finding == .listening)
        model.disconnectAudioMuse()
        model.noteAudioMuse(.failure(.notReady), for: old)
        #expect(model.audioMuseState.finding == .listening)
    }

    /// M1: Disconnect (or a sign-out) while the test runs: nothing is saved afterwards, and nothing is said.
    @Test func disconnectDuringTheTestSavesNothing() async throws {
        stub.setSimilar(["x"], to: "s1")
        let model = makeModel()
        let once = OSAllocatedUnfairLock(initialState: false)
        stub.override { request in
            guard request.url?.query()?.contains("item_id") == true,
                  once.withLock({ let first = !$0; $0 = true; return first }) else { return nil }
            await MainActor.run { model.disconnectAudioMuse() }
            return nil
        }
        await #expect(throws: CancellationError.self) {
            _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        }
        #expect(store.load() == nil && model.audioMuse == nil)
    }

    /// I2 (a): the library failing is not AudioMuse-AI's fault: connected, songs untried.
    @Test func aFailingLibraryStillConnects() async throws {
        let model = makeModel()
        model.audioMuseState.testSongs = { throw URLError(.cannotConnectToHost) }
        #expect(try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key") == .listening)
        #expect(store.load() != nil)
        #expect(!stub.calls.contains { $0.contains("item_id") })
    }

    /// I2 (b): finds and Aurral copies are never asked about; none left means untried.
    @Test func findsAndAurralCopiesAreLeftOut() async throws {
        let model = makeModel(library: ["a1", "a2", "s3", "s4", "s5", "s6"].map(Self.song))
        model.discover.aurralSongIds = ["a1", "a2"]
        _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        let asked = stub.calls.filter { $0.contains("item_id") }
        #expect(asked.count == 3 && !asked.joined().contains("a1") && !asked.joined().contains("a2") && !asked.joined().contains("s6"))
        let none = makeModel(library: ["a1"].map(Self.song))
        none.discover.aurralSongIds = ["a1"]
        let before = stub.calls.count
        #expect(try await none.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key") == .listening)
        #expect(!stub.calls.dropFirst(before).contains { $0.contains("item_id") })
        let songs = ["f1", "s2", "f3", "s4", "s5", "s6"].map(Self.song)
        #expect(AudioMuseTestSongs.pick(songs, isFind: { $0.id.hasPrefix("f") }, isAurralCopy: { _ in false }) == ["s2", "s4", "s5"])
        #expect(AudioMuseTestSongs.asked >= 6)
    }

    /// M3: a second press while one runs is ignored.
    @Test func aSecondPressIsIgnored() async throws {
        let slow = StubAudioMuse()
        slow.override { _ in try await Task.sleep(for: .milliseconds(150)); return nil }
        let model = makeModel(stub: slow)
        let first = Task { try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key") }
        for _ in 0..<500 where slow.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        await #expect(throws: CancellationError.self) {
            _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        }
        _ = try await first.value
        #expect(slow.signIns == 1)
    }

    @Test func aCancelledTestSavesNothingAndIsNotAFailure() async throws {
        let slow = StubAudioMuse()
        slow.override { _ in try await Task.sleep(for: .seconds(30)); return nil }
        let model = makeModel(stub: slow)
        let task = Task { try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key") }
        for _ in 0..<500 where slow.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(store.load() == nil && model.audioMuse == nil)
    }

    @Test func signOutForgetsIt() async throws {
        let model = makeModel()
        _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        model.signOut()
        #expect(store.load() == nil && model.audioMuse == nil && model.audioMuseState.connection == nil)
        _ = try await model.connectAudioMuse(base: Self.base, username: "jordan", password: "test-key")
        model.disconnectAudioMuse()
        #expect(store.load() == nil && model.audioMuse == nil)
    }

    @Test func movesWithSharedSignIns() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        let saved = AudioMuseConnection(base: URL(string: "http://nas.local:8000")!, username: "jordan", password: "test-key-audiomuse")
        try phone.audioMuse.save(saved)
        #expect(cloud.accounts == ["audiomuse.connection"], "shared, not kept on the phone")
        #expect(phone.localSignIns.isEmpty)
        let model = pad.makeModel()
        model.adoptSharedSignIns()
        #expect(model.audioMuseState.connection == saved && pad.audioMuse.load() == saved)
        #expect(SignInSharing.signInKeys.contains("audiomuse.connection"))
        // A damaged shared item is not a connection.
        #expect(!SignInSharing.isValid("audiomuse.connection", Data("nonsense".utf8)))
    }

    /// Security review I1: this device's old password is refused after another device saved a new one, or removed it.
    @Test func aRefusalHereLeavesAnotherDevicesSignInAlone() throws {
        let cloud = InMemoryKeychain.Cloud()
        let phone = SharingDevice(cloud: cloud, sharing: true), pad = SharingDevice(cloud: cloud, sharing: true)
        defer { phone.clean(); pad.clean() }
        let old = AudioMuseConnection(base: URL(string: "http://nas.local:8000")!, username: "jordan", password: "test-key-old")
        var new = old
        new.password = "test-key-new"
        try phone.audioMuse.save(old)
        let model = phone.makeModel()
        model.readAudioMuseConnection()
        #expect(model.audioMuseConnection == old)
        try pad.audioMuse.save(new)
        model.audioMuseRefused(old)
        #expect(pad.audioMuse.load() == new, "the other device's new password stays")
        #expect(model.audioMuseConnection == new && !model.audioMuseNeedsSignIn, "and is used here")
        pad.audioMuse.clear()
        model.audioMuseRefused(new)
        #expect(pad.audioMuse.load() == nil && phone.audioMuse.load() == nil, "removed elsewhere: never put back")
        #expect(model.audioMuseNeedsSignIn)
    }

    @Test func descriptionHidesThePassword() throws {
        let connection = AudioMuseConnection(base: URL(string: "https://jordan:hunter2@music.example/muse")!, username: "jordan",
                                             password: "hunter2-pw")
        for text in [String(describing: connection), String(reflecting: connection), "\(connection)",
                     String(describing: Mirror(reflecting: connection).children.map { "\($0.value)" })] {
            #expect(!text.contains("hunter2") && !text.contains("jordan:"), "no password in \(text)")
        }
        let client = AudioMuseClient(base: Self.base, username: "jordan", password: "hunter2-pw", transport: stub)
        #expect(!String(describing: client).contains("hunter2") && !String(reflecting: client).contains("hunter2"))
    }

    @Test func readyNeedsEverything() {
        #expect(AudioMuseAccess.ready(connected: true, online: true, navidromeLibrary: true, needsSignIn: false))
        #expect(!AudioMuseAccess.ready(connected: false, online: true, navidromeLibrary: true, needsSignIn: false))
        #expect(!AudioMuseAccess.ready(connected: true, online: false, navidromeLibrary: true, needsSignIn: false))
        #expect(!AudioMuseAccess.ready(connected: true, online: true, navidromeLibrary: false, needsSignIn: false))
        #expect(!AudioMuseAccess.ready(connected: true, online: true, navidromeLibrary: true, needsSignIn: true))
        #expect(!makeModel().audioMuseReady, "not connected, not signed in to a library")
    }
}
