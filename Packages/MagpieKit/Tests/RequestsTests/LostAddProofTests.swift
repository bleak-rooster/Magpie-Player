import Foundation
import Testing
import LidarrKit
import MagpieCore
@testable import Requests

/// Round 37 R37B (D580): after a lost `POST /artist`, an artist with the MBID is adopted as Magpie's only when it
/// proves itself Magpie's add (its tags, root and quality profile are the ones the add was sent with). Otherwise it
/// is the owner's: `addSent` is cleared and one album is monitored (G6), never undone on the owner's behalf.
@Suite struct LostAddProofTests {
    /// A request saved in `adding` after a lost `POST /artist` (`addSent`, its root and mode on disk).
    static func lostAdd(_ h: Harness, root: String = "/music/library", mode: LedgerMode = .fallback) async throws -> RequestID {
        var r = MagpieRequest(recording: h.recording(recAlbumOnly), tier: .standard, createdAt: h.clock.now)
        r.state = .adding
        r.plan = Plan(recordingMBID: recAlbumOnly, releaseGroupMBID: rgAlbum, artistMBID: artistA, lidarrArtistId: nil,
                      mode: mode)
        r.addSent = true
        r.addedAt = h.clock.now
        r.root = root
        try await h.store.save([r])
        #expect(await h.runner.load())
        return r.id
    }

