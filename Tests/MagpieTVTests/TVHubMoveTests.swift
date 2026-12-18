import Foundation
import HubKit
import MagpieCore
import NavidromeKit
import Testing
import TVCore
@testable import Magpie

/// Round 43 I4 (owner, 2026-12-18, owner answer 7: "I should be able to transition from a traditional login to a Magpie
/// webapp login without losing my settings and my downloaded content"; plan §4.9; D678): the Apple TV's move to a
/// Magpie server and back, on the model, against `TVFakeHub` (both sides in process).

@MainActor
@Suite struct TVHubMoveTests {
    static let directForm = TVSignInForm(source: .navidrome, address: "http://nas.local:4533", username: "jordan",
                                         password: "test-password-not-real")

    /// A TV signed in directly with its own settings: device-wide ones (quality, Count plays) and the account's (a Finds
    /// library, Playlists Yours, a play still waiting to be counted).
    func directTV(_ fake: TVFakeHub) async throws -> (TVModel, TVSessionStore, UserDefaults, String) {
        let store = tvHubStore(), d = tvHubDefaults()
        let scope = TVAccountScope.scope(base: TVFakeHub.direct, username: "jordan", source: .navidrome)
        d.set(StreamQuality.aacHigh.rawValue, forKey: TVSettingsKeys.streamingQuality)
        d.set(false, forKey: TVSettingsKeys.countPlays)   // off, so the waiting play stays waiting
        d.set(true, forKey: TVSettingsKeys.playlistShow(scope))
        TVPendingPlays(defaults: d).append(.init(songId: "s1", libraryId: 1, listenedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                                 account: scope))
        let model = TVModel(store: store, transport: fake, defaults: d)
        try await model.signIn(Self.directForm)
        #expect(await tvEventually { model.settings.libraries?.list.count == 2 })
        model.settings.choose(.finds, for: 2)
        #expect(model.settings.accountScope == scope && model.settings.findsLibrary == 2)
        return (model, store, d, scope)
    }

    /// The same music: moved in place, never signed out. The TV's settings (device-wide and the account's), its waiting
    /// play and the libraries it kept are all still read after the move, under the carried key; the proof sampled the
    /// recently played through the direct sign-in and read the same songs through the server; the direct sign-in stays.
    @Test func keepsTheTVsSettingsAndRecentlyPlayed() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        let (model, store, d, scope) = try await directTV(fake)
        #expect(try await model.connectHub(tvHubForm) == .moved)

        #expect(model.phase == .signedIn && model.hubMode != nil)
        #expect(model.session?.endpoint.bases == [URL(string: "https://music.example/hub/navidrome")!])
        #expect(model.settings.accountScope == scope)
        #expect(model.settings.findsLibrary == 2)
        #expect(model.settings.streamingQuality == .aacHigh && model.settings.countPlays == false)
        #expect(model.settings.browseLayout(current: .all).playlistShow == .yours)
        #expect(TVPendingPlays(defaults: d).all.map(\.songId) == ["s1"])
        #expect(store.loadHub()?.carried?.accountScope == scope)
        #expect(store.loadHub()?.carried?.instance == TVFakeHub.instance)
        #expect(store.load()?.endpoint.bases == [TVFakeHub.direct])   // the direct sign-in stays (D-P27)
        #expect(model.hasEarlierSignIns)
        let directReads = fake.requests.filter { $0.url?.host == "nas.local" }.compactMap { $0.url?.path }
        #expect(directReads.contains { $0.hasSuffix("/getAlbumList2") } && directReads.contains { $0.hasSuffix("/getAlbum") })
        #expect(fake.hubCalls.filter { $0 == "GET /hub/navidrome/rest/getSong" }.count == 2)
        #expect(!fake.hubCalls.contains("DELETE /hub/api/devices/current"))
    }

    /// Not the same music: nothing kept and nothing changed until the owner chooses. "Start fresh" keeps the server
    /// without the direct key (the old settings stay untouched under theirs); "Stay as I am" signs the device out at the
    /// server and leaves the TV as it was.
    @Test func notTheSameStartsFresh() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: [("s1", "Someone Else", 200), ("s2", "Two", 180)]))
        let (model, store, d, scope) = try await directTV(fake)
        let rolesBefore = d.data(forKey: TVSettingsKeys.libraryRoles(scope))
        #expect(try await model.connectHub(tvHubForm) == .notTheSame)
        #expect(model.hubMode == nil && store.loadHub() == nil && model.hubTransport.credential == nil)
        #expect(model.session?.endpoint.bases == [TVFakeHub.direct])

        model.stayAsIAm()
        #expect(await tvEventually { fake.hubCalls.contains("DELETE /hub/api/devices/current") })
        #expect(model.hubMode == nil && store.loadHub() == nil && model.session?.endpoint.bases == [TVFakeHub.direct])

        #expect(try await model.connectHub(tvHubForm) == .notTheSame)
        try model.startFreshWithHub()
        #expect(model.hubMode != nil && store.loadHub()?.carried == nil)
        #expect(model.settings.accountScope != scope && model.settings.findsLibrary == nil)
        #expect(d.data(forKey: TVSettingsKeys.libraryRoles(scope)) == rolesBefore)   // untouched, for a return
        #expect(store.load() != nil)
        #expect(TVHubCopy.notTheSame == "This Magpie server's music doesn't look like the music on this Apple TV, so nothing was moved.")
    }

    /// Back: "Sign in directly instead" signs the device out at the server, forgets its item and opens the direct sign-in
    /// still on the TV, so everything is where it was: the same key, the Finds library, the waiting play.
    @Test func backToDirectKeepsEverything() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        let (model, store, d, scope) = try await directTV(fake)
        #expect(try await model.connectHub(tvHubForm) == .moved)
        model.signInDirectlyInstead()
        #expect(model.hubMode == nil && store.loadHub() == nil && model.hubTransport.credential == nil)
        #expect(model.phase == .signedIn && model.session?.endpoint.bases == [TVFakeHub.direct])
        #expect(model.settings.accountScope == scope && model.settings.findsLibrary == 2)
        #expect(model.settings.streamingQuality == .aacHigh)
        #expect(TVPendingPlays(defaults: d).all.map(\.songId) == ["s1"])
        #expect(await tvEventually { fake.hubCalls.contains("DELETE /hub/api/devices/current") })
        #expect(!model.hasEarlierSignIns)
    }

    /// The proof couldn't read through the server: nothing kept, nothing changed, the device signed out at the server.
    @Test func couldntCheckChangesNothing() async throws {
        var hub = TVFakeHub.Library(songs: TVFakeHub.songs)
        hub.failSongs = true
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: hub)
        let (model, store, _, scope) = try await directTV(fake)
        #expect(try await model.connectHub(tvHubForm) == .couldntCheck)
        #expect(model.hubMode == nil && store.loadHub() == nil && model.settings.accountScope == scope)
        #expect(await tvEventually { fake.hubCalls.contains("DELETE /hub/api/devices/current") })
        #expect(TVHubCopy.couldntCheck == "Magpie couldn't check your music just now. Nothing has changed. Try again in a moment.")
    }
}
