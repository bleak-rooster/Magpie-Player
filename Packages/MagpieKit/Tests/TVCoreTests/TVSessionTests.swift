import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
import Testing
@testable import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV's typed sign-in (PD18, plan §5.3; D458–D460). Everything runs against a
/// `MockTransport` or `StubAurralSubsonic`; nothing leaves the process.

/// A store that records what was saved (the TV app's is the Keychain).
final class MemorySessionStore: TVSessionStoring, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<TVSavedSession?>(initialState: nil)
    private let saves = OSAllocatedUnfairLock<Int>(initialState: 0)
    var saved: TVSavedSession? { lock.withLock { $0 } }
    var saveCount: Int { saves.withLock { $0 } }
    func save(_ session: TVSavedSession) throws {
        saves.withLock { $0 += 1 }
        lock.withLock { $0 = session }
    }
    func load() -> TVSavedSession? { saved }
    func clear() throws { lock.withLock { $0 = nil } }
}

private let pingBody = Data("""
    {"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true}}
    """.utf8)
private let loginBody = Data("""
    {"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"fakesalt","subsonicToken":"00000000000000000000000000000000",\
    "token":"eyJfake.eyJfake.fake-signature","username":"jordan"}
    """.utf8)

/// The rules the TV app wires from the phone's `ServerAddress` and `PlainHTTPConsent`, reduced for the package:
/// a plain-http address whose host isn't `nas.local`, `127.0.0.1` or `100.64.x.x` is public. R32T01 fix round 1 (M1):
/// consent is per secret, as on the phone: the Aurral library needs the Aurral password's consent too.
private func rules(granted: Set<String> = [], aurralGranted: Set<String> = []) -> TVAddressRules {
    TVAddressRules(
        check: { text in
            let t = text.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return .invalid }
            if t.contains("@") { return .containsCredentials }
            guard let url = URL(string: t.contains("://") ? t : "https://" + t), url.host != nil else { return .invalid }
            return .url(url)
        },
        needsConsent: { url, source in
            guard url.scheme == "http", let host = url.host else { return false }
            let isPrivate = host == "nas.local" || host == "127.0.0.1" || host.hasPrefix("100.64.")
            let allowed = granted.contains(host) && (source == .navidrome || aurralGranted.contains(host))
            return !isPrivate && !allowed
        })
}

