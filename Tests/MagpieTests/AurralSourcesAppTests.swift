import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import Search
import Testing
@testable import Magpie

/// Round 29 E4 (owner, 2026-11-23, Q10, Q11; D392, D395): what Magpie knows about Aurral's download sources, in Aurral
/// only. A "no" from an album's status or a 409 on Download songs hides Get this album and Get this song; a bootstrap
/// flag or Soulseek's status says yes; nothing said is treated as yes; a newer read always wins, and a "no" never
/// outlives the next bootstrap. "Albums come through Lidarr" is learnt from the activity only: Aurral's plugin list is
/// never read.
@MainActor @Suite(.serialized) final class AurralSourcesAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    static let album = AurralRequestsAppTests.album

    @Test func sources_unknownOffers() async throws {
        f.aurral.setSlskdConfigured(false)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.refreshAurralCapabilities(force: true)
        #expect(model.aurralGetting.sources == .unknown)
        #expect(model.aurralGettingShown && model.aurralAlbumControl(Self.album) == .offer, "offer, and let the answer decide")
        #expect(model.aurralGettingFooter == .ownSources)
        #expect(model.aurralGettingFooter?.text == "New music comes through Aurral, from the download sources it has set up.")
    }

    @Test func sources_albumStatusFalseHides() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        _ = await model.getAurralAlbum(Self.album)
        let group = try #require(Self.album.mbid)
        f.aurral.setAlbumProgress("7", status: "blocked", total: 2, available: 0, noSource: true)
        await model.refreshAurralAlbum(group)
        #expect(model.aurralGetting.sources == .no)
        #expect(!model.aurralGettingShown && !OutsideSongMenu.isAvailable(model))
        let other = NotYetAlbum(title: "Other", artist: "Sam", mbid: MBID("8538e728-ca0b-4321-b7e5-cff6565dd4c0"),
                                artistMBID: MBID("f59c5520-5f46-4d2c-b2c4-822eabf53419"))
        #expect(model.aurralAlbumControl(other) == .hidden)
        #expect(model.aurralGettingFooter == .noSource)
        #expect(model.aurralGettingFooter?.text
                == "Aurral can\u{2019}t get new music yet. Whoever runs your Aurral can add a download source in its settings.")
    }

    @Test func sources_409Hides() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.noteAurralHasNoSource()
        #expect(!model.aurralCanGetMusic && !model.aurralGettingShown)
    }

    @Test func sources_bootstrapFlagShows() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.noteAurralSources(.no, at: Date(timeIntervalSinceNow: -60))
        f.aurral.setSourceFlags(prowlarr: false, ytdlp: false, deemix: true)
        await model.refreshAurralCapabilities(force: true)
        #expect(model.aurralGetting.sources == .yes && model.aurralGettingShown)
    }

    @Test func sources_slskdStatusShows() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.aurral.setSlskdConfigured(true)
        await model.refreshAurralCapabilities(force: true)
        #expect(model.aurralGetting.sources == .yes)
    }

    @Test func sources_rereadWithBootstrap() async throws {
        f.aurral.setSlskdConfigured(false)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        model.noteAurralHasNoSource()
        #expect(!model.aurralGettingShown)
        model.discover.now = { Date(timeIntervalSinceNow: 1) }
        await model.refreshAurralCapabilities(force: true)
        #expect(model.aurralGetting.sources == .unknown, "a no never outlives the next bootstrap")
        #expect(model.aurralGettingShown)
    }

    @Test func sources_newerReadWins() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        model.noteAurralSources(.yes, at: t)
        model.noteAurralSources(.no, at: t - 1)
        #expect(model.aurralGetting.sources == .yes, "an older read never overrides a newer one")
        model.noteAurralSources(.no, at: t + 1)
        #expect(model.aurralGetting.sources == .no)
    }

    @Test func sources_neverReadsPlugins() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.refreshAurralCapabilities(force: true)
        _ = await model.getAurralAlbum(Self.album)
        await model.loadAurralActivity()
        let asked = f.aurral.asked
        #expect(!asked.contains { $0.contains("/api/plugins") || $0.contains("/api/settings") || $0.contains("read-only-folders") })
    }

    @Test func lidarrLine_fromActivitySource() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.aurral.setActivity([StubAurral.activity(id: "x", kind: "album_requested", status: "downloaded", track: nil,
                                                  albumId: "5", requestedBy: 1, albumGrabSource: "slskd",
                                                  requestedAt: ISO8601DateFormatter().string(from: Date()))])
        await model.loadAurralActivity()
        #expect(!model.albumsThroughLidarr && model.aurralGettingFooter == .ownSources)
        f.aurral.setActivity([StubAurral.activity(id: "y", kind: "album_requested", status: "downloaded", track: nil,
                                                  albumId: "6", requestedBy: 1, albumGrabSource: "plugin:lidarr",
                                                  requestedAt: ISO8601DateFormatter().string(from: Date()))])
        await model.loadAurralActivity()
        #expect(model.albumsThroughLidarr && model.aurralGettingFooter == .throughLidarr)
        #expect(model.aurralGettingFooter?.text == "New music comes through Aurral. Albums come through Lidarr.")
        #expect(model.aurralGettingShown, "it changes nothing else")
    }

    @Test func lidarrLine_agesOut() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        model.discover.now = { now }
        let iso = ISO8601DateFormatter()
        f.aurral.setActivity([StubAurral.activity(id: "old", kind: "album_requested", status: "downloaded", track: nil,
                                                  albumId: "6", requestedBy: 1, albumGrabSource: "plugin:lidarr",
                                                  requestedAt: iso.string(from: now - 31 * 86_400))])
        await model.loadAurralActivity()
        #expect(!model.albumsThroughLidarr, "older than 30 days: never set")
        f.aurral.setActivity([StubAurral.activity(id: "new", kind: "album_requested", status: "downloaded", track: nil,
                                                  albumId: "7", requestedBy: 1, albumGrabSource: "plugin:lidarr",
                                                  requestedAt: iso.string(from: now - 86_400))])
        await model.loadAurralActivity()
        #expect(model.albumsThroughLidarr)
        f.aurral.setActivity([])
        await model.loadAurralActivity()
        now += 28 * 86_400
        #expect(model.albumsThroughLidarr, "29 days since: still")
        now += 2 * 86_400
        #expect(!model.albumsThroughLidarr, "30 days pass without one: cleared")
    }
}
