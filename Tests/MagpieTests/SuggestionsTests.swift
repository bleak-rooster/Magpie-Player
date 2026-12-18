import AudioMuseKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
import Testing
@testable import Magpie

/// Round 41 A3 (owner, 2026-12-16; plan decisions 7–13, 28–30; D608–D612): the songs suggested under a playlist, against
/// fake AudioMuse-AI and library servers only.
@MainActor @Suite(.serialized) struct SuggestionsTests {
    let rig = SuggestionsRig()

    /// A playlist of `s1…s3` and 40 other songs AudioMuse-AI knows: four full sets.
    func setUp(similar: ClosedRange<Int> = 10...60) async throws -> (AppModel, Playlist, SuggestionEntry) {
        let model = try await rig.signedIn()
        let playlist = rig.playlist("pl1", songs: ["s1", "s2", "s3"])
        rig.similar(SuggestionsRig.ids(similar), of: ["s1", "s2", "s3"])
        return (model, playlist, model.suggestionEntry(for: playlist.id))
    }

    func start(_ model: AppModel, _ playlist: Playlist, songs: [String] = ["s1", "s2", "s3"]) async -> SuggestionEntry {
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(songs))
        let entry = model.suggestionEntry(for: playlist.id)
        await entry.settle()
        return entry
    }

    @Test func nothingIsAskedUntilTheSectionShows() async throws {
        let (model, playlist, entry) = try await setUp()
        // Opening the playlist's page reads the page and nothing else.
        _ = try await model.readPlaylistPage(id: playlist.id)
        #expect(rig.am.requests.isEmpty && entry.phase == .idle)
        #expect(rig.songReads == 0)
        // The section showing is what starts it.
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]))
        await entry.settle()
        #expect(entry.phase == .ready && entry.songs.count == 8)
        #expect(rig.am.calls.contains { $0.hasPrefix("GET api/similar_tracks") })
    }

    @Test func fourthPressReturnsToTheFirstAndQuickPressesLoseNone() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let first = entry.songs.map(\.id)
        #expect(first.count == 8 && entry.canRefresh)
        // Two quick presses move two sets: neither is lost.
        entry.newSongs(); entry.newSongs()
        await entry.settle()
        let third = entry.songs.map(\.id)
        entry.newSongs()
        await entry.settle()
        let fourth = entry.songs.map(\.id)
        #expect(Set(first + third + fourth).count == 24, "three different sets")
        // The fourth press (counting the two quick ones) is back at the first, in the same order.
        entry.newSongs()
        await entry.settle()
        #expect(entry.songs.map(\.id) == first)
        // And three more presses from there make the cycle again.
        for _ in 0..<4 { entry.newSongs() }
        await entry.settle()
        #expect(entry.songs.map(\.id) == first)
    }

    @Test func aurralCopiesAreNeverSuggestedOrSeeds() async throws {
        let (model, playlist, _) = try await setUp()
        // The app's own knowledge of Aurral's copies: s10…s14 are copies; so is the playlist's own s3.
        model.discover.aurralSongIds = Set(SuggestionsRig.ids(10...14)).union(["s3"])
        let entry = await start(model, playlist)
        let all = (0..<4).flatMap { _ -> [String] in
            let ids = entry.songs.map(\.id); entry.newSongs(); return ids
        }
        #expect(!all.isEmpty && Set(all).isDisjoint(with: model.discover.aurralSongIds))
        // s3 never seeded: AudioMuse-AI was asked about s1 and s2 only.
        let asked = rig.am.calls.filter { $0.contains("item_id=") }.compactMap { $0.components(separatedBy: "item_id=").last?.components(separatedBy: "&").first }
        #expect(Set(asked) == ["s1", "s2"])
    }

    @Test func aTakenOutSongNeverComesBack() async throws {
        let (model, playlist, _) = try await setUp()
        rig.gone = ["s10", "s11"]
        let entry = await start(model, playlist)
        for _ in 0..<4 { #expect(Set(entry.songs.map(\.id)).isDisjoint(with: rig.gone)); entry.newSongs(); await entry.settle() }
        #expect(entry.phase == .ready)
    }

    @Test func oneUnknownSeedIsNoFailure() async throws {
        let model = try await rig.signedIn()
        let playlist = rig.playlist("pl1", songs: ["s1", "s2", "s3"])
        rig.similar(SuggestionsRig.ids(10...60), of: ["s1"])   // s2 and s3: it hasn't heard them
        let entry = await start(model, playlist)
        #expect(entry.phase == .ready && !entry.songs.isEmpty)
        #expect(model.audioMuseState.finding == .listening)
        // Every seed unknown is an answer too: nothing to suggest, said as such.
        let rig2 = SuggestionsRig()
        let m = try await rig2.signedIn()
        let p = rig2.playlist("pl1", songs: ["s1", "s2"])
        _ = await m.startSuggestions(for: p, songs: rig2.songs(["s1", "s2"]))
        let e = m.suggestionEntry(for: "pl1")
        await e.settle()
        #expect(e.phase == .none)
    }

    @Test func anOutageIsNotNoSuggestions() async throws {
        let (model, playlist, _) = try await setUp()
        // The reads fail as an outage does (the sign-in, shared and waited on for 30 s after a failure, is fine).
        rig.am.override { r in
            if r.url?.path.hasSuffix("/api/similar_tracks") == true, r.url?.query != nil { throw URLError(.notConnectedToInternet) }
            return nil
        }
        let entry = await start(model, playlist)
        #expect(entry.phase == .failed)
        // Try again works once it is back.
        rig.am.override(nil)
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]), retry: true)
        await entry.settle()
        #expect(entry.phase == .ready)
    }

    @Test func notReadyIsFailedAndReportedAndSignedOutHasAWayOn() async throws {
        let (model, playlist, _) = try await setUp()
        rig.am.setStatus(503)
        let entry = await start(model, playlist)
        #expect(entry.phase == .failed && model.audioMuseState.finding == .notListenedYet)
        // A refused password: signed out, with Open Settings to go on.
        let rig2 = SuggestionsRig()
        let m = try await rig2.signedIn()
        let p = rig2.playlist("pl1", songs: ["s1"])
        rig2.similar(["s9"], of: ["s1"])
        try rig2.store.save(AudioMuseConnection(base: SuggestionsRig.muse, username: "jordan", password: "wrong"))
        m.readAudioMuseConnection()
        _ = await m.startSuggestions(for: p, songs: rig2.songs(["s1"]))
        let e = m.suggestionEntry(for: "pl1")
        await e.settle()
        #expect(e.phase == .signedOut)
    }

    @Test func aFailedLookupIsNotAMissingSong() async throws {
        let (model, playlist, _) = try await setUp()
        rig.broken.withLock { $0 = true }
        let entry = await start(model, playlist)
        #expect(entry.phase == .failed, "the library didn't answer: not 'no suggestions'")
        rig.broken.withLock { $0 = false }
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]), retry: true)
        await entry.settle()
        #expect(entry.phase == .ready && entry.songs.count == 8)
    }

    @Test func leavingStopsWhatIsOnItsWayWithoutAnError() async throws {
        let (model, playlist, _) = try await setUp()
        rig.am.override { _ in try await Task.sleep(for: .seconds(30)); return nil }
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]))
        let entry = model.suggestionEntry(for: playlist.id)
        #expect(entry.phase == .loading)
        entry.stop()
        await entry.settle()
        #expect(entry.phase == .idle, "a cut-short load is no failure and is never shown")
        #expect(model.audioMuseState.finding == .listening)
        let asked = rig.am.requests.count
        for _ in 0..<5 { await Task.yield() }
        #expect(rig.am.requests.count == asked, "nothing more is sent after leaving")
    }

    @Test func atMostTwoAtOnceOverAllPaths() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        for _ in 0..<4 { entry.newSongs() }
        await entry.settle()
        #expect(rig.route.mostAtOnce <= 2 && rig.route.mostAtOnce >= 1, "most at once: \(rig.route.mostAtOnce)")
    }

    @Test func reloadAfterAddKeepsTheSets() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let before = entry.songs.map(\.id)
        let added = try #require(before.first)
        #expect(await model.addSuggestion(entry.songs[0], to: playlist, in: entry) == nil)
        await entry.settle()
        #expect(rig.server.list("pl1")?.songs.last == added)
        // The added song left the set; the next unused one took its place; the set is still eight.
        #expect(!entry.songs.map(\.id).contains(added) && entry.songs.count == 8)
        #expect(Array(entry.songs.map(\.id).dropFirst()) == Array(before.dropFirst()), "it took the added song's place; the others stayed")
        let asks = rig.am.requests.count
        // The page re-reads (the revision moved) and the section starts again: nothing is rebuilt or asked.
        let shown = entry.songs.map(\.id)
        _ = await model.startSuggestions(for: Playlist(id: "pl1", name: "Road pl1", songCount: 4, duration: 0, owner: "admin"),
                                         songs: rig.songs(["s1", "s2", "s3", added]))
        await entry.settle()
        #expect(entry.songs.map(\.id) == shown && rig.am.requests.count == asks)
        // Pull to refresh makes new ones.
        model.forgetSuggestions(for: "pl1")
        #expect(entry.phase == .idle)
    }

    @Test func addSentOnceAfterConfirming() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let song = try #require(entry.songs.first)
        // Two presses of Add while one is under way: one add, one send.
        async let one = model.addSuggestion(song, to: playlist, in: entry)
        async let two = model.addSuggestion(song, to: playlist, in: entry)
        _ = await (one, two)
        #expect(rig.sent("/rest/updatePlaylist") == 1)
        #expect(rig.server.list("pl1")?.songs.filter { $0 == song.id }.count == 1)
        #expect(entry.addingId == nil)
    }

    @Test func aFailedAddSaysWhyAndKeepsTheSong() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let song = try #require(entry.songs.first)
        rig.server.put("pl1", .init(name: "Road pl1", owner: "admin", readonly: true, songs: ["s1", "s2", "s3"]))
        let message = await model.addSuggestion(song, to: playlist, in: entry)
        #expect(message != nil)
        #expect(entry.songs.contains(song) && entry.addingId == nil)
    }

    /// Every song shown in the four sets.
    func everyShown(_ entry: SuggestionEntry) async -> Set<String> {
        var all = Set<String>()
        for _ in 0..<4 { all.formUnion(entry.songs.map(\.id)); entry.newSongs(); await entry.settle() }
        return all
    }

    @Test func aSetIsOneReadNotEight() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        #expect(entry.songs.count == 8)
        // The playlist's places, the first set, and the one ahead: three reads, never one per song.
        #expect(rig.songReads == 3, "reads: \(rig.songReads)")
    }

    @Test func twoLibrariesOnlySuggestFromThePlaylistsOwn() async throws {
        let (model, playlist, _) = try await setUp()
        let scope = try #require(model.navidromeScope)
        model.appDefaults.set([1, 2], forKey: AppModel.musicFoldersKey(scope))
        for id in SuggestionsRig.ids(10...35) { rig.places.withLock { $0[id] = .init(library: 2, root: "/music/other", path: "") } }
        let entry = await start(model, playlist)
        let all = await everyShown(entry)
        #expect(!all.isEmpty && all.isDisjoint(with: Set(SuggestionsRig.ids(10...35))), "none from the other library")
        #expect(all.contains { Int($0.dropFirst()) ?? 0 > 35 })
    }

    @Test func aurralsFolderInsideTheMainLibraryIsNeverSuggestedOrASeed() async throws {
        let (model, playlist, _) = try await setUp()
        for id in SuggestionsRig.ids(10...30) { rig.places.withLock { $0[id] = .init(path: "_flows/Daily/\(id).mp3") } }
        rig.places.withLock { $0["s3"] = .init(path: "_playlists/Mix/s3.mp3") }
        let entry = await start(model, playlist)
        let all = await everyShown(entry)
        #expect(!all.isEmpty && all.isDisjoint(with: Set(SuggestionsRig.ids(10...30))))
        let asked = rig.am.calls.filter { $0.contains("item_id=") }.compactMap { $0.components(separatedBy: "item_id=").last?.components(separatedBy: "&").first }
        #expect(Set(asked) == ["s1", "s2"], "an Aurral copy in the playlist never seeds")
    }

    @Test func aSongWhosePlaceIsNotKnownCountsAsAurrals() async throws {
        let (model, playlist, _) = try await setUp()
        // No library folder and a relative path: it could be anywhere, Aurral's folder included.
        for id in SuggestionsRig.ids(10...30) { rig.places.withLock { $0[id] = .init(root: nil, path: "X/\(id).mp3") } }
        let entry = await start(model, playlist)
        let all = await everyShown(entry)
        #expect(!all.isEmpty && all.isDisjoint(with: Set(SuggestionsRig.ids(10...30))))
    }

    @Test func aCountOfZeroLibrariesIsUnknownNotOne() async throws {
        let (model, playlist, _) = try await setUp()
        // The folders were never read (count 0): a song must name a library the playlist's own songs come from.
        #expect(model.knownMusicFolderIds == nil)
        for id in SuggestionsRig.ids(10...35) { rig.places.withLock { $0[id] = .init(library: 2, root: "/music/other", path: "") } }
        let entry = await start(model, playlist)
        let all = await everyShown(entry)
        #expect(!all.isEmpty && all.isDisjoint(with: Set(SuggestionsRig.ids(10...35))))
        let rule = SuggestionLibraryRule(listed: nil, separate: [], libraryCount: 0, own: [1])
        #expect(rule.allows(libraryId: 1) && !rule.allows(libraryId: 2) && !rule.allows(libraryId: nil))
        #expect(!SuggestionLibraryRule(listed: nil, separate: [], libraryCount: 0, own: []).allows(libraryId: 1))
    }

    @Test func aFindsLibraryIsNeverSuggestedFrom() async throws {
        let (model, playlist, _) = try await setUp()
        let scope = try #require(model.navidromeScope)
        model.appDefaults.set(5, forKey: AppModel.findsLibraryKey(scope))
        model.appDefaults.set([1, 5], forKey: AppModel.musicFoldersKey(scope))
        for id in SuggestionsRig.ids(10...30) { rig.places.withLock { $0[id] = .init(library: 5, root: "/music/samples", path: "") } }
        let entry = await start(model, playlist)
        let all = await everyShown(entry)
        #expect(!all.isEmpty && all.isDisjoint(with: Set(SuggestionsRig.ids(10...30))))
    }

    @Test func aLongPlaylistsSeedIsReadBeforeItSeeds() async throws {
        let model = try await rig.signedIn()
        let ids = SuggestionsRig.ids(100...260)   // 161 songs: those from the 101st on are read only when they would seed
        let playlist = rig.playlist("long", songs: ids)
        let flows = Set(ids[101..<159])
        for id in flows { rig.places.withLock { $0[id] = .init(path: "_flows/Daily/\(id).mp3") } }
        rig.similar(SuggestionsRig.ids(10...60), of: ids)
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(ids))
        let entry = model.suggestionEntry(for: "long")
        await entry.settle()
        let asked = Set(rig.am.calls.filter { $0.contains("item_id=") }.compactMap { $0.components(separatedBy: "item_id=").last?.components(separatedBy: "&").first })
        #expect(!asked.isEmpty && asked.isDisjoint(with: flows), "a seed in Aurral's folder is dropped: \(asked.intersection(flows))")
        #expect(entry.phase == .ready)
    }

    // MARK: - Review fix round 1

    @Test func theLibraryChoiceIsPartOfTheKeyAndAnOldLoadIsDropped() async throws {
        let (model, playlist, _) = try await setUp()
        let scope = try #require(model.navidromeScope)
        let before = model.suggestionEntry(for: playlist.id)
        rig.am.override { _ in try await Task.sleep(for: .seconds(30)); return nil }
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]))
        #expect(before.phase == .loading)
        model.appDefaults.set([1, 2], forKey: AppModel.musicFoldersKey(scope))   // the choice of libraries moved
        let after = model.suggestionEntry(for: playlist.id)
        #expect(after !== before, "sets built under another choice are not shown")
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]))
        #expect(before.phase == .idle, "a load in flight under the old choice is dropped")
        after.stop()
        before.stop()
    }

    @Test func aSongAddedElsewhereLeavesTheSetsAndIsNeverAddedTwice() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let shown = entry.songs.map(\.id)
        let elsewhere = try #require(shown.first)
        rig.server.put("pl1", .init(name: "Road pl1", owner: "admin", readonly: false, songs: ["s1", "s2", "s3", elsewhere]))
        // The page re-reads with the song in it: it leaves its set, the next unused one takes its place, the rest keep order.
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3", elsewhere]))
        await entry.settle()
        #expect(!entry.songs.map(\.id).contains(elsewhere) && entry.songs.count == 8)
        #expect(Array(entry.songs.map(\.id).dropFirst()) == Array(shown.dropFirst()))
        // And a + on one that got in meanwhile (the page not yet re-read) sends nothing and says so truly.
        let second = try #require(entry.songs.first)
        rig.server.put("pl1", .init(name: "Road pl1", owner: "admin", readonly: false, songs: ["s1", "s2", "s3", elsewhere, second.id]))
        let message = await model.addSuggestion(second, to: playlist, in: entry)
        #expect(message == PlaylistCopy.alreadyIn(playlist.name))
        #expect(rig.sent("/rest/updatePlaylist") == 0, "nothing was sent")
        await entry.settle()
        #expect(!entry.songs.contains(second))
    }

    // MARK: - Round 43 (owner, 2026-12-18; D695): an added song leaves, and its place goes to one the playlist hasn't

    /// Every song in the four sets (the cycle walked round and back to where it was).
    func allSets(_ entry: SuggestionEntry) async -> [String] {
        var all: [String] = []
        for _ in 0..<4 { all += entry.songs.map(\.id); entry.newSongs(); await entry.settle() }
        return all
    }

    @Test func anAddsReplacementIsNeverOneThePlaylistHoldsNow() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let before = entry.songs.map(\.id)
        let added = try #require(before.first)
        // Elsewhere, since the sets were made (the page not yet read again): the songs next in line went in (each seed's
        // answer is 40 songs, s10…s49: four sets and a reserve of s42…s49, so s46… are left to take the place).
        let elsewhere = SuggestionsRig.ids(42...45)
        rig.server.put("pl1", .init(name: "Road pl1", owner: "admin", readonly: false, songs: ["s1", "s2", "s3"] + elsewhere))
        #expect(await model.addSuggestion(entry.songs[0], to: playlist, in: entry) == nil)
        await entry.settle()
        let now = Set(try #require(rig.server.list("pl1")).songs)
        #expect(now.contains(added) && entry.songs.count == 8)
        #expect(!entry.songs.contains { now.contains($0.id) }, "shown: \(entry.songs.map(\.id))")
        #expect(Array(entry.songs.map(\.id).dropFirst()) == Array(before.dropFirst()), "it took the added song's place")
        // Nor in any set still to come.
        #expect(!(await allSets(entry)).contains { now.contains($0) })
    }

    @Test func anotherCopyOfASuggestionInThePlaylistLeavesTheSets() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let shown = entry.songs
        let twin = try #require(shown.first)
        // The page reads again holding the same song under another id (a second copy in the library).
        let copy = Song(id: "copy", title: twin.title, artist: twin.artist, album: "Another Album", duration: 200)
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]) + [copy])
        await entry.settle()
        #expect(!entry.songs.contains(twin) && entry.songs.count == 8, "shown: \(entry.songs.map(\.id))")
        #expect(!(await allSets(entry)).contains(twin.id))
    }

    @Test func aReplacementNotFoundAfterAnAddIsFoundWhenThePageReadsAgain() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let added = try #require(entry.songs.first)
        // The library's song read is down when the add lands: the added song leaves, its replacement can't be found yet.
        rig.broken.withLock { $0 = true }
        #expect(await model.addSuggestion(added, to: playlist, in: entry) == nil)
        await entry.settle()
        #expect(!entry.songs.contains(added))
        rig.broken.withLock { $0 = false }
        // The page reads again after the add (the revision moved): the gap is filled.
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3", added.id]))
        await entry.settle()
        #expect(entry.songs.count == 8 && !entry.songs.contains(added), "shown: \(entry.songs.map(\.id))")
    }

    @Test func aPlaylistChangedWhileTheSetsAreMadeIsLeftOutOfThem() async throws {
        let (model, playlist, _) = try await setUp()
        let hold = OSAllocatedUnfairLock(initialState: true)
        rig.am.override { _ in
            let deadline = ContinuousClock.now + .seconds(20)   // held until the test lets go
            while hold.withLock({ $0 }), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            return nil
        }
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]))
        let entry = model.suggestionEntry(for: playlist.id)
        #expect(entry.phase == .loading)
        // Meanwhile the playlist gained the songs that would be shown first; the page reads again.
        let gained = SuggestionsRig.ids(10...17)
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"] + gained))
        hold.withLock { $0 = false }
        await entry.settle()
        #expect(entry.phase == .ready && entry.songs.count == 8)
        #expect(!(await allSets(entry)).contains { gained.contains($0) })
    }

    /// The section starts again (and so reconciles) when the playlist's songs change, not only their count: an add here
    /// and a removal elsewhere leave the count as it was.
    @Test func theSectionStartsAgainWhenTheSongsChangeNotOnlyTheirCount() async throws {
        let (model, playlist, entry) = try await setUp()
        func key(_ ids: [String]) -> SuggestedSongs.Start {
            SuggestedSongs.start(entry: entry, offered: model.suggestionsOffered, songs: rig.songs(ids))
        }
        #expect(key(["s1", "s2", "s3"]) == key(["s1", "s2", "s3"]))
        #expect(key(["s1", "s2", "s3"]) != key(["s1", "s3", "s10"]), "one removed elsewhere, one added here")
        _ = playlist
    }

    @Test func aFailedReadOfThePlaylistsFileIsNotAnUnprovenPlaylist() async throws {
        let (model, playlist, _) = try await setUp()
        rig.nativeBroken.withLock { $0 = true }
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]))
        let entry = model.suggestionEntry(for: playlist.id)
        #expect(entry.phase == .failed, "couldn't read: Try again")
        // Not proven (Aurral's path) stays hidden: nothing to try again.
        rig.nativeBroken.withLock { $0 = false }
        rig.playlist("flow", songs: ["s1"], path: "/music/_playlists/Daily.m3u")
        _ = await model.startSuggestions(for: rig.songs(["s1"]).isEmpty ? playlist : Playlist(id: "flow", name: "Road flow", songCount: 1, duration: 0, owner: "admin"),
                                         songs: rig.songs(["s1"]))
        #expect(model.suggestionEntry(for: "flow").phase == .idle)
        // Try again works once it can be read.
        _ = await model.startSuggestions(for: playlist, songs: rig.songs(["s1", "s2", "s3"]), retry: true)
        await entry.settle()
        #expect(entry.phase == .ready)
    }

    @Test func newSongsThatFailsSaysSoAndKeepsTheSet() async throws {
        let (model, playlist, _) = try await setUp()
        let entry = await start(model, playlist)
        let first = try #require(entry.songs.first)
        // An added song's replacement can't be found while the library is down: it is met again when its set is shown.
        rig.broken.withLock { $0 = true }
        entry.took(first.id)
        await entry.settle()
        for _ in 0..<3 { entry.newSongs(); await entry.settle() }   // the other three sets were found already
        let shown = entry.songs.map(\.id)
        entry.newSongs()   // back to the first set, whose replacement needs the library
        await entry.settle()
        #expect(entry.refreshFailed && entry.phase == .ready && entry.songs.map(\.id) == shown, "said so, set kept")
        rig.broken.withLock { $0 = false }
        entry.newSongs()   // Try again
        await entry.settle()
        #expect(!entry.refreshFailed && entry.songs.map(\.id) != shown)
    }

    @Test func severalLibrariesWithNoneOfThePlaylistsOwnRefuse() {
        #expect(!SuggestionLibraryRule(listed: nil, separate: [], libraryCount: 3, own: []).allows(libraryId: 1))
        #expect(SuggestionLibraryRule(listed: nil, separate: [], libraryCount: 1, own: []).allows(libraryId: 1))
    }

    @Test func aReadThatNeverAnswersGivesItsPlaceBack() async throws {
        let gate = WorkGate(limit: 1, timeout: .milliseconds(150))
        let hung = Task { try await gate.run { try await Task.sleep(for: .seconds(3600)) } }
        let answered = OSAllocatedUnfairLock(initialState: false)
        let next = Task { _ = try await gate.run { 1 }; answered.withLock { $0 = true } }
        let freed = await eventually(5) { answered.withLock { $0 } }
        hung.cancel(); next.cancel()
        #expect(freed, "the hung read was let go after its limit")
    }

    @Test func smartPlaylistHasNoPlus() async throws {
        let model = try await rig.signedIn()
        let smart = rig.playlist("smart", songs: ["s1"], readonly: true)
        #expect(!SuggestionSection.showsPlus(editable: model.canEdit(smart), source: .server, fromPhone: false))
        // The plus is there only on the user's own, on the server's page.
        let own = rig.playlist("own", songs: ["s1"])
        #expect(SuggestionSection.showsPlus(editable: model.canEdit(own), source: .server, fromPhone: false))
        #expect(!SuggestionSection.showsPlus(editable: true, source: .phone, fromPhone: false))
        #expect(!SuggestionSection.showsPlus(editable: true, source: .server, fromPhone: true))
    }

    @Test func othersPlaylistHasNoPlus() async throws {
        let (model, _, _) = try await setUp()
        let others = rig.playlist("theirs", songs: ["s1", "s2"], owner: "sam")
        #expect(!model.canEdit(others))
        #expect(!SuggestionSection.showsPlus(editable: model.canEdit(others), source: .server, fromPhone: false))
        // The rows still play: suggestions are still found for it.
        rig.similar(SuggestionsRig.ids(10...60), of: ["s1", "s2"])
        _ = await model.startSuggestions(for: others, songs: rig.songs(["s1", "s2"]))
        let entry = model.suggestionEntry(for: "theirs")
        await entry.settle()
        #expect(entry.phase == .ready && entry.songs.count == 8)
        // An add refused in the model too: nothing is sent.
        let message = await model.addSuggestion(entry.songs[0], to: others, in: entry)
        #expect(message == PlaylistEditError.notYours.message)
        #expect(rig.sent("/rest/updatePlaylist") == 0)
    }

    @Test func libraryRuleDecidesOnKnownLibraries() {
        let rule = SuggestionLibraryRule(listed: [1, 2], separate: [9], libraryCount: 3, own: [1])
        #expect(rule.allows(libraryId: 1))
        #expect(!rule.allows(libraryId: 2), "not one of the playlist's own songs' libraries")
        #expect(!rule.allows(libraryId: 9) && !rule.allows(libraryId: 3))
        #expect(rule.allows(libraryId: nil), "unknown: the app's own knowledge of finds and Aurral's copies decides")
        #expect(SuggestionLibraryRule(listed: nil, separate: [], libraryCount: 1, own: []).allows(libraryId: 5))
    }
}
