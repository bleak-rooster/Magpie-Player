import Foundation
import Testing
import LidarrKit
import MagpieCore
@testable import Requests

/// Round 37 R37B (D580): after a lost `POST /artist`, an artist with the MBID is adopted as Magpie's only when it
/// proves itself *this request's* add: this request's artist-level ledger entry, or the tags, root and quality profile
/// the add was sent with, added by Lidarr while that add could have landed, with an id above every artist before it.
/// Otherwise it is the owner's: `addSent` is cleared and one album is monitored (G6), never undone on the owner's behalf.
@Suite struct LostAddProofTests {
    /// The highest artist id Lidarr had before the lost add (fixture).
    static let baseline = 10

    /// A request saved in `adding` after a lost `POST /artist`: `addSent` and what the add carried, on disk (M6).
    static func lostAdd(_ h: Harness, root: String = "/music/library", mode: LedgerMode = .fallback, tags: [Int] = [1],
                        profile: Int = 4, library: Bool = false) async throws -> RequestID {
        var r = MagpieRequest(recording: h.recording(recAlbumOnly), tier: .standard, createdAt: h.clock.now)
        r.state = .adding
        r.plan = Plan(recordingMBID: recAlbumOnly, releaseGroupMBID: rgAlbum, artistMBID: artistA, lidarrArtistId: nil,
                      mode: mode)
        r.addToLibrary = library
        r.addSent = true
        r.addedAt = h.clock.now
        r.addSentAtServer = h.clock.now
        r.addArtistBaseline = baseline
        r.addTagIds = tags
        r.addQualityProfileId = profile
        r.root = root
        try await h.store.save([r])
        #expect(await h.runner.load())
        return r.id
    }

    static func artist42() -> LidarrArtist { LidarrArtist(id: 42, artistName: "Aurora Field", foreignArtistId: artistA) }

