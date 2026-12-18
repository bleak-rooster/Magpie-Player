import Foundation
import HubKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import TVCore

/// Round 43 I4 (owner, 2026-12-18; owner answer 7, D-P24; D678): the Apple TV's "same library" proof before its
/// per-account keys are carried to a Magpie server: the server's upstream username equals the direct one (any case) and
/// the same library source, and every song sampled from the TV's recently played (read through its direct sign-in)
/// reads back through the Magpie server with the same title, album and length; with nothing to sample, the server's
/// libraries equal the ones the TV kept. A mismatch is "not the same"; a read that fails is "couldn't check". Against
/// `MockTransport` libraries and `StubHub`; nothing leaves the process.

/// A Navidrome whose recently played album `al1` holds `songs` (id, title, seconds); `getSong` answers each, 70 for others.
func tvLibrary(songs: [(String, String, Int)], folders: String = #"[{"id":1,"name":"Music"}]"#,
               failSongs: Bool = false, recentFails: Bool = false) -> MockTransport {
    let t = tvUpstreamNavidrome(folders: folders)
    @Sendable func song(_ s: (String, String, Int)) -> String {
        #"{"id":"\#(s.0)","title":"\#(s.1)","album":"First","albumId":"al1","artist":"Jordan","duration":\#(s.2),"suffix":"flac"}"#
    }
    let list = songs.map(song).joined(separator: ",")
    t.stub(pathSuffix: "/rest/getAlbumList2", status: recentFails ? 500 : 200, body: Data(
        #"{"subsonic-response":{"status":"ok","version":"1.16.1","albumList2":{"album":[{"id":"al1","name":"First","artist":"Jordan","songCount":\#(songs.count)}]}}}"#.utf8))
    t.stub(pathSuffix: "/rest/getAlbum", body: Data(
        #"{"subsonic-response":{"status":"ok","version":"1.16.1","album":{"id":"al1","name":"First","artist":"Jordan","song":[\#(list)]}}}"#.utf8))
    t.stub(pathSuffix: "/rest/getSong") { request in
        if failSongs { return .init(status: 503) }
        let id = request.url.flatMap { tvQuery($0)["id"] } ?? ""
        guard let found = songs.first(where: { $0.0 == id }) else {
            return .init(status: 200, body: Data(#"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":70,"message":"Song not found"}}}"#.utf8))
        }
        return .init(status: 200, body: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","song":\#(song(found))}}"#.utf8))
    }
    return t
}

let tvDirect = TVSavedSession(source: .navidrome, endpoint: ServerEndpoint(bases: [URL(string: "http://nas.local:4533")!]),
                              credentials: NavidromeCredentials(username: "Jordan-ND", password: "nd-secret"))

/// The proof's two sides: the direct client on `direct`, and a hub client (and its library) for a stub hub in front of
/// `upstream` holding this user's sign-in as `upstreamUser`.
func tvProofSides(direct: MockTransport, upstream: MockTransport, upstreamUser: String = "jordan-nd")
    async throws -> (direct: NavidromeClient, hub: NavidromeClient, library: TVHubLibrary?, stub: StubHub) {
    let stub = StubHub()
    stub.setUpstream(.navidrome, base: URL(string: "http://nas.local:4533")!, transport: upstream,
                     signIn: .password(username: upstreamUser, password: "nd-secret"))
    let device = stub.issueDevice(name: "Apple TV", kind: .tv)
    let saved = try await tvSavedHub(stub, device)
    let session = try #require(saved.session())
    let hub = session.makeClient(transport: HubTransport(stub, credential: try #require(saved.credential)))
    return (tvDirect.makeClient(transport: direct), hub, saved.library, stub)
}

@Suite struct TVHubMoveProofTests {
    static let songs = [("s1", "One", 200), ("s2", "Two", 180), ("s3", "Three", 240)]

    /// The same library: every sample reads back the same, so the direct account's key is carried, bound to the
    /// library's instance; the samples came from recently played through the direct sign-in, and the hub saw reads only.
    @Test func sameLibraryCarriesTheKey() async throws {
        let library = tvLibrary(songs: Self.songs)
        let sides = try await tvProofSides(direct: library, upstream: library)
        let samples = await TVHubMoveProof.samples(direct: sides.direct)
        #expect(samples.map(\.id) == ["s1", "s2", "s3"])
        let verdict = await TVHubMoveProof.check(direct: tvDirect, library: sides.library, samples: samples,
                                                 savedLibraries: nil, hub: sides.hub)
        #expect(verdict == .same)
        let carried = try #require(TVHubMoveProof.carried(direct: tvDirect, library: sides.library,
                                                          now: Date(timeIntervalSince1970: 1_800_000_000)))
        #expect(carried.accountScope == TVAccountScope.scope(tvDirect))
        #expect(carried.source == .navidrome && carried.instance == sides.library?.instance && carried.instance != nil)
        #expect(sides.stub.requests.allSatisfy { ($0.httpMethod ?? "GET") == "GET" || $0.url?.path.hasSuffix("/auth/login") == true })
        #expect(sides.stub.requests.contains { $0.url?.path.hasSuffix("/rest/getSong") == true })
    }

    /// A username alone is never proof: the same username with another library's songs is not the same; another
    /// username is not the same even when every song matches; the Aurral library is never the same as a Navidrome.
    @Test func usernameAloneIsNotProof() async throws {
        let mine = tvLibrary(songs: Self.songs)
        let other = tvLibrary(songs: [("s1", "Someone Else", 200), ("s2", "Two", 180), ("s3", "Three", 240)])
        let sides = try await tvProofSides(direct: mine, upstream: other)
        let samples = await TVHubMoveProof.samples(direct: sides.direct)
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: sides.library, samples: samples, savedLibraries: nil,
                                           hub: sides.hub) == .notTheSame)
        let missing = tvLibrary(songs: [("s1", "One", 200)])
        let sides2 = try await tvProofSides(direct: mine, upstream: missing)
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: sides2.library, samples: samples, savedLibraries: nil,
                                           hub: sides2.hub) == .notTheSame)
        let sides3 = try await tvProofSides(direct: mine, upstream: mine, upstreamUser: "sam")
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: sides3.library, samples: samples, savedLibraries: nil,
                                           hub: sides3.hub) == .notTheSame)
        let aurral = TVHubLibrary(source: .aurral, instance: "41aa07c3d9e2b816", username: "jordan-nd")
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: aurral, samples: samples, savedLibraries: nil,
                                           hub: sides.hub) == .notTheSame)
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: nil, samples: samples, savedLibraries: nil,
                                           hub: sides.hub) == .notTheSame)
        #expect(TVHubMoveProof.carried(direct: tvDirect, library: nil, now: .now) == nil)
    }

    /// A read through the Magpie server that fails is "couldn't check" (nothing changes); so are no samples with no
    /// libraries kept to compare.
    @Test func failedReadCouldntCheck() async throws {
        let library = tvLibrary(songs: Self.songs)
        let failing = tvLibrary(songs: Self.songs, failSongs: true)
        let sides = try await tvProofSides(direct: library, upstream: failing)
        let samples = await TVHubMoveProof.samples(direct: sides.direct)
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: sides.library, samples: samples, savedLibraries: nil,
                                           hub: sides.hub) == .couldntCheck)
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: sides.library, samples: [], savedLibraries: nil,
                                           hub: sides.hub) == .couldntCheck)
    }

    /// Nothing to sample (recently played can't be read, or is empty): the server's libraries must equal the ones the
    /// TV kept for this account, ids and names.
    @Test func librariesWhenNothingToSample() async throws {
        let quiet = tvLibrary(songs: Self.songs, recentFails: true)
        let sides = try await tvProofSides(direct: quiet, upstream: tvLibrary(songs: Self.songs))
        let samples = await TVHubMoveProof.samples(direct: sides.direct)
        #expect(samples.isEmpty)
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: sides.library, samples: [],
                                           savedLibraries: [MusicFolder(id: 1, name: "Music")], hub: sides.hub) == .same)
        #expect(await TVHubMoveProof.check(direct: tvDirect, library: sides.library, samples: [],
                                           savedLibraries: [MusicFolder(id: 1, name: "Music"), MusicFolder(id: 2, name: "Finds")],
                                           hub: sides.hub) == .notTheSame)
        #expect(TVHubMoveProof.maxSamples == 20)
    }
}
