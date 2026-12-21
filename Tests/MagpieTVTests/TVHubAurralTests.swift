import Foundation
import HubKit
import MagpieCore
import NavidromeKit
import Testing
import TVCore
@testable import Magpie

/// Round 44 T1 (owner, 2026-12-21: "I just migrated to the Magpie login and my aurral doesn't connect (ie Discovered is
/// showing an error) and I can't set my Aurral Playlists library"; D706–D710): Aurral's Discover through a Magpie
/// server on the Apple TV, after a first sign-in, a move and a relaunch; Aurral not ready or refused there says to set
/// it up on the server; Playlists' Yours is the library's own user. Against `TVFakeHub` (`music.example`, `nas.local`),
/// in process.
@MainActor
@Suite struct TVHubAurralTests {
    /// Each request to `/hub/aurral` carried the device's bearer (the server refuses one without it as signed out).
    private func aurralCallsCarryTheBearer(_ fake: TVFakeHub) -> Bool {
        let calls = fake.requests.filter { $0.url?.path.hasPrefix("/hub/aurral/") == true }
        return !calls.isEmpty && calls.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer \(TVFakeHub.deviceToken)" }
    }

    /// A first sign-in with Aurral ready on the server: Discover reads Aurral through it, with the device's bearer, and
    /// lists the user's flows (so the Show picker is there).
    @Test func firstSignInReadsAurralThroughTheServer() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        fake.setAurral(state: "ready")
        let model = TVModel(store: tvHubStore(), transport: fake, defaults: tvHubDefaults())
        #expect(try await model.connectHub(tvHubForm) == .signedIn)
        #expect(model.aurral.isThroughHub)
        #expect(model.aurral.base == URL(string: "https://music.example/hub/aurral"))
        await model.discover.refresh(force: true)
        #expect(model.discover.phase == .loaded)
        #expect(model.aurral.state == .signedIn)
        #expect(model.discoverHubState == nil)
        #expect(!model.discover.items(for: .all).isEmpty)
        #expect(fake.hubCalls.contains("POST /hub/aurral/api/auth/login"))
        #expect(fake.hubCalls.contains("GET /hub/aurral/api/playlists/status"))
        #expect(aurralCallsCarryTheBearer(fake))
        #expect(model.hubAurralRowState == .ready)
    }

    /// The phone as the oracle (D706): its Aurral through the server is `AurralConnection(base: <hub>/hub/aurral,
    /// username: the Magpie username, password: HubPlaceholders.aurralPassword, login: nil)` on its `HubTransport`
    /// (`App/Hub/AppModel+HubServices.swift`, pinned by `HubModeWiringTests.aurralLibraryWhenNoNavidrome`). The TV's
    /// requests have the same shape: the same URLs under `/hub/aurral`, the placeholder login in the body, the device's
    /// bearer in place of Aurral's own token, `X-Magpie-Client` on the POST, and nothing off the read-only allow-list.
    @Test func theTVsRequestsAreThePhonesShape() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        fake.setAurral(state: "ready")
        let model = TVModel(store: tvHubStore(), transport: fake, defaults: tvHubDefaults())
        _ = try await model.connectHub(tvHubForm)
        await model.discover.refresh(force: true)
        let calls = fake.requests.filter { $0.url?.path.hasPrefix("/hub/aurral/") == true }
        let login = try #require(calls.first { $0.url?.path == "/hub/aurral/api/auth/login" })
        #expect(login.url?.absoluteString == "https://music.example/hub/aurral/api/auth/login")
        #expect(login.httpMethod == "POST" && login.value(forHTTPHeaderField: "X-Magpie-Client") == "1")
        let body = try #require(login.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] })
        #expect(body == ["username": "jordan", "password": HubPlaceholders.aurralPassword])
        let status = try #require(calls.first { $0.url?.path == "/hub/aurral/api/playlists/status" })
        #expect(status.url?.absoluteString == "https://music.example/hub/aurral/api/playlists/status")
        #expect(status.value(forHTTPHeaderField: "Authorization") == "Bearer \(TVFakeHub.deviceToken)")
        #expect(!calls.contains { ($0.allHTTPHeaderFields ?? [:]).values.contains { $0.contains(HubPlaceholders.session) } })
        let allowed = Set(TVAurralReadOnlyTransport.allowed.map { "\($0.method) /hub/aurral/\($0.path)" })
        #expect(calls.allSatisfy { allowed.contains("\($0.httpMethod ?? "GET") \($0.url?.path ?? "")") })
    }

    /// The owner's case: signed in directly, then moved to the server. Discover reads Aurral through it at once, and
    /// again after a relaunch (the account answer brings it back).
    @Test func aMoveAndARelaunchReadAurralThroughTheServer() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        fake.setAurral(state: "ready")
        let (model, store, d, _) = try await TVHubMoveTests().directTV(fake)
        #expect(try await model.connectHub(tvHubForm) == .moved)
        #expect(model.aurral.isThroughHub)
        await model.discover.refresh(force: true)
        #expect(model.discover.phase == .loaded)
        #expect(model.discoverHubState == nil)
        #expect(aurralCallsCarryTheBearer(fake))

        let relaunched = TVModel(store: store, transport: fake, defaults: d)
        #expect(relaunched.hubMode != nil)
        #expect(await tvEventually { relaunched.aurral.isThroughHub })
        await relaunched.discover.refresh(force: true)
        #expect(relaunched.discover.phase == .loaded)
        #expect(relaunched.discoverHubState == nil)
        #expect(aurralCallsCarryTheBearer(fake))
    }

    /// Aurral not set up for this user on the server: nothing is sent to `/hub/aurral`, and Discover says to set it up
    /// there (never "Connect Aurral in Settings", which has no form in this mode, and never a bare error).
    @Test func notReadySaysSetItUpThere() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        let model = TVModel(store: tvHubStore(), transport: fake, defaults: tvHubDefaults())
        #expect(try await model.connectHub(tvHubForm) == .signedIn)
        #expect(!model.aurral.isThroughHub && !model.discover.isActive)
        #expect(model.discoverHubState == .setUpThere)
        #expect(model.hubAurralRowState == .notSetUp)
        #expect(!fake.hubCalls.contains { $0.hasPrefix("GET /hub/aurral") || $0.hasPrefix("POST /hub/aurral") })
    }

    /// Ready on the server, but the server's Aurral sign-in is refused: Discover's sign-in-again words say to set it up
    /// on the server (Settings has no Aurral form in this mode).
    @Test func refusedSaysSetItUpThere() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        fake.setAurral(state: "ready", refuses: true)
        let model = TVModel(store: tvHubStore(), transport: fake, defaults: tvHubDefaults())
        #expect(try await model.connectHub(tvHubForm) == .signedIn)
        await model.discover.refresh(force: true)
        #expect(await tvEventually { model.aurral.state == .needsSignIn })
        #expect(model.discover.needsSignInOnly)
        #expect(model.discoverSignInAgainLine == TVHubCopy.setUpThere)
        #expect(model.discoverSignInAgainTitle == TVDiscoverCopy.notConnectedTitle)
        #expect(model.hubAurralRowState == .signInRefused)   // Settings' row: "Set this up on your Magpie server."
    }

    /// A relaunch before the account answer is in: Discover waits; an answer that can't be read says Discover isn't
    /// answering (never "set it up"), and reading it again brings Aurral back.
    @Test func aRelaunchWaitsForTheAccountAnswer() async throws {
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: .init(songs: TVFakeHub.songs))
        fake.setAurral(state: "ready")
        let store = tvHubStore(), d = tvHubDefaults()
        let first = TVModel(store: store, transport: fake, defaults: d)
        _ = try await first.connectHub(tvHubForm)
        let relaunched = TVModel(store: store, transport: fake, defaults: d)
        #expect(relaunched.discoverHubState == .waiting || relaunched.aurral.isThroughHub)
        #expect(await tvEventually { relaunched.discoverHubState == nil })

        fake.setAccountFails(true)
        let offline = TVModel(store: store, transport: fake, defaults: d)
        #expect(offline.discoverHubState == .waiting)
        #expect(await tvEventually { offline.discoverHubState == .unreachable })
        fake.setAccountFails(false)
        await offline.refreshHub()
        #expect(offline.discoverHubState == nil && offline.aurral.isThroughHub)
    }

    /// Playlists' Yours is the music library's own user through the server (its account answer's upstream name), not
    /// the Magpie username, as Discover's owner already is.
    @Test func yoursIsTheLibrarysOwnUser() async throws {
        var library = TVFakeHub.Library(songs: TVFakeHub.songs)
        library.playlists = [("p1", "Road Trip", "jordan-music"), ("p2", "Someone's", "sam")]
        let fake = TVFakeHub(direct: .init(songs: TVFakeHub.songs), hub: library)
        fake.setNavidrome(state: "ready", username: "jordan-music")
        let model = TVModel(store: tvHubStore(), transport: fake, defaults: tvHubDefaults())
        #expect(try await model.connectHub(tvHubForm) == .signedIn)
        #expect(model.playlistOwnerName == "jordan-music")
        let all = try #require(try await model.client?.playlists())
        #expect(TVPlaylistShow.yours.filter(all, username: model.playlistOwnerName).map(\.id) == ["p1"])
    }
}
