import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 29 E2: Aurral's own items as both its JSON status and its `/rest` library list them (`AurralOnlyFixture`'s
/// stubs). The signed-in Aurral user is `magpie` (id 1, an admin, so Aurral lists everyone's); `sam` (id 2) is another.
/// - magpie's flow "Chill" (`flow:f1`), sam's flow "Gym" (`flow:g1`);
/// - magpie's hand-made playlist "Road Trip" (`shared:p1`: no import, no source flow, not "Charts");
/// - magpie's import "Indie Mix" (`shared:p5`, a Spotify import);
/// - sam's hand-made playlist "Indie Picks" (`shared:p2`).
@MainActor enum AurralModeItems {
    static let me = StubAurral.defaultUsername

    static func seed(_ f: AurralOnlyFixture) {
        f.aurral.addUser(id: 2, username: "sam", password: "sam-password-not-real")
        var chill = StubAurral.Flow(id: "f1", name: "Chill", ownerUserId: 1)
        chill.autoDownload = true
        var gym = StubAurral.Flow(id: "g1", name: "Gym", ownerUserId: 2)
        gym.autoDownload = true
        f.aurral.setFlows([chill, gym])
        f.aurral.addSharedPlaylist(id: "p1", name: "Road Trip", provider: nil, owner: 1, songs: [])
        f.aurral.addSharedPlaylist(id: "p5", name: "Indie Mix", provider: "spotify-playlist", owner: 1, songs: [])
        f.aurral.addSharedPlaylist(id: "p2", name: "Indie Picks", provider: nil, owner: 2, songs: [])
        f.library.setPlaylists([
            .init(id: "flow:f1", name: "Chill", owner: me, songIds: ["song:1"]),
            .init(id: "flow:g1", name: "Gym", owner: "sam", songIds: ["song:2"]),
            .init(id: "shared:p1", name: "Road Trip", owner: me, songIds: ["song:1", "song:2"]),
            .init(id: "shared:p5", name: "Indie Mix", owner: me, songIds: ["song:2"]),
            .init(id: "shared:p2", name: "Indie Picks", owner: "sam", songIds: ["song:1"]),
        ])
    }

    /// Aurral only (with Navidrome beside it when `navidrome`), the items seeded and Discover read once.
    static func model(_ f: AurralOnlyFixture, navidrome: Bool = false) async throws -> AppModel {
        seed(f)
        let model = navidrome ? try await f.aurralOnlyBesideNavidrome() : try await f.aurralOnly()
        await model.refreshDiscover(force: true)
        return model
    }

    static func ids(_ playlists: [Playlist]) -> Set<String> { Set(playlists.map(\.id)) }
}

/// Round 29 E2 (owner, 2026-11-23, item 1 "do everything through Aurral"; D384, D385): in Aurral only, Discover is
/// Aurral's own `getPlaylists` list, one row per item by Aurral id, whose by Aurral's `owner`; no Navidrome playlist is
/// read and no library copy swapped in. The user's own hand-made playlists are their playlists (editable); imports follow
/// the Aurral playlists choice; another user's never shows in Playlists and is never edited or deleted.
@MainActor @Suite(.serialized) final class AurralModeDiscoverAppTests {
    let f = AurralOnlyFixture()
    deinit { f.clean() }