    /// Stop looking, then the clean-up ticks: the owner's album 31 stays monitored, nothing about the artist is written,
    /// and the request is closed.
    static func stopLookingLeavesTheOwnersAlbum(_ h: Harness, _ id: RequestID) async throws {
        await h.runner.cancel(id)
        await h.runner.tick()
        await h.runner.tick()
        let writes = h.server.writeBodies()
        #expect(!writes.contains { $0.0 == "PUT album/monitor" && $0.1["monitored"] as? Bool == false },
                "Stop looking never unmonitors the owner's album")
        #expect(!writes.contains { $0.0 == "POST artist" || $0.0.hasPrefix("PUT artist") || $0.0.hasPrefix("DELETE") })
        #expect(h.server.with { s in s.albums.first { $0.id == 31 }?.monitored } == true)
        #expect(await h.state(id) == .cancelled)
    }

    /// The defect: the POST was lost and made nothing; the owner then added the same artist in Lidarr (untagged, their
    /// own root) and monitored the album themselves. It is never recorded as Magpie's, and Stop looking leaves the
    /// owner's album monitored.
    @Test func ownerAddAfterLostPostIsNeverMagpies() async throws {
        let h = await Harness()
        h.server.with { s in
            // The owner's own add, just after: a new id, added within the add's window, but untagged.
            s.artists = [.init(id: 42, mbid: artistA, root: "/music/library", added: h.clock.now.addingTimeInterval(20))]
            s.albums = [.init(id: 31, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h)
        await h.runner.tick()

        #expect(await h.request(id)?.addSent == false, "the lost add is forgotten: the artist is the owner's")
        #expect(try await !h.ledger.createdArtist(Self.artist42()))
        let entry = try #require(try await h.ledger.entry(albumId: 31))
        #expect(!entry.createdArtist && entry.wasMonitoredBefore, "the owner monitored it: never Magpie's to undo")
        try await Self.stopLookingLeavesTheOwnersAlbum(h, id)
    }

    /// I1: Magpie's tag, root and profile, but not added while this add could have landed (the owner's earlier or
    /// later add, or another device's), or no newer than the artists before it, or with no readable `added`: never
    /// adopted, and Stop looking leaves the album the owner monitored.
    @Test(arguments: [
        (id: 42, addedAfter: -3 * 86_400.0 as Double?),
        (id: 42, addedAfter: 86_400.0 as Double?),
        (id: 42, addedAfter: -600.0 as Double?),
        (id: 9, addedAfter: 0.0 as Double?),
        (id: 42, addedAfter: nil as Double?),
    ])
    func notThisRequestsAddIsTheOwners(id artistId: Int, addedAfter: Double?) async throws {
        let h = await Harness()
        h.server.with { s in
            s.artists = [.init(id: artistId, mbid: artistA, root: "/music/library", tags: [1], quality: 4,
                               added: addedAfter.map { h.clock.now.addingTimeInterval($0) })]
            s.albums = [.init(id: 31, artistId: artistId, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h)
        await h.runner.tick()

        #expect(await h.request(id)?.addSent == false)
        #expect(try await !h.ledger.createdArtist(LidarrArtist(id: artistId, artistName: "A", foreignArtistId: artistA)))
        let entry = try #require(try await h.ledger.entry(albumId: 31))
        #expect(!entry.createdArtist && entry.wasMonitoredBefore)
        try await Self.stopLookingLeavesTheOwnersAlbum(h, id)
    }

    /// One proof missing is enough: tags without the sent `magpie`, another root, another quality profile, or a
    /// Finds-mode add without `magpie-find`. The artist is the owner's; its unmonitored album is monitored (one write, G6).
    @Test(arguments: [
        (tags: [Int](), root: "/music/library", quality: 4, finds: false),
        (tags: [1], root: "/music/elsewhere", quality: 4, finds: false),
        (tags: [1], root: "/music/library", quality: 7, finds: false),
        (tags: [1], root: "/music/samples", quality: 4, finds: true),
    ])
    func anyMismatchIsTheOwners(tags: [Int], root: String, quality: Int, finds: Bool) async throws {
        let h = await Harness(setup: finds ? Harness.findsSetup : Harness.setup)
        h.server.with { s in
            s.artists = [.init(id: 42, mbid: artistA, root: root, tags: tags, quality: quality, added: h.clock.now)]
            s.albums = [.init(id: 31, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: false)]
        }
        let id = try await Self.lostAdd(h, root: finds ? "/music/samples" : "/music/library",
                                        mode: finds ? .finds : .fallback, tags: finds ? [1, 2] : [1])
        await h.runner.tick()

        #expect(await h.request(id)?.addSent == false)
        #expect(try await !h.ledger.createdArtist(Self.artist42()))
        let entry = try #require(try await h.ledger.entry(albumId: 31))
        #expect(!entry.createdArtist && !entry.wasMonitoredBefore && entry.mode == .fallback)
        let writes = h.server.writeBodies().map(\.0)
        #expect(!writes.contains("POST artist") && !writes.contains { $0.hasPrefix("PUT artist") })
    }

    /// A genuine lost add that landed (Finds mode: tags `magpie` + `magpie-find`, the Finds root, Fast Start, added just
    /// after it was sent, a new id) is still adopted: Magpie's, no second POST.
    @Test func provenLostFindsAddIsAdopted() async throws {
        let h = await Harness(setup: Harness.findsSetup)
        h.server.with { s in
            s.artists = [.init(id: 42, mbid: artistA, root: "/music/samples", tags: [1, 2], quality: 4,
                               added: h.clock.now.addingTimeInterval(3))]
            s.albums = [.init(id: 51, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h, root: "/music/samples", mode: .finds, tags: [1, 2])
        await h.runner.tick()

        #expect(await h.request(id)?.addSent == true)
        #expect(await h.request(id)?.lidarrArtistId == 42)
        let entry = try #require(try await h.ledger.entry(albumId: 51))
        #expect(entry.createdArtist && !entry.wasMonitoredBefore && entry.mode == .finds)
        #expect(!h.server.writeBodies().contains { $0.0 == "POST artist" })
    }

    /// The add saves what it sends before the POST (M6): its server time, the artist baseline, tags and profile.
    @Test func addSavesWhatItSends() async throws {
        let h = await Harness()
        h.server.artistIsNew()
        h.server.with { s in
            s.addAnswers504 = true; s.albumsAppearOnAdd = false
            s.artists = [.init(id: 30, mbid: mbid(2), root: "/music/library")]   // another artist: the baseline
        }
        let id = try await h.runner.tryRecording(h.recording(recAlbumOnly), tier: .standard)
        await h.runner.settle()
        let r = try #require(await h.request(id))
        #expect(r.addSent && r.addSentAtServer != nil && r.addArtistBaseline == 30)
        #expect(r.addTagIds == [1] && r.addQualityProfileId == 4 && r.root == "/music/library")
    }

    /// M1: what was sent counts, not today's set-up: the profile (and tag) ids changed after the lost add, and the
    /// artist carries the ones sent: adopted.
    @Test func theSentProfileCountsNotTodaysSetup() async throws {
        var later = Harness.setup
        later.qualityProfileId = 8
        later.tagIds = [5]
        let now = later
        let h = await Harness(currentSetup: { now })
        h.server.with { s in
            s.artists = [.init(id: 42, mbid: artistA, root: "/music/library", tags: [1], quality: 4, added: h.clock.now)]
            s.albums = [.init(id: 51, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h)
        await h.runner.tick()
        #expect(await h.request(id)?.addSent == true)
        #expect(try await h.ledger.createdArtist(Self.artist42()))
    }

    /// M2: Add to library sends "Magpie Lossless Preferred" (9): an artist with it is adopted; one with Fast Start (4)
    /// is the owner's.
    @Test(arguments: [(quality: 9, adopted: true), (quality: 4, adopted: false)])
    func addToLibraryLostAdd(quality: Int, adopted: Bool) async throws {
        var setup = Harness.setup
        setup.libraryQualityProfileId = 9
        let h = await Harness(setup: setup)
        h.server.with { s in
            s.artists = [.init(id: 42, mbid: artistA, root: "/music/library", tags: [1], quality: quality, added: h.clock.now)]
            s.albums = [.init(id: 51, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h, profile: 9, library: true)
        await h.runner.tick()
        #expect(await h.request(id)?.addSent == adopted)
        #expect(try await h.ledger.createdArtist(Self.artist42()) == adopted)
    }

    /// M3: the set-up is gone (Lidarr switched off meanwhile): nothing is written or ledgered, and the lost add is kept
    /// for when it is back.
    @Test func noSetupWaits() async throws {
        let h = await Harness(currentSetup: { nil })
        h.server.with { s in
            s.artists = [.init(id: 42, mbid: artistA, root: "/music/library", tags: [1], quality: 4, added: h.clock.now)]
            s.albums = [.init(id: 51, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: false)]
        }
        let id = try await Self.lostAdd(h)
        await h.runner.tick()
        #expect(h.server.writes.isEmpty)
        #expect(await h.request(id)?.addSent == true)
        #expect(try await h.ledger.entries.isEmpty)
    }

    /// M4: this request's own artist-level ledger entry for the artist (the POST was answered and ledgered, then the
    /// request's save was lost) is proof on its own, whatever the artist's tags or profile now.
    @Test func ownLedgerEntryProvesIt() async throws {
        let h = await Harness()
        h.server.with { s in
            s.artists = [.init(id: 42, mbid: artistA, root: "/music/library", tags: [], quality: 7)]
            s.albums = [.init(id: 51, artistId: 42, rg: rgAlbum, title: "Lowlands", monitored: true)]
        }
        let id = try await Self.lostAdd(h)
        try await h.ledger.record(LedgerEntry(lidarrArtistId: 42, albumId: nil, rgMbid: rgAlbum, createdArtist: true,
                                              wasMonitoredBefore: false, root: "/music/library", mode: .fallback,
                                              requestId: id.description, artistMbid: artistA))
        await h.runner.tick()
        #expect(await h.request(id)?.addSent == true)
        #expect(await h.request(id)?.lidarrArtistId == 42)
        let entry = try #require(try await h.ledger.entry(albumId: 51))
        #expect(entry.createdArtist && !entry.wasMonitoredBefore)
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
