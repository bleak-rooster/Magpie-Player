import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import AurralKit

/// Round 29 A (owner, 2026-11-23): Aurral 3 is read on its own app contract (D352). Shapes from Aurral 3.0.1's
/// `config/apiContract.ts` (`version: 2`, the v1 capabilities implied, `features` only what came after),
/// `routes/health.ts` (no `downloadSources`) and `routes/auth.ts` (a login 403 is a suspended or disabled account).
@Suite struct Aurral3ContractTests {
    static let features3 = ["libraryStatusFilter", "pairing"]

    static func bootstrap3(version: String = "3.0.1", api: Int = 2) -> Data {
        let body: [String: Any] = [
            "status": "ok", "authRequired": true, "onboardingRequired": false, "appVersion": version,
            "api": ["version": api, "features": features3],
            "user": ["id": 2, "username": "sam", "role": "user",
                     "permissions": ["accessPlaylists": true, "addArtist": true, "addAlbum": true]],
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    /// Contract 2 on Aurral 3.x: every v1 capability is implied, whatever `features` lists.
    @Test func contract2_turnsOnTheV1Capabilities() throws {
        let b = try AurralBootstrap.decode(Self.bootstrap3())
        let c = b.capabilities
        #expect(c.contract == .v2_3x)
        #expect(c.recommendations && c.trending && c.editorialPlaylists && c.editorialLinks && c.artistPreview)
        #expect(c.search && c.releaseGroupTracks && c.discoverFeedback && c.flowDownload && c.trackResearch)
        #expect(c.playlistJobsById && c.manage && c.anyDiscover)
        #expect(b.user?.canAddFlow == true, "accessPlaylists")
        #expect(c.canManage(as: b.user))
        #expect(AurralCapabilities(appVersion: "v3.2.0", apiVersion: 2, features: []).contract == .v2_3x)
    }

    /// Contract 3 or later, or contract 2 on an Aurral before 3.0, is nothing Magpie checked: `.none`.
    @Test func contract3_isNone() throws {
        #expect(try AurralBootstrap.decode(Self.bootstrap3(api: 3)).capabilities == .none)
        #expect(AurralCapabilities(appVersion: "4.0.0", apiVersion: 7, features: Set(Self.features3)) == .none)
        #expect(AurralCapabilities(appVersion: "2.13.0", apiVersion: 2, features: []) == .none)
        #expect(AurralCapabilities(appVersion: nil, apiVersion: 2, features: []) == .none)
        #expect(AurralCapabilities.none.contract == .none)
    }

    /// 2.13 (contract 1) is read exactly as before, and says so.
    @Test func v213_unchanged() throws {
        let b = try AurralBootstrap.decode(CapabilitiesTests.bootstrap213())
        #expect(b.capabilities.contract == .v1_213)
        #expect(b.capabilities.trending && b.capabilities.flowDownload)
        #expect(b.hasDownloader == true)
        let noFlows = AurralCapabilities(appVersion: "2.13.0", apiVersion: 1, features: ["discover"])
        #expect(noFlows.contract == .v1_213 && !noFlows.manage && noFlows.recommendations)
        #expect(AurralCapabilities(appVersion: "2.12.0", apiVersion: 1, features: Set(CapabilitiesTests.features213)).contract == .none)
    }

    /// Aurral 3 sends no `downloadSources`, and even if one did Magpie doesn't read it on contract 2: unknown.
    @Test func bootstrap_v3NoDownloadSourcesIsNil() throws {
        let b = try AurralBootstrap.decode(Self.bootstrap3())
        #expect(b.downloadSources == nil && b.hasDownloader == nil)
        var withSources = try #require(try JSONSerialization.jsonObject(with: Self.bootstrap3()) as? [String: Any])
        withSources["downloadSources"] = ["slskd": ["id": "slskd", "enabled": true, "configured": true]]
        let odd = try AurralBootstrap.decode(JSONSerialization.data(withJSONObject: withSources))
        #expect(odd.hasDownloader == nil)
    }

    /// The stub's Aurral 3 mode answers contract 2's bootstrap, and the client learns the contract from it.
    @Test func stubV3BootstrapTeachesTheClient() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let session = AurralSession(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword,
                                    login: AurralLogin(token: stub.issueToken(), expiresAt: nil, user: StubAurral.defaultUser))
        let client = AurralClient(base: stub.base, session: session, transport: stub)
        #expect(await session.contract == .none, "nothing read yet")
        let b = try await client.bootstrap()
        #expect(b.apiVersion == 2 && b.capabilities.contract == .v2_3x && b.downloadSources == nil)
        #expect(await session.contract == .v2_3x)
    }

    /// S14 L1 (D117) unchanged on Aurral 3: a login 403 (now "suspended or disabled") is not a wrong password, so the
    /// saved password is kept and the session backs off.
    @Test func login403_v3KeepsPassword() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        stub.setLoginStatus(403)
        await #expect(throws: AurralError.http(status: 403)) {
            _ = try await AurralClient.signIn(base: stub.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword, transport: stub)
        }
        let refused = Aurral3CallCounter()
        let session = AurralSession(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword, login: nil,
                                    onRefused: { refused.bump() })
        let client = AurralClient(base: stub.base, session: session, transport: stub)
        await #expect(throws: AurralError.http(status: 403)) { _ = try await client.status() }
        #expect(refused.count == 0, "the saved password is kept")
        #expect(await session.needsSignIn == false)
    }
}

/// A counter a `@Sendable` closure can bump.
final class Aurral3CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bump() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}