    /// The defect: the POST was lost and made nothing; the owner then added the same artist in Lidarr (untagged, their
    /// own root) and monitored the album themselves. It is never recorded as Magpie's, and Stop looking leaves the
    /// owner's album monitored.
    @Test func ownerAddAfterLostPostIsNeverMagpies() async throws {
        let h = await Harness()
        h.server.with { s in
            s.artists = [.init(id: 7, mbid: artistA, root: "/music/library")]   // no tags: the owner's own add
            s.albums = [.init(id: 31, artistId: 7, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h)
        await h.runner.tick()

        #expect(await h.request(id)?.addSent == false, "the lost add is forgotten: the artist is the owner's")
        #expect(try await !h.ledger.createdArtist(LidarrArtist(id: 7, artistName: "Aurora Field", foreignArtistId: artistA)))
        let entry = try #require(try await h.ledger.entry(albumId: 31))
        #expect(!entry.createdArtist && entry.wasMonitoredBefore, "the owner monitored it: never Magpie's to undo")

        await h.runner.cancel(id)
        await h.runner.tick()
        await h.runner.tick()
        let writes = h.server.writeBodies()
        #expect(!writes.contains { $0.0 == "PUT album/monitor" && $0.1["monitored"] as? Bool == false },
                "Stop looking never unmonitors the owner's album")
        #expect(!writes.contains { $0.0 == "POST artist" || $0.0.hasPrefix("PUT artist") || $0.0.hasPrefix("DELETE") })
        #expect(h.server.with { s in s.albums.first { $0.id == 31 }?.monitored } == true)
    }

    /// One proof missing is enough: tags without `magpie`, another root, another quality profile, or a Finds-mode add
    /// without `magpie-find`. The artist is the owner's; its unmonitored album is monitored (one write, G6).
    @Test(arguments: [
        (tags: [Int](), root: "/music/library", quality: 4, finds: false),
        (tags: [1], root: "/music/elsewhere", quality: 4, finds: false),
        (tags: [1], root: "/music/library", quality: 7, finds: false),
        (tags: [1], root: "/music/samples", quality: 4, finds: true),
    ])
    func anyMismatchIsTheOwners(tags: [Int], root: String, quality: Int, finds: Bool) async throws {
        let h = await Harness(setup: finds ? Harness.findsSetup : Harness.setup)
        h.server.with { s in
            s.artists = [.init(id: 7, mbid: artistA, root: root, tags: tags, quality: quality)]
            s.albums = [.init(id: 31, artistId: 7, rg: rgAlbum, title: "Lowlands", monitored: false)]
        }
        let id = try await Self.lostAdd(h, root: finds ? "/music/samples" : "/music/library",
                                        mode: finds ? .finds : .fallback)
        await h.runner.tick()

        #expect(await h.request(id)?.addSent == false)
        #expect(try await !h.ledger.createdArtist(LidarrArtist(id: 7, artistName: "Aurora Field", foreignArtistId: artistA)))
        let entry = try #require(try await h.ledger.entry(albumId: 31))
        #expect(!entry.createdArtist && !entry.wasMonitoredBefore && entry.mode == .fallback)
        let writes = h.server.writeBodies().map(\.0)
        #expect(!writes.contains("POST artist") && !writes.contains { $0.hasPrefix("PUT artist") })
    }

    /// A genuine lost add that landed (Finds mode: tags `magpie` + `magpie-find`, the Finds root, Fast Start) is still
    /// adopted: Magpie's, no second POST.
    @Test func provenLostFindsAddIsAdopted() async throws {
        let h = await Harness(setup: Harness.findsSetup)
        h.server.with { s in
            s.artists = [.init(id: 42, mbid: artistA, root: "/music/samples", tags: [1, 2], quality: 4)]
            s.albums = [.init(id: 51, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h, root: "/music/samples", mode: .finds)
        await h.runner.tick()

        #expect(await h.request(id)?.addSent == true)
        #expect(await h.request(id)?.lidarrArtistId == 42)
        let entry = try #require(try await h.ledger.entry(albumId: 51))
        #expect(entry.createdArtist && !entry.wasMonitoredBefore && entry.mode == .finds)
        #expect(!h.server.writeBodies().contains { $0.0 == "POST artist" })
    }

    /// A request with a lost add that follows another request (G7) on the owner's artist never ledgers that artist as
    /// Magpie's when the album is found (the album-discovery path).
    @Test func followerWithLostAddNeverClaimsTheLeadersArtist() async throws {
        let h = await Harness()
        h.server.with { s in
            s.artists = [.init(id: 7, mbid: artistA, root: "/music/library")]
            s.albums = [.init(id: 31, artistId: 7, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        // The leader: another song on the same release, the owner's artist, waiting to be retried.
        var leader = MagpieRequest(recording: h.recording(recAlbumOnly2), tier: .standard, createdAt: h.clock.now)
        leader.state = .adding
        leader.plan = Plan(recordingMBID: recAlbumOnly2, releaseGroupMBID: rgAlbum, artistMBID: artistA,
                           lidarrArtistId: nil, mode: .fallback)
        var follower = MagpieRequest(recording: h.recording(recAlbumOnly), tier: .standard, createdAt: h.clock.now)
        follower.state = .adding
        follower.plan = Plan(recordingMBID: recAlbumOnly, releaseGroupMBID: rgAlbum, artistMBID: artistA,
                             lidarrArtistId: nil, mode: .fallback)
        follower.addSent = true
        follower.addedAt = h.clock.now
        follower.root = "/music/library"
        try await h.store.save([leader, follower])
        #expect(await h.runner.load())
        await h.runner.tick()
        await h.runner.tick()

        #expect(try await !h.ledger.createdArtist(LidarrArtist(id: 7, artistName: "Aurora Field", foreignArtistId: artistA)))
        let entry = try #require(try await h.ledger.entry(albumId: 31))
        #expect(!entry.createdArtist && entry.wasMonitoredBefore)
    }

    /// An unreadable `addSent` (wrong type, null, missing) decodes as false, never true; the rest of the request is
    /// kept. A true one still round-trips.
    @Test(arguments: [#""yes""#, "null", "1", "{}", nil])
    func corruptAddSentDecodesAsFalse(raw: String?) async throws {
        let h = await Harness()
        var r = MagpieRequest(recording: h.recording(recAlbumOnly), tier: .standard, createdAt: h.clock.now)
        r.addSent = true
        let data = try JSONEncoder().encode([r])
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(json[0]["addSent"] as? Bool == true, "saved as a plain Bool")
        #expect(try JSONDecoder().decode([MagpieRequest].self, from: data)[0].addSent == true)
        if let raw {
            json[0]["addSent"] = try JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)
        } else {
            json[0].removeValue(forKey: "addSent")
        }
        let damaged = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode([MagpieRequest].self, from: damaged)
        #expect(decoded.count == 1 && decoded[0].id == r.id)
        #expect(decoded[0].addSent == false)
    }
}
