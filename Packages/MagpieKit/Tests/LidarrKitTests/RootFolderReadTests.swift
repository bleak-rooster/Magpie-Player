import Foundation
import Testing
import MagpieCore
import MagpieTestSupport
@testable import LidarrKit

/// Round 35 L2 (owner, 2026-12-11: "after having loaded the settings from the iphone, it says that there is no root
/// folder in Lidarr for where New music goes to"): the audit read `/rootfolder` with `try?`, so a Lidarr that answered
/// `/system/status` but whose folders couldn't be read looked exactly like a Lidarr with no root folder. The audit now
/// says what failed (D556), and the decoder takes the shape of a current Lidarr (develop 3.2.x) and its variants.
@Suite struct RootFolderReadTests {
    /// The audit's endpoints from fixtures, with `/rootfolder` answered by `rootfolder` (stubbed first: first match wins).
    func transport(rootfolder: @escaping @Sendable (URLRequest) throws -> MockTransport.Response) -> MockTransport {
        let t = MockTransport()
        t.stub(pathSuffix: "/rootfolder", handler: rootfolder)
        t.stub(pathSuffix: "/system/status", body: Fixtures.data("system-status"))
        t.stub(pathSuffix: "/health", body: Fixtures.data("health"))
        t.stub(pathSuffix: "/qualityprofile", body: Fixtures.data("qualityprofile"))
        t.stub(pathSuffix: "/metadataprofile", body: Fixtures.data("metadataprofile"))
        t.stub(pathSuffix: "/system/plugins", body: Fixtures.data("system-plugins"))
        t.stub(pathSuffix: "/config/mediamanagement", body: Fixtures.data("config-mediamanagement"))
        return t
    }

    func audit(_ status: Int, _ body: String) async -> LidarrAudit {
        let (client, _) = makeClient(transport { _ in MockTransport.Response(status: status, body: json(body)) })
        return await LidarrAudit.run(client)
    }

    @Test func readFoldersHaveNoFailure() async {
        let audit = await LidarrAudit.run(makeClient(auditTransport()).0)
        #expect(audit.reachable && audit.roots.count == 2)
        #expect(audit.rootsFailure == nil)
    }

    /// A Lidarr that answers with an empty list really has no root folder: that, and only that, is "none".
    @Test func anEmptyListIsNoFailure() async {
        let audit = await audit(200, "[]")
        #expect(audit.reachable && audit.roots.isEmpty)
        #expect(audit.rootsFailure == nil)
    }

    @Test func aServerErrorSaysSo() async {
        let audit = await audit(500, #"{"message":"boom"}"#)
        #expect(audit.reachable, "the status read answered")
        #expect(audit.roots.isEmpty)
        #expect(audit.rootsFailure == .http(status: 500))
    }

    @Test func aRefusedKeySaysSo() async {
        #expect(await audit(401, "").rootsFailure == .keyRejected)
        #expect(await audit(403, "").rootsFailure == .keyRejected)
    }

    @Test func anAnswerThatIsNotAListIsUnreadable() async {
        #expect(await audit(200, "<html>Sign in</html>").rootsFailure == .unreadable)
        #expect(await audit(200, #"{"page":1,"records":[]}"#).rootsFailure == .unreadable)
    }

    /// Items none of which decode (no id, no path) are not "no root folder": the answer couldn't be read.
    @Test func itemsNoneOfWhichDecodeAreUnreadable() async {
        #expect(await audit(200, #"[{"id":"one","path":"/music"},{"name":"x"}]"#).rootsFailure == .unreadable)
        #expect(await audit(200, #"[{"id":1,"path":""}]"#).rootsFailure == .unreadable)
    }

    /// Fix round 1 (M1): some items unreadable: what was read is kept, and the list is marked partial (never "read").
    @Test func aPartlyReadListIsPartial() async {
        let audit = await audit(200, #"[{"id":"x","path":"/music/odd"},{"id":1,"path":"/music/library"},{"id":2,"path":""}]"#)
        #expect(audit.roots.map(\.path) == ["/music/library"])
        #expect(audit.rootsFailure == .partial(read: 1, listed: 3))
    }

    @Test func aTimeoutIsNotAnswering() async {
        let (client, _) = makeClient(transport { _ in throw URLError(.timedOut) })
        let audit = await LidarrAudit.run(client)
        #expect(audit.reachable)
        #expect(audit.rootsFailure == .notAnswering)
    }

    /// The root folder list of a current Lidarr (develop 3.2.x), with the fields a build may add or leave out
    /// (`accessible`, `freeSpace`, `totalSpace`, `unmappedFolders`, `isCalibreLibrary`, `name`), decodes whole.
    @Test func currentLidarrShapeAndVariantsDecode() async throws {
        let body = #"""
        [{"name":"Music Library","path":"/music/library","defaultMetadataProfileId":1,"defaultQualityProfileId":2,
          "defaultMonitorOption":"all","defaultNewItemMonitorOption":"all","defaultTags":[],"isCalibreLibrary":false,
          "accessible":true,"freeSpace":109363200000,"totalSpace":994610155520,
          "unmappedFolders":[{"name":"Loose","path":"/music/library/Loose","relativePath":"Loose"}],"id":1},
         {"path":"/music/finds/","id":2},
         {"name":"Big","path":"/music/big","accessible":false,"freeSpace":1e300,"totalSpace":null,"id":3}]
        """#
        let (client, _) = makeClient(transport { _ in MockTransport.Response(status: 200, body: json(body)) })
        let roots = try await client.rootFolders()
        #expect(roots.map(\.path) == ["/music/library", "/music/finds/", "/music/big"])
        #expect(roots[1].accessible == nil && roots[1].freeSpace == nil)
        #expect(roots[2].accessible == false && roots[2].freeSpace == nil)
        // One undecodable item among good ones is skipped, as before; the rest are read.
        let mixed = #"[{"id":"x","path":"/bad"},{"id":4,"path":"/music/library"}]"#
        let (lossy, _) = makeClient(transport { _ in MockTransport.Response(status: 200, body: json(mixed)) })
        #expect(try await lossy.rootFolders().map(\.path) == ["/music/library"])
    }

    @Test func aLargeListDecodes() async throws {
        let items = (1...600).map { #"{"id":\#($0),"path":"/music/root\#($0)","accessible":true,"unmappedFolders":[]}"# }
        let body = "[" + items.joined(separator: ",") + "]"
        let (client, _) = makeClient(transport { _ in MockTransport.Response(status: 200, body: json(body)) })
        let audit = await LidarrAudit.run(client)
        #expect(audit.roots.count == 600)
        #expect(audit.rootsFailure == nil)
    }

    /// Every form of the address the owner may type reads the folders from the same place as the status.
    @Test(arguments: [
        ("http://nas.local:8686", "/api/v1/rootfolder"),
        ("http://nas.local:8686/", "/api/v1/rootfolder"),
        ("https://music.example/lidarr", "/lidarr/api/v1/rootfolder"),
        ("https://music.example/lidarr/", "/lidarr/api/v1/rootfolder"),
    ])
    func everyAddressFormReadsTheFolders(base: String, path: String) async throws {
        let t = auditTransport()
        let client = LidarrClient(base: try #require(URL(string: base)), apiKey: testKey, transport: t)
        let audit = await LidarrAudit.run(client)
        #expect(audit.roots.count == 2)
        #expect(t.requests.contains { $0.url?.path == path })
    }
}
