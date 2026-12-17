import AudioMuseKit
import Foundation
import MagpieCore
import MagpieTestSupport
import Observation
import os
import Testing
@testable import Magpie

/// Round 41 A3 (owner, 2026-12-16; plan decisions 14, 15, 29, 30; D609, D612, D613): the smart playlist made from a song.
@MainActor @Suite(.serialized) struct SmartPlaylistTests {
    let rig = SuggestionsRig()

    func made(length: Int? = nil, similar: ClosedRange<Int> = 10...60) async throws -> (AppModel, SmartPlaylistMaker) {
        let model = try await rig.signedIn()
        if let length { model.suggestionsState.smartLength = length }
        rig.similar(SuggestionsRig.ids(similar), of: ["s1"])
        let maker = model.makeSmartPlaylist(from: rig.songs(["s1"])[0])
        await maker.make()
        return (model, maker)
    }

    @Test func seedIsFirst() async throws {
        let (_, maker) = try await made()
        guard case .ready(let songs) = maker.phase else { Issue.record("\(maker.phase)"); return }
        #expect(songs.first?.id == "s1" && songs.count == 25, "the starting song, then 24 like it")
        #expect(Set(songs.map(\.id)).count == 25)
        // One request, n = min(200, 2 × length + 20), in AudioMuse-AI's own order.
        let reads = rig.am.calls.filter { $0.hasPrefix("GET api/similar_tracks") }
        #expect(reads.count == 1 && reads[0].contains("n=70") && reads[0].contains("radius_similarity=true"), "\(reads)")
    }

    @Test func lengthComesFromSettingsAndAShortAnswerSaysSo() async throws {
        let (_, maker) = try await made(length: 10)
        guard case .ready(let songs) = maker.phase else { Issue.record("\(maker.phase)"); return }
        #expect(songs.count == 10)
        // Fewer fit than asked: as many as there are; the count says so.
        let (_, short) = try await SmartPlaylistTests().made(similar: 10...14)
        guard case .ready(let few) = short.phase else { Issue.record("\(short.phase)"); return }
        #expect(few.count == 6 && short.countLine == "6 songs, all that fit")
        #expect(maker.countLine == "10 songs")
        // A bad saved value reads as 25.
        #expect(SimilarMix.length(saved: "x") == 25 && SimilarMix.length(saved: 13) == 25 && SimilarMix.length(saved: 40) == 40)
    }