    /// D384: one row per Aurral item, by its `flow:`/`shared:` id: the user's flow and import in Discover (In
    /// Discover, the default); the hand-made playlist isn't Discover's at all.
    @Test func aurralOnly_discoverOneRowPerItem() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        let rows = try await model.discoverPlaylists()
        #expect(rows.map(\.id) == ["flow:f1", "shared:p5"], "each of the user's items once, by Aurral id")
        #expect(Set(model.discover.playlists.map(\.playlist.id)) == ["flow:f1", "flow:g1", "shared:p5", "shared:p2"])
        #expect(!model.isDiscoverPlaylist(id: "shared:p1"), "a hand-made playlist is the user's own (D385)")
        #expect(model.discover.itemRows.isEmpty, "no B item rows: every item is its own row")
    }

    /// D384 (D189, D205): whose is Aurral's `owner` against the signed-in Aurral username, never a name match.
    @Test func aurralOnly_whoseByOwner() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        #expect(model.othersDiscoverPlaylistIds == ["flow:g1", "shared:p2"])
        model.showEveryonesFlows = true
        #expect(model.discoverOwnerCaption(playlistId: "flow:g1") != nil, "sam's carries the caption")
        #expect(model.discoverOwnerCaption(playlistId: "flow:f1") == nil, "the user's own never does")
    }

    /// D189/D190: "Show everyone's flows" adds the other users' items to Discover; off, only the user's own.
    @Test func aurralOnly_everyoneSwitch() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        #expect(AurralModeItems.ids(try await model.discoverPlaylists()) == ["flow:f1", "shared:p5"])
        model.showEveryonesFlows = true
        #expect(AurralModeItems.ids(try await model.discoverPlaylists())
                == ["flow:f1", "shared:p5", "flow:g1", "shared:p2"])
    }

    /// D384: Refresh Flow (and Search again, Delete, Download songs) keep their JSON routes by the item's Aurral id;
    /// another user's item has none.
    @Test func aurralOnly_refreshUsesItemId() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        let flow = try #require(model.discoverFlow(playlistId: "flow:f1"))
        #expect(flow.id == "f1")
        #expect(model.discoverFlow(playlistId: "flow:g1") == nil, "another user's: no Refresh Flow")
        #expect(model.discoverSyncedPlaylist(playlistId: "shared:p5")?.id == "p5")
        try await model.refreshFlow(flow.id)
        #expect(f.aurral.requests.contains { $0.httpMethod == "POST" && $0.url?.path == "/api/playlists/start/f1" })
    }

    /// D384, D380: no Navidrome playlist is read (Navidrome stays silent even when signed in beside), and a page is
    /// Aurral's `getPlaylist` with no library-copy lookup (no D59 swap).
    @Test func aurralOnly_noNavidromePlaylistRead() async throws {
        let model = try await AurralModeItems.model(f, navidrome: true)
        defer { model.signOut() }
        let before = f.navidromeAsked
        await model.refreshDiscover(force: true)
        _ = try await model.discoverPlaylists()
        let page = try await model.discoverPage(playlistId: "flow:f1", fresh: true)
        #expect(f.navidromeAsked == before, "nothing asked of Navidrome")
        #expect(page.songs.map(\.id) == ["song:1"])
        #expect(page.entries.allSatisfy { !$0.inYourLibrary }, "no D59 swap")
        #expect(!f.library.methods.contains("search3"), "no library-copy lookups")
    }

    /// D384 (B's D364 hint): never shown in Aurral only (it points there).
    @Test func aurralOnly_noNonAdminHint() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        let chill = AurralFlow(id: "f1", name: "Chill")
        #expect(model.discoverItemHint(chill, mine: true) == nil)
        // Fix round 1 (M8): the nil is Aurral only's: the same flow in Navidrome (with Aurral 3) carries it.
        let other = AurralOnlyFixture()
        defer { other.clean() }
        let navidrome = try await other.navidromeWithAurral()
        defer { navidrome.signOut() }
        #expect(navidrome.discoverItemHint(chill, mine: true) == DiscoverLeftoversCopy.aurralOnlyHint)
    }

    /// D385: the user's hand-made playlist is in Library › Playlists, editable, whatever the Aurral playlists choice;
    /// New playlist makes one on Aurral (`createPlaylist`), editable too.
    @Test func aurralOnly_handMadeInPlaylists() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        for placement in AurralPlaylistPlacement.allCases {
            model.aurralPlaylistPlacement = placement
            let listed = try await model.libraryPlaylists()
            let roadTrip = try #require(listed.first { $0.id == "shared:p1" }, "\(placement)")
            #expect(model.canEdit(roadTrip), "\(placement)")
            // Flows stay in Discover (In Discover and Playlists lists the user's flows there too, read-only, as C's D366).
            #expect(listed.contains { $0.id == "flow:f1" } == (placement == .inBoth), "\(placement)")
            if let chill = listed.first(where: { $0.id == "flow:f1" }) { #expect(!model.canEdit(chill), "\(placement)") }
        }
        let made = try await model.createPlaylist(named: "Night Drive", songIds: ["song:1"])
        #expect(made?.hasPrefix("shared:") == true)
        #expect(f.library.methods.contains("createPlaylist"))
        let fresh = try await model.libraryPlaylists()
        #expect(model.canEdit(try #require(fresh.first { $0.id == made })))
    }

    /// D385 (C's D366): the user's import follows the choice: Discover only, Playlists only, or both; never editable.
    @Test func aurralOnly_importFollowsPlacement() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        let expected: [(AurralPlaylistPlacement, discover: Bool, playlists: Bool)] =
            [(.inDiscover, true, false), (.inPlaylists, false, true), (.inBoth, true, true)]
        for (placement, discover, playlists) in expected {
            model.aurralPlaylistPlacement = placement
            #expect(AurralModeItems.ids(try await model.discoverPlaylists()).contains("shared:p5") == discover, "\(placement)")
            let listed = try await model.libraryPlaylists()
            #expect(listed.contains { $0.id == "shared:p5" } == playlists, "\(placement)")
            if let mix = listed.first(where: { $0.id == "shared:p5" }) { #expect(!model.canEdit(mix), "\(placement)") }
        }
    }

    /// D385, D189: another user's items never show in Playlists and are never editable, whatever the choice.
    @Test func aurralOnly_othersNeverEditable() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        model.showEveryonesFlows = true
        for placement in AurralPlaylistPlacement.allCases {
            model.aurralPlaylistPlacement = placement
            let listed = try await model.libraryPlaylists()
            #expect(!listed.contains { $0.id == "shared:p2" || $0.id == "flow:g1" }, "\(placement)")
        }
        let picks = Playlist(id: "shared:p2", name: "Indie Picks", songCount: 1, duration: 200, owner: "sam")
        #expect(!model.canEdit(picks))
        let editable = try await model.editablePlaylists()
        #expect(AurralModeItems.ids(editable) == ["shared:p1"], "only the user's own hand-made playlist")
    }

    /// D385 (D212's "never another user's", plan §6.1): Aurral would let an admin delete sam's playlist; Magpie never asks.
    @Test func aurralOnly_adminCantDeleteOthers() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        let picks = Playlist(id: "shared:p2", name: "Indie Picks", songCount: 1, duration: 200, owner: "sam")
        await #expect(throws: PlaylistEditError.notYours) { try await model.deletePlaylist(picks) }
        // Even named as the user's own (a stale row), the fresh read's owner decides.
        let disguised = Playlist(id: "shared:p2", name: "Indie Picks", songCount: 1, duration: 200, owner: AurralModeItems.me)
        await #expect(throws: PlaylistEditError.notYours) { try await model.deletePlaylist(disguised) }
        #expect(!f.library.methods.contains("deletePlaylist"))
        #expect(f.library.playlists.contains { $0.id == "shared:p2" })
    }

    /// Fix round 1 (M6): a playlist Discover doesn't know, offered as the user's (a stale row): Aurral's fresh read names
    /// its owner (sam, since); nothing is sent.
    @Test func aurralOnly_freshReadOwnerDecides() async throws {
        let model = try await AurralModeItems.model(f)
        defer { model.signOut() }
        var lists = f.library.playlists
        let i = try #require(lists.firstIndex { $0.id == "shared:p1" })
        lists[i].owner = "sam"   // it changed hands in Aurral since the read
        f.library.setPlaylists(lists)
        let stale = Playlist(id: "shared:p1", name: "Road Trip", songCount: 2, duration: 400, owner: AurralModeItems.me)
        #expect(!model.isDiscoverPlaylist(stale), "an id Discover doesn't know")
        await #expect(throws: PlaylistEditError.notYours) { try await model.deletePlaylist(stale) }
        #expect(f.library.methods.contains("getPlaylist"), "the fresh read ran")
        #expect(!f.library.methods.contains("deletePlaylist"))
    }

    /// Fix round 1 (I2): before any Discover read for the account, in Aurral only, Playlists (and so the car and Add to
    /// playlist) hold no flow and nothing of another user's, by Aurral's exact `owner`; and no `shared:` playlist is
    /// editable until a status read classified it as the user's own hand-made one.
    @Test func aurralOnly_beforeFirstReadOthersOutAndNothingUnclassifiedEditable() async throws {
        AurralModeItems.seed(f)
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        #expect(model.discover.playlists.isEmpty && model.discoverPlaylistIds.isEmpty, "nothing read yet")
        let listed = try await model.libraryPlaylists()
        #expect(!listed.contains { $0.id.hasPrefix("flow:") || $0.id == "shared:p2" }, "no flow, nothing of sam's")
        #expect(try await model.editablePlaylists().isEmpty, "nothing classified yet")
        let roadTrip = try #require(listed.first { $0.id == "shared:p1" })
        #expect(!model.canEdit(roadTrip))
        await #expect(throws: PlaylistEditError.notYours) { try await model.renamePlaylist(roadTrip, to: "Road Trip 2") }
        #expect(!f.library.methods.contains("updatePlaylist"))
        await model.refreshDiscover(force: true)
        #expect(AurralModeItems.ids(try await model.editablePlaylists()) == ["shared:p1"])
    }
}