private func navidrome(_ transport: MockTransport, ok: Bool = true) {
    transport.stub(pathSuffix: "/rest/ping", body: pingBody)
    transport.stub(method: "POST", pathSuffix: "/auth/login", status: ok ? 200 : 401,
                   body: ok ? loginBody : Data(#"{"error":"Invalid username or password"}"#.utf8))
}

@Suite struct TVSessionTests {
    /// The sign-in is kept only once the server took it: a refused password saves nothing; a good one saves the
    /// address, the username and the password together, once.
    @Test func savedOnlyAfterProbe() async throws {
        let refused = MockTransport(), store = MemorySessionStore()
        navidrome(refused, ok: false)
        let failing = TVSignIn(transport: refused, store: store, rules: rules())
        await #expect(throws: NavidromeError.badCredentials) {
            _ = try await failing.signIn(TVSignInForm(source: .navidrome, address: "https://music.example",
                                                      username: "jordan", password: "wrong"))
        }
        #expect(store.saved == nil)
        #expect(store.saveCount == 0)

        let good = MockTransport()
        navidrome(good)
        let signIn = TVSignIn(transport: good, store: store, rules: rules())
        let result = try await signIn.signIn(TVSignInForm(source: .navidrome, address: "https://music.example",
                                                          username: "jordan", password: "test-password-not-real"))
        let saved = try #require(store.saved)
        #expect(store.saveCount == 1)
        #expect(saved.source == .navidrome)
        #expect(saved.endpoint.bases == [URL(string: "https://music.example")!])
        #expect(saved.credentials.username == "jordan")
        #expect(saved.credentials.password == "test-password-not-real")
        #expect(result.client.flavour == .navidrome)
        // Probed (ping) before the password was sent (login).
        let paths = good.requests.compactMap { $0.url?.path }
        #expect(paths.first?.hasSuffix("/rest/ping") == true)
        #expect(paths.contains { $0.hasSuffix("/auth/login") })
    }

    /// A plain-http address on the open internet asks first: nothing is sent and nothing saved until the owner
    /// says yes; after "Send Anyway" the same sign-in goes through. A home address never asks.
    @Test func plainHTTPPublicAddressAsksConsentFirst() async throws {
        let transport = MockTransport(), store = MemorySessionStore()
        navidrome(transport)
        let form = TVSignInForm(source: .navidrome, address: "http://music.example:4533", username: "jordan",
                                password: "test-password-not-real")
        await #expect(throws: TVSignInError.consentRequired([URL(string: "http://music.example:4533")!])) {
            _ = try await TVSignIn(transport: transport, store: store, rules: rules()).signIn(form)
        }
        #expect(transport.requests.isEmpty)
        #expect(store.saved == nil)

        _ = try await TVSignIn(transport: transport, store: store, rules: rules(granted: ["music.example"])).signIn(form)
        #expect(store.saved?.endpoint.bases == [URL(string: "http://music.example:4533")!])

        let home = MockTransport(), homeStore = MemorySessionStore()
        navidrome(home)
        _ = try await TVSignIn(transport: home, store: homeStore, rules: rules()).signIn(
            TVSignInForm(source: .navidrome, address: "http://nas.local:4533", username: "jordan", password: "test-password-not-real"))
        #expect(homeStore.saved != nil)
    }

    /// R32T01 fix round 1 (M1): the sign-in asks the rules about its own source, so a yes given for Navidrome on an
    /// address doesn't let the Aurral library's sign-in to that address skip the question (consent is per secret).
    @Test func aurralSignInAsksForItsOwnConsent() async throws {
        let transport = MockTransport(), store = MemorySessionStore()
        navidrome(transport)
        let url = URL(string: "http://music.example:4533")!
        let navidromeOnly = rules(granted: ["music.example"])
        await #expect(throws: TVSignInError.consentRequired([url])) {
            _ = try await TVSignIn(transport: transport, store: store, rules: navidromeOnly).signIn(
                TVSignInForm(source: .aurral, address: url.absoluteString, username: "jordan", password: "test-password-not-real"))
        }
        #expect(transport.requests.isEmpty)
        #expect(store.saved == nil)
        _ = try await TVSignIn(transport: transport, store: store, rules: navidromeOnly).signIn(
            TVSignInForm(source: .navidrome, address: url.absoluteString, username: "jordan", password: "test-password-not-real"))
        #expect(store.saved?.source == .navidrome)
    }

    /// Aurral library: the round-29 flavour (D369, D370): token-authenticated `/rest` GETs, never `auth/login`, never
    /// the password in a URL; saved as Aurral with the Aurral sign-in.
    @Test func aurralLibrarySignIn() async throws {
        let stub = StubAurralSubsonic(), store = MemorySessionStore()
        let signIn = TVSignIn(transport: stub, store: store, rules: rules())
        let result = try await signIn.signIn(TVSignInForm(source: .aurral, address: stub.base.absoluteString,
                                                          username: StubAurralSubsonic.defaultUsername,
                                                          password: StubAurralSubsonic.defaultPassword))
        #expect(result.client.flavour.isAurral)
        let saved = try #require(store.saved)
        #expect(saved.source == .aurral)
        #expect(saved.credentials.username == StubAurralSubsonic.defaultUsername)
        #expect(!stub.requests.contains { $0.url?.path.hasSuffix("/auth/login") == true })
        #expect(!stub.requests.contains { ($0.url?.query ?? "").contains(StubAurralSubsonic.defaultPassword) })
        #expect(stub.methods.contains("ping"))

        // A wrong Aurral password saves nothing.
        let wrongStore = MemorySessionStore()
        await #expect(throws: NavidromeError.badCredentials) {
            _ = try await TVSignIn(transport: stub, store: wrongStore, rules: rules()).signIn(
                TVSignInForm(source: .aurral, address: stub.base.absoluteString, username: StubAurralSubsonic.defaultUsername,
                             password: "wrong"))
        }
        #expect(wrongStore.saved == nil)
    }

    /// The form's own checks, before anything is sent: no address, not an address, credentials in the address,
    /// an empty username or password.
    @Test func formIsCheckedBeforeAnythingIsSent() async throws {
        let transport = MockTransport(), store = MemorySessionStore()
        let signIn = TVSignIn(transport: transport, store: store, rules: rules())
        func attempt(_ address: String, _ user: String = "jordan", _ password: String = "pw") async -> Error? {
            do { _ = try await signIn.signIn(TVSignInForm(source: .navidrome, address: address, username: user, password: password)) }
            catch { return error }
            return nil
        }
        #expect(await attempt("") as? TVSignInError == .noAddress)
        #expect(await attempt("jordan:pw@music.example") as? TVSignInError == .credentialsInAddress)
        #expect(await attempt("https://music.example", "") as? TVSignInError == .missingCredentials)
        #expect(await attempt("https://music.example", "jordan", "") as? TVSignInError == .missingCredentials)
        #expect(transport.requests.isEmpty)
        #expect(store.saved == nil)
    }

    /// The words are the phone's (ConnectErrorCopy, verbatim) and the Aurral line is round 29's.
    @Test func copyIsThePhones() {
        #expect(TVSignInCopy.message(for: NavidromeError.badCredentials, source: .navidrome) == "That username or password didn't work.")
        #expect(TVSignInCopy.plainHTTPTitle == "This address isn't encrypted.")
        #expect(TVSignInCopy.plainHTTPMessage == "Your password will be sent in the clear. Use an https:// address when you can.")
        #expect(TVSignInCopy.plainHTTPConfirm == "Send Anyway")
        #expect(TVSignInCopy.message(for: TVSignInError.noAddress, source: .navidrome) == "Add the address of your music server.")
        #expect(TVSignInCopy.message(for: NavidromeError.unexpectedData, source: .aurral) == LibraryFlavour.olderAurral)
        #expect(TVSignInCopy.message(for: NavidromeError.noReachableServer, source: .navidrome)
                == "Couldn't reach your music server. Check the address and that the server is running.")
    }
}