    @Test func lengthIsObservedAndRemembered() async throws {
        let model = try await rig.signedIn()
        #expect(model.suggestionsState.smartLength == 25)
        // The state the page reads is an observed property, not UserDefaults read in a body (today's sheet bug).
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = model.suggestionsState.smartLength } onChange: { changed.withLock { $0 = true } }
        model.suggestionsState.smartLength = 40
        #expect(changed.withLock { $0 })
        #expect(rig.defaults.object(forKey: "magpie.smartPlaylist.length") as? Int == 40)
        model.suggestionsState.smartLength = 41   // not a step of 5: kept at 25
        #expect(model.suggestionsState.smartLength == 25)
    }

    @Test func hiddenForFindsAndAurralCopies() async throws {
        let model = try await rig.signedIn()
        let song = rig.songs(["s1"])[0]
        #expect(model.smartPlaylistAvailable(for: song))
        model.discover.aurralSongIds = ["s1"]
        #expect(!model.smartPlaylistAvailable(for: song), "an Aurral copy")
        model.discover.aurralSongIds = []
        model.findsIdentity.set(libraryId: 5, songIds: ["s1"])
        #expect(!model.smartPlaylistAvailable(for: song), "a find")
        model.findsIdentity.set(libraryId: nil, songIds: nil)
        #expect(!model.smartPlaylistAvailable(for: rig.songs(["magpie.local:album|x|y"])[0]), "a phone-only song")
        // Not connected: hidden. Offline: hidden.
        let bare = SuggestionsRig()
        let model2 = try await bare.signedIn(connected: false)
        #expect(!model2.smartPlaylistAvailable(for: song))
        model.setOfflineMode(on: true)
        #expect(!model.smartPlaylistAvailable(for: song))
    }

    @Test func outagesAndEmptyAnswersHaveWords() async throws {
        let model = try await rig.signedIn()
        // AudioMuse-AI doesn't know the song: an answer, "couldn't find songs like this yet".
        var maker = model.makeSmartPlaylist(from: rig.songs(["s1"])[0])
        await maker.make()
        #expect(maker.phase == .none)
        // An outage is failed (Try again), never "none".
        rig.am.override { _ in throw URLError(.notConnectedToInternet) }
        maker = model.makeSmartPlaylist(from: rig.songs(["s1"])[0])
        await maker.make()
        #expect(maker.phase == .failed)
        rig.am.override(nil)
        rig.similar(SuggestionsRig.ids(10...60), of: ["s1"])
        await maker.make()
        #expect(maker.phase != .failed && maker.phase != .none)
        // A lookup that fails is failed too.
        rig.broken.withLock { $0 = true }
        await maker.make()
        #expect(maker.phase == .failed)
        rig.broken.withLock { $0 = false }
        // Signed out has Open Settings.
        try rig.store.save(AudioMuseConnection(base: SuggestionsRig.muse, username: "jordan", password: "wrong"))
        model.readAudioMuseConnection()
        maker = model.makeSmartPlaylist(from: rig.songs(["s1"])[0])
        await maker.make()
        #expect(maker.phase == .signedOut)
    }

    @Test func onlyFromTheStartingSongsLibraryAndNeverAurralsFolders() async throws {
        let model = try await rig.signedIn()
        let scope = try #require(model.navidromeScope)
        model.appDefaults.set([1, 2], forKey: AppModel.musicFoldersKey(scope))
        for id in SuggestionsRig.ids(10...30) { rig.places.withLock { $0[id] = .init(library: 2, root: "/music/other", path: "") } }
        for id in SuggestionsRig.ids(31...40) { rig.places.withLock { $0[id] = .init(path: "_flows/Daily/\(id).mp3") } }
        rig.similar(SuggestionsRig.ids(10...90), of: ["s1"])
        let maker = model.makeSmartPlaylist(from: rig.songs(["s1"])[0])
        await maker.make()
        guard case .ready(let songs) = maker.phase else { Issue.record("\(maker.phase)"); return }
        let ids = Set(songs.map(\.id))
        #expect(ids.isDisjoint(with: Set(SuggestionsRig.ids(10...40))) && songs.count == 25 && songs[0].id == "s1")
        // The starting song itself in Aurral's folder: nothing to offer.
        rig.places.withLock { $0["s1"] = .init(path: "_playlists/Mix/s1.mp3") }
        let barred = model.makeSmartPlaylist(from: rig.songs(["s1"])[0])
        await barred.make()
        #expect(barred.phase == .none)
    }

    @Test func saveSendsOnce() async throws {
        let (_, maker) = try await made()
        #expect(maker.name == "Like Title s1")
        async let a: Void = maker.save()
        async let b: Void = maker.save()
        _ = await (a, b)
        #expect(maker.saved == "Like Title s1")
        #expect(rig.sent("/rest/createPlaylist") == 1)
        await maker.save()   // after it, the button is the saved line: nothing more is sent
        #expect(rig.sent("/rest/createPlaylist") == 1)
        let ids = rig.server.list("new1")?.songs ?? []
        #expect(ids.first == "s1" && ids.count == 25)
    }

    @Test func aLostAnswerIsReadBackBeforeASecondSend() async throws {
        let (_, maker) = try await made()
        // The answer is lost after the playlist was made, and the playlists can't be read back either.
        rig.server.loseNextReply(to: "createPlaylist")
        rig.readsAllowed.withLock { $0 = 1 }   // the one before the send
        await maker.save()
        #expect(maker.saved == nil && maker.saveNotice == SmartPlaylistCopy.saveUnknown)
        // Save again while still unreadable: nothing is sent.
        await maker.save()
        #expect(rig.sent("/rest/createPlaylist") == 1)
        #expect(maker.saved == nil)
        // Readable again: it is read back, found, and saved without a second send.
        rig.readsAllowed.withLock { $0 = nil }
        await maker.save()
        #expect(maker.saved == "Like Title s1")
        #expect(rig.sent("/rest/createPlaylist") == 1)
    }

    @Test func aLostAnswerThatNeverArrivedMayBeSentAgain() async throws {
        let (_, maker) = try await made()
        rig.server.dropNext("createPlaylist")   // never arrived; reading back shows it
        await maker.save()
        #expect(maker.saved == nil)
        await maker.save()
        #expect(maker.saved == "Like Title s1")
        #expect(rig.server.ids.count == 1)
    }
}
