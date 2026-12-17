import AudioMuseKit
import CarPlay
import Foundation
import MagpieCore
import MagpieTestSupport
import Playback
import Search
import Testing
@testable import CarPlayUI
@testable import Magpie

/// Round 41 A4 (owner, 2026-12-16; plan decisions 17–24, 26; D615–D620): songs line up behind a queue that is nearly done.
@MainActor @Suite(.serialized) struct KeepPlayingTests {
    let rig = KeepPlayingRig()
    var player: Player { rig.player }
    var keeper: KeepPlaying { rig.keeper }

    private func play(_ range: ClosedRange<Int>, startAt: Int = 0) { rig.model.play(KeepPlayingRig.songs(range), startAt: startAt) }
    private func lined(_ ids: [String]) -> [String] { ids.filter { $0.hasPrefix("x") } }

    // MARK: - When, and how many

    @Test func topsUpAtHalfToTheNumber() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...12)
        await keeper.settle()
        for _ in 0..<5 {
            #expect(rig.asked.isEmpty && rig.upcoming.count > 5, "a longer queue is left alone")
            rig.songEnds()
            await keeper.settle()
        }
        #expect(rig.upcoming.count == 6 && rig.asked.isEmpty)
        rig.songEnds()
        await keeper.settle()
        #expect(rig.upcoming.count == 10 && rig.upcoming.prefix(5) == ["s8", "s9", "s10", "s11", "s12"])
        #expect(Set(rig.asked) == ["s12", "s6"], "the last in the queue (also the last chosen) and the last heard")
        #expect(keeper.linedUp.count == 5 && keeper.line == .coming)
        #expect(player.rememberedModes == PlaybackModes())
        // Smaller again: refilled, over and over, never the same song twice.
        for _ in 0..<25 { rig.songEnds(); await keeper.settle() }
        #expect(rig.upcoming.count > 5 && rig.upcoming.count <= 10)
        #expect(Set(rig.queue).count == rig.queue.count)
    }

    @Test func theNumberIsTheUsers() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        keeper.count = 25
        play(1...1)
        await keeper.settle()
        #expect(rig.upcoming.count == 25)
        keeper.count = 3
        #expect(keeper.count == 10, "out of bounds reads as ten")
        keeper.count = 5
        rig.model.play(KeepPlayingRig.songs(2...2), startAt: 0)
        await keeper.settle()
        #expect(rig.upcoming.count == 5)
        #expect(rig.defaults.object(forKey: KeepPlaying.countKey) as? Int == 5)
    }

    /// The watch itself, with nobody calling `evaluate`.
    @Test func itWatchesByItself() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...1)
        #expect(await eventually { rig.upcoming.count == 10 })
        player.repeatMode = .all
        #expect(await eventually { rig.upcoming.isEmpty })
        player.repeatMode = .off
        #expect(await eventually { rig.upcoming.count == 10 })
    }

    @Test func offMeansOff() async throws {
        try await rig.signedIn(on: false)
        defer { rig.model.signOut() }
        play(1...1)
        await keeper.settle()
        #expect(rig.upcoming.isEmpty && rig.asked.isEmpty && keeper.line == nil)
        keeper.isOn = true
        await keeper.settle()
        #expect(rig.upcoming.count == 10)
    }

    @Test func offlineAsksNothing() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.model.updatePreferences { $0.downloads.offlineMode = .on }
        play(1...1)
        await keeper.settle()
        #expect(rig.asked.isEmpty && rig.upcoming.isEmpty && keeper.line == nil)
        // And an answer that comes back offline isn't used.
        rig.model.updatePreferences { $0.downloads.offlineMode = .off }
        #expect(await eventually { !rig.model.isOffline })
        let gate = AnswerGate()
        rig.am.override { _ in await gate.pass(); return nil }
        play(2...2)
        keeper.evaluate()
        #expect(await eventually { gate.held > 0 })
        rig.model.updatePreferences { $0.downloads.offlineMode = .on }
        gate.open()
        await keeper.settle()
        #expect(rig.upcoming.isEmpty)
    }

    @Test func waitsForAutomix() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let gate = AnswerGate()
        rig.model.queueBuilder.start { _ in await gate.pass() }
        play(1...1)
        await keeper.settle()
        #expect(rig.asked.isEmpty && rig.upcoming.isEmpty)
        gate.open()
        #expect(await eventually { rig.upcoming.count == 10 }, "the build is over")
        // One that starts while an answer is on its way: the answer isn't used.
        let held = AnswerGate(), building = AnswerGate()
        rig.am.override { _ in await held.pass(); return nil }
        play(2...2)
        keeper.evaluate()
        #expect(await eventually { held.held > 0 })
        rig.model.queueBuilder.start { _ in await building.pass() }
        held.open()
        await keeper.settle()
        #expect(rig.upcoming.isEmpty)
        building.open()
    }

    // MARK: - Repeat and Shuffle

    @Test func repeatTakesOutLinedUpSongs() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...3)
        await keeper.settle()
        #expect(rig.upcoming.count == 10)
        for _ in 0..<3 { rig.songEnds(); await keeper.settle() }
        let playing = try #require(player.queue.current?.song.id)
        #expect(playing.hasPrefix("x"))
        player.repeatMode = .all
        await keeper.settle()
        #expect(rig.queue == ["s1", "s2", "s3", playing] && player.isPlaying, "the one playing stays")
        let asked = rig.asked.count
        rig.songEnds()
        await keeper.settle()
        #expect(rig.asked.count == asked && player.queue.current?.song.id == "s1" && keeper.line == nil)
        #expect(player.rememberedModes == PlaybackModes(repeatMode: .all), "only what the person chose")
    }

    @Test func repeatRememberedAtLaunchLinesUpNothing() async throws {
        PlaybackModeStore.defaults(rig.defaults).save(PlaybackModes(repeatMode: .all))
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...2)
        await keeper.settle()
        #expect(rig.asked.isEmpty && rig.queue == ["s1", "s2"] && keeper.line == nil)
        #expect(player.repeatMode == .all)
    }

    @Test func shuffleOnThenOffKeepsEverySong() async throws {
        PlaybackModeStore.defaults(rig.defaults).save(PlaybackModes(shuffle: true))
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...5)
        await keeper.settle()
        let added = Array(rig.queue.suffix(6))
        #expect(rig.queue.count == 11 && added.allSatisfy { $0.hasPrefix("x") }, "at the end, not shuffled in")
        rig.model.performSwipe(.addToQueue, on: KeepPlayingRig.songs(6...6)[0])
        #expect(rig.queue.suffix(7) == ["s6"] + added)
        player.setShuffled(false)
        await keeper.settle()
        #expect(rig.queue == ["s1", "s2", "s3", "s4", "s5", "s6"] + added)
        #expect(player.rememberedModes == PlaybackModes())
    }

    /// Shuffle brings played songs round again: the user's, not the lined-up ones.
    @Test func shuffleBringsNoPlayedLinedUpSongBack() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...2)
        await keeper.settle()
        for _ in 0..<9 { rig.songEnds(); await keeper.settle() }
        let current = try #require(player.queue.current?.song.id), gone = rig.queue.prefix { $0 != current }.filter { $0.hasPrefix("x") }
        #expect(gone.count > 5)
        player.setShuffled(true)
        await keeper.settle()
        #expect(Set(gone).isDisjoint(with: rig.upcoming) && Set(rig.upcoming).isSuperset(of: ["s1", "s2"]))
        #expect(keeper.linedUp.count <= 10)
    }

    // MARK: - The user's songs first

    @Test func theUsersSongsComeFirst() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...1)
        await keeper.settle()
        let added = rig.upcoming
        rig.model.performSwipe(.addToQueue, on: KeepPlayingRig.songs(2...2)[0])
        #expect(rig.upcoming == ["s2"] + added)
        // One dragged up is theirs: it stays where it is put, and repeat doesn't take it out.
        let rest = player.queue.upcoming.map(\.id)
        QueueRowEdits.move(IndexSet(integer: 4), to: 1, in: rest, player: player)
        rig.model.performSwipe(.addToQueue, on: KeepPlayingRig.songs(3...3)[0])
        #expect(rig.upcoming.prefix(3) == ["s2", added[3], "s3"])
        // Adding a song that is lined up already makes it theirs, once.
        rig.model.performSwipe(.addToQueue, on: KeepPlayingRig.songs([added[8]])[0])
        #expect(rig.upcoming.filter { $0 == added[8] }.count == 1 && rig.upcoming[3] == added[8])
        rig.model.performSwipe(.playNext, on: KeepPlayingRig.songs([added[7]])[0])
        #expect(rig.upcoming.filter { $0 == added[7] }.count == 1 && rig.upcoming.first == added[7])
        player.repeatMode = .one
        await keeper.settle()
        #expect(rig.upcoming == [added[7], "s2", added[3], "s3", added[8]])
    }

    @Test func aSongTakenOutIsNotOfferedAgain() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...1)
        await keeper.settle()
        let cleared = Set(rig.upcoming)
        player.clearUpcoming()
        await keeper.settle()
        #expect(rig.upcoming.count == 10 && cleared.isDisjoint(with: rig.upcoming))
    }

    // MARK: - Whose queue

    @Test func neverFromAnAurralQueue() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let songs = KeepPlayingRig.songs(1...2)
        func start(_ id: String, file: String?) async {
            rig.files.withLock { $0[id] = .some(file) }
            rig.model.noteRecentlyPlayed(.playlist(Playlist(id: id, name: id, songCount: 2, duration: 0, owner: "admin")))
            rig.model.play(songs, startAt: 0)
            await keeper.settle()
        }
        await start("flow", file: "/data/_playlists/flow.m3u")
        #expect(rig.asked.isEmpty && rig.upcoming == ["s2"] && keeper.origin == .aurral && keeper.line == nil)
        for _ in 0..<2 { rig.songEnds(); await keeper.settle() }
        #expect(!player.isPlaying && rig.queue == ["s1", "s2"], "it ends as it does today")
        // Unknown is no.
        await start("odd", file: nil)
        #expect(rig.asked.isEmpty && keeper.origin == .unknown)
        rig.files.withLock { $0 = [:] }
        rig.model.noteRecentlyPlayed(.playlist(Playlist(id: "gone", name: "", songCount: 2, duration: 0, owner: nil)))
        rig.model.play(songs, startAt: 0)
        await keeper.settle()
        #expect(rig.asked.isEmpty)
        // The user's own carries on.
        await start("mine", file: "")
        #expect(rig.upcoming.count == 10 && keeper.origin == .own)
        // Nobody said which playlist (a page of what is on the phone): Aurral's copies among the songs say it.
        rig.places.withLock { $0["s41"] = .init(library: 1, root: "/data", path: "aurral-weekly-flow/a/s41.flac") }
        let asked = rig.asked.count
        rig.model.play(KeepPlayingRig.songs(40...41), startAt: 0)
        await keeper.settle()
        #expect(rig.asked.count == asked && rig.upcoming == ["s41"] && keeper.origin == .aurral)
    }

    /// Aurral connected in Magpie: its playlists by id; and until they have been read once, every playlist is unknown.
    @Test func aurralsListIsTheOtherProof() async throws {
        try rig.aurralStore.save(AurralConnection(base: URL(string: "https://nas.local")!, username: "jordan", password: nil, login: nil))
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let scope = try #require(rig.model.navidromeScope)
        rig.files.withLock { $0 = ["flow": "", "mine": ""] }
        func start(_ id: String) async {
            rig.model.noteRecentlyPlayed(.playlist(Playlist(id: id, name: id, songCount: 2, duration: 0, owner: "admin")))
            rig.model.play(KeepPlayingRig.songs(1...2), startAt: 0)
            await keeper.settle()
        }
        try #require(rig.model.aurralSetUp)
        await start("mine")
        #expect(rig.asked.isEmpty && keeper.origin == .unknown)
        rig.defaults.set(["flow"], forKey: AppModel.discoverPlaylistsKey(scope))
        await start("flow")
        #expect(rig.asked.isEmpty && keeper.origin == .aurral)
        await start("mine")
        #expect(rig.upcoming.count == 10)
    }

    /// Ruling, 2026-12-18: a list that came through Aurral (a chart, a genre chart, Discover's pages) is Aurral's, also when
    /// every song in it is the user's own file; also after "Replace your queue?". Made for you is the user's own.
    @Test func aDiscoverPagesQueueIsAurrals() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        for (start, shuffle) in [(0, PlayShuffle.remembered), (nil, .remembered), (nil, .once)] as [(Int?, PlayShuffle)] {
            rig.model.playFromDiscover(KeepPlayingRig.songs(1...2), startAt: start, shuffle: shuffle)
            await keeper.settle()
            #expect(keeper.origin == .aurral && rig.queue.count == 2 && rig.asked.isEmpty)
        }
        play(1...2)   // Made for you, an album, a song: nobody's list but the user's
        await keeper.settle()
        #expect(keeper.origin == .own && rig.upcoming.count > 5)
        rig.model.updatePreferences { $0.playback.askBeforeReplacingQueue = true }
        rig.model.playFromDiscover(KeepPlayingRig.songs(3...4), startAt: 0)
        rig.model.answer(try #require(rig.model.queueActions.pendingReplace), .replace)
        await keeper.settle()
        #expect(keeper.origin == .aurral && rig.queue == ["s3", "s4"])
    }

    /// Fix round 1 (I2): one song swiped, or added from its menu, onto an idle player starts a queue: the page's.
    @Test(arguments: [true, false]) func oneSongFromAnAurralPageStartsAnAurralQueue(swiped: Bool) async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.files.withLock { $0 = ["flow": "/data/_playlists/flow.m3u", "mine": ""] }
        func add(_ n: Int, _ placement: QueuePlacement, from: QueueOrigin?) async {
            let song = KeepPlayingRig.songs(n...n)[0]
            if swiped {
                rig.model.performSwipe(placement == .next ? .playNext : .addToQueue, on: song, from: from)
            } else {
                rig.model.perform(QueueMenu.items.first { $0.placement == placement }!, on: song, from: from)
            }
            if !player.isPlaying { player.toggle() }
            await keeper.settle()
        }
        for (n, origin) in [(1, QueueOrigin.discover), (2, .playlist("flow"))] {
            player.play([], startAt: 0)
            await add(n, n == 1 ? .end : .next, from: origin)
            #expect(keeper.origin == .aurral && rig.queue == ["s\(n)"] && rig.asked.isEmpty)
        }
        player.play([], startAt: 0)
        await add(3, .end, from: .playlist("mine"))
        #expect(keeper.origin == .own && rig.upcoming.count == 10)
        // Into a queue already there, it changes nothing about whose that is.
        await add(4, .end, from: .discover)
        #expect(keeper.origin == .own && rig.upcoming.first == "s4")
    }

    /// Fix round 1 (I3): Downloads' page of a playlist names it for keep playing, and not for Quick access.
    @Test func aDownloadedPlaylistIsNamed() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.files.withLock { $0 = ["flow": "/data/_playlists/flow.m3u"] }
        rig.model.play(KeepPlayingRig.songs(1...2), startAt: 0, from: .playlist("flow"))
        #expect(rig.model.quickAccessArm == nil)
        await keeper.settle()
        #expect(keeper.origin == .aurral && rig.asked.isEmpty)
        rig.model.play(KeepPlayingRig.songs(1...2), startAt: 0, from: .playlist("unread"))
        await keeper.settle()
        #expect(keeper.origin == .unknown && rig.asked.isEmpty)
        func source(_ path: String) throws -> String {
            try String(contentsOf: LrcLibHostAuditTests.root.appending(path: "App/Screens/" + path), encoding: .utf8)
        }
        let page = try source("Playlist/PlaylistView.swift")
        #expect(page.contains("model.play(songs, startAt: index, from: .playlist(playlistId))"))
        #expect(page.contains(".environment(\\.queueOrigin, .playlist(playlistId))"), "its Play buttons, menus and swipes")
        #expect(try source("Discover/DiscoverPlaylistView.swift").contains(".environment(\\.queueOrigin, .discover)"))
        #expect(try source("Shared/QueueMenus.swift").contains("model.perform(item, on: song, from: origin)"))
        #expect(try source("Shared/QueueActions.swift").contains("model.performSwipe(action, on: song, from: origin)"))
        #expect(try source("Album/AlbumView.swift").components(separatedBy: "from: fromDiscover ? .discover : origin").count == 3)
    }

    /// Every play on those pages says so: Trending's No. 1, a chart's Play and rows (genre charts and editorial lists too),
    /// and a Discover playlist's page. (In the car Discover is playlists only, named by `noteFlowPlayed`.)
    @Test func everyDiscoverPagePlaysAsDiscover() throws {
        let folder = LrcLibHostAuditTests.root.appending(path: "App/Screens/Discover")
        var plays: [String: Int] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("model.play(") && !text.contains("model.shuffle(") && !text.contains("player.play("),
                    "\(file.lastPathComponent)")
            let buttons = text.components(separatedBy: "PlayShuffleButtons(").dropFirst()
            #expect(buttons.allSatisfy { $0.prefix(120).contains("fromDiscover: true") }, "\(file.lastPathComponent)")
            plays[file.lastPathComponent] = text.components(separatedBy: "model.playFromDiscover(").count - 1 + buttons.count
        }
        #expect(plays.filter { $0.value > 0 } == ["TrendingView.swift": 2, "OutsideSongRows.swift": 1, "DiscoverPlaylistView.swift": 4])
        let mix = try String(contentsOf: LrcLibHostAuditTests.root.appending(path: "App/Screens/Home/MadeForYouView.swift"), encoding: .utf8)
        #expect(!mix.contains("Discover(") && mix.contains("model.play("))
    }

    /// A flow swiped onto an empty queue starts it, with no play to say so.
    @Test func aFlowAddedToAnEmptyQueueIsAurrals() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.playlists.put("flow", .init(name: "Weekly", owner: "admin", readonly: false, songs: ["s3", "s4"]))
        rig.files.withLock { $0 = ["flow": "/data/_playlists/flow.m3u"] }
        await rig.model.queue(.playlist("flow"), .end, shuffled: false)
        await keeper.settle()
        player.toggle()
        await keeper.settle()
        #expect(player.isPlaying && rig.queue == ["s3", "s4"] && keeper.origin == .aurral && rig.asked.isEmpty)
    }

    /// "Replace your queue?": the answer starts the queue the question was about, whatever was played between.
    @Test func theMarkWaitsForTheAnswer() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.model.updatePreferences { $0.playback.askBeforeReplacingQueue = true }
        rig.files.withLock { $0 = ["flow": "/data/_playlists/flow.m3u", "mine": ""] }
        play(1...2)
        await keeper.settle()
        rig.model.noteRecentlyPlayed(.playlist(Playlist(id: "flow", name: "flow", songCount: 2, duration: 0, owner: nil)))
        play(3...4)
        let question = try #require(rig.model.queueActions.pendingReplace)
        rig.model.noteFlowPlayed(playlistId: "mine")   // the car, meanwhile
        player.play(KeepPlayingRig.songs(5...6), startAt: 0)
        await keeper.settle()
        #expect(keeper.origin == .own)
        rig.model.answer(question, .replace)
        await keeper.settle()
        #expect(keeper.origin == .aurral && rig.upcoming == ["s4"])
    }

    @Test func startedFromTheCar() async throws {
        let model = try await rig.signedIn()
        defer { model.signOut() }
        rig.playlists.put("mine", .init(name: "Road trip", owner: "admin", readonly: false, songs: ["s1", "s2"]))
        rig.playlists.put("flow", .init(name: "Weekly", owner: "admin", readonly: false, songs: ["s3", "s4"]))
        rig.files.withLock { $0 = ["mine": "", "flow": "/data/_playlists/flow.m3u"] }
        let car = FakeCarInterface()
        let controller = CarPlayController(interfaceController: car, library: CarPlayLibraryAdapter(model: model), player: model.player)
        defer { controller.disconnect() }
        controller.setAvailability(.ready(account: "a"))
        controller.open(.playlist(id: "mine", title: "Road trip"))
        #expect(await eventually { FakeCarInterface.texts(car.topList).contains("Play") })
        car.tap("Play", in: car.topList)
        await keeper.settle()
        #expect(rig.upcoming.count == 10 && rig.upcoming.first == "s2")
        // Repeat from the car is the same.
        model.player.repeatMode = .all
        await keeper.settle()
        #expect(rig.upcoming == ["s2"])
        model.player.repeatMode = .off
        controller.open(.playlist(id: "flow", title: "Weekly"))
        #expect(await eventually { FakeCarInterface.texts(car.topList).contains("Play") && car.topList?.title == "Weekly" })
        car.tap("Play", in: car.topList)
        await keeper.settle()
        #expect(rig.upcoming == ["s4"] && keeper.origin == .aurral)
    }

    // MARK: - What may line up

    @Test func neverAFindACopyOrAMissingSong() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.gone.withLock { $0 = ["x1"] }
        rig.places.withLock {
            $0["x2"] = .init(library: 1, root: "/data", path: "_flows/a/x2.flac")
            $0["x3"] = .init(library: 1, root: "/music/_playlists", path: "a/x3.flac")
        }
        rig.know(["s1", "x1", "x2", "x3"] + KeepPlayingRig.ids("x", 4...30), of: "s1")
        play(1...1)
        await keeper.settle()
        #expect(rig.upcoming == KeepPlayingRig.ids("x", 4...13))
    }

    /// Controller ruling, 2026-12-18: a song whose place isn't known counts as Aurral's.
    @Test func aSongWithNoPathIsNeverLinedUp() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.places.withLock {
            $0["x1"] = .init(path: nil)
            $0["x2"] = .init(path: " ")
            $0["x3"] = .init(root: nil)
        }
        play(1...1)
        await keeper.settle()
        #expect(rig.upcoming == KeepPlayingRig.ids("x", 4...13))
        // A queue nobody named, of songs that can't be placed: unknown, and looked at again at the next song.
        rig.places.withLock { $0["s2"] = .init(path: nil) }
        let asked = rig.asked.count
        play(2...3)
        await keeper.settle()
        #expect(keeper.origin == .unknown && rig.asked.count == asked && rig.upcoming == ["s3"])
        rig.places.withLock { $0["s2"] = nil }
        rig.songEnds()
        await keeper.settle()
        #expect(keeper.origin == .own && rig.upcoming.count == 10)
    }

    /// Libraries that haven't been read are neither one library nor all of them.
    @Test func unreadLibrariesLineUpNothing() async throws {
        rig.folders.withLock { $0 = nil }
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...3)
        await keeper.settle()
        #expect(rig.model.knownMusicFolderIds == nil && rig.upcoming == ["s2", "s3"] && rig.asked.isEmpty)
        // Read by the next song. A song in a library that isn't listed, or that isn't said, stays out.
        rig.folders.withLock { $0 = [1, 2] }
        rig.places.withLock { $0["x1"] = .init(library: 3); $0["x2"] = .init(library: nil); $0["x3"] = .init(library: 2) }
        rig.songEnds()
        await keeper.settle()
        #expect(rig.upcoming == ["s3"] + KeepPlayingRig.ids("x", 3...11))
    }

    @Test func fewWhenFewFitAndTheLineSaysWhenNone() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.know(["x1", "x2"], of: "s1")
        play(1...1)
        await keeper.settle()
        #expect(rig.upcoming == ["x1", "x2"] && keeper.line == .coming)
        rig.know([], of: "s2")
        play(2...2)
        await keeper.settle()
        #expect(rig.upcoming.isEmpty && keeper.line == .noneFound)
        #expect(rig.asked == ["s1", "s2"], "not asked again for the same song")
        // Unknown to AudioMuse-AI: earlier songs are tried.
        play(59...62, startAt: 2)
        await keeper.settle()
        #expect(rig.asked.suffix(3) == ["s62", "s61", "s60"] && rig.upcoming.count == 10)
    }

    // MARK: - Stale answers

    enum Change: CaseIterable, Sendable { case queue, off, repeatOn, disconnected, reconnected, signedOut }

    @Test(arguments: Change.allCases)
    func staleAnswerAddsNothing(_ change: Change) async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let gate = AnswerGate()
        rig.am.override { request in
            if request.url?.query()?.contains("item_id=s1&") == true { await gate.pass() }
            return nil
        }
        play(1...1)
        keeper.evaluate()
        #expect(await eventually { gate.held > 0 })
        switch change {
        case .queue: play(2...9)
        case .off: keeper.isOn = false
        case .repeatOn: player.repeatMode = .one
        case .disconnected: rig.model.disconnectAudioMuse()
        case .reconnected:
            rig.know(["y1"], of: "s1")
            try rig.muses.save(AudioMuseConnection(base: URL(string: "https://music.example/other")!, username: "jordan", password: "test-key"))
            rig.model.readAudioMuseConnection()
        case .signedOut: rig.model.signOut()
        }
        gate.open()
        await keeper.settle()
        switch change {
        case .queue: #expect(rig.queue == KeepPlayingRig.ids("s", 2...9))
        case .off, .repeatOn, .disconnected: #expect(rig.queue == ["s1"])
        case .reconnected: #expect(rig.queue == ["s1", "y1"], "asked again, of the new one")
        case .signedOut: #expect(rig.queue.isEmpty && !player.isPlaying)
        }
        player.repeatMode = .off
    }

    /// The queue changed but is the same one: the answer is held against it as it is now.
    @Test func anAnswerMeetsTheQueueAsItIs() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let gate = AnswerGate()
        rig.am.override { _ in await gate.pass(); return nil }
        play(1...1)
        keeper.evaluate()
        #expect(await eventually { gate.held > 0 })
        rig.model.performSwipe(.addToQueue, on: KeepPlayingRig.songs(["x1"])[0])
        rig.model.place(KeepPlayingRig.songs(2...4), .end)
        gate.open()
        await keeper.settle()
        #expect(rig.upcoming == ["x1", "s2", "s3", "s4"] + KeepPlayingRig.ids("x", 2...7))
    }

    /// Fix round 1 (M3): what an Automix replaced wasn't turned down by the user.
    @Test func songsAnAutomixReplacedMayComeAgain() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...1)
        await keeper.settle()
        player.replaceUpcoming(with: KeepPlayingRig.songs(2...2))
        await keeper.settle()
        #expect(rig.upcoming == ["s2"] + KeepPlayingRig.ids("x", 1...9))
    }

    // MARK: - The end of the queue

    /// Fix round 1 (M1): the song ends at the very moment its answer lands: it was heard, not skipped.
    @Test func aSongThatEndsAsTheAnswerLandsWasHeard() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        var ended = false
        let start = rig.clock
        keeper.now = { [rig] in
            let found = rig.library.inner.requests.contains { $0.url?.path.hasSuffix("/api/song") == true && ($0.url?.query() ?? "").contains("id=x1&") }
            if found, !ended { ended = true; rig.songEnds() }
            return start
        }
        play(1...1)
        await keeper.settle()
        #expect(ended && player.isPlaying && player.queue.current?.song.id == "x1")
        #expect(keeper.heard == ["s1"] && keeper.skipped.isEmpty)
    }

    private func holdAndEnd() async -> AnswerGate {
        let gate = AnswerGate()
        rig.am.override { _ in await gate.pass(); return nil }
        play(1...1)
        keeper.evaluate()
        #expect(await eventually { gate.held > 0 })
        return gate
    }

    @Test func carriesOnWhenTheAnswerIsLate() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let gate = await holdAndEnd()
        rig.songEnds()
        keeper.evaluate()
        #expect(!player.isPlaying && player.hasEnded)
        rig.clock += 19
        gate.open()
        await keeper.settle()
        #expect(player.isPlaying && player.queue.current?.song.id == "x1" && rig.upcoming.count == 9)
    }

    @Test func tooLateStartsNothing() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let gate = await holdAndEnd()
        rig.songEnds()
        keeper.evaluate()
        rig.clock += 21
        gate.open()
        await keeper.settle()
        #expect(!player.isPlaying && rig.queue == ["s1"])
        player.toggle()   // Play: the song again, and songs line up
        await keeper.settle()
        #expect(player.isPlaying && player.queue.current?.song.id == "s1" && rig.upcoming.count == 10)
    }

    enum Stop: CaseIterable, Sendable { case endOfSong, timerAfter, endOfSongAfter, call, paused, pausedAfter, previewAfter }

    @Test(arguments: Stop.allCases)
    func sleepTimerStopMeansStop(_ stop: Stop) async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let gate = await holdAndEnd()
        switch stop {
        case .endOfSong: rig.model.sleepTimer.start(.endOfSong); rig.songEnds()
        case .timerAfter: rig.songEnds(); rig.model.sleepTimer.onFire?()
        case .endOfSongAfter: rig.songEnds(); rig.model.sleepTimer.start(.endOfSong)
        case .call: rig.songEnds(); player.handle(.playing(false))
        case .paused: player.toggle()
        case .pausedAfter: rig.songEnds(); player.stayStopped()
        case .previewAfter:   // also once the preview is over
            rig.songEnds()
            rig.model.previewPlayer.play([PreviewItem(id: "p", previewId: "1", title: "", artist: "")])
            keeper.evaluate()
            rig.model.previewPlayer.stop()
        }
        keeper.evaluate()
        let plays = rig.engine.playCount
        gate.open()
        await keeper.settle()
        #expect(!player.isPlaying && rig.engine.playCount == plays && player.queue.current?.song.id == "s1")
    }

    /// Nothing is asked once the queue has ended, so nothing can start by itself later.
    @Test func anEndedQueueStaysEnded() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.am.setStatus(500)
        play(1...1)
        await keeper.settle()
        rig.songEnds()
        await keeper.settle()
        rig.am.setStatus(nil)
        let asked = rig.asked.count
        keeper.count = 20
        await keeper.settle()
        #expect(!player.isPlaying && rig.asked.count == asked && rig.queue == ["s1"])
    }

    // MARK: - Failures

    @Test func threeFailuresWaitTenMinutes() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.am.setStatus(500)
        play(1...6)
        await keeper.settle()
        #expect(rig.asked.count == 1 && keeper.line == .noneFound && rig.model.libraryEdits.notice == nil, "quiet")
        await keeper.settle()
        #expect(rig.asked.count == 1, "again only at the next song")
        rig.songEnds(); await keeper.settle()
        let two = rig.asked.count
        rig.songEnds(); await keeper.settle()
        let three = rig.asked.count
        #expect(three > two && two > 1)
        rig.am.setStatus(nil)
        rig.clock += 9 * 60
        rig.songEnds(); await keeper.settle()
        #expect(rig.asked.count == three && rig.upcoming.count == 2)
        rig.clock += 61
        rig.songEnds(); await keeper.settle()
        #expect(rig.upcoming.count == 10 && keeper.line == .coming)
    }

    /// Work cut short by a new queue, again and again, is no failure.
    @Test func aCancelledReadIsNoFailure() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let gate = AnswerGate()
        rig.am.override { if $0.url?.query()?.contains("item_id") == true { await gate.pass() }; return nil }   // the sign-in is shared
        for n in 1...4 {
            play(n...(n + 1))
            let held = gate.held
            keeper.evaluate()
            #expect(await eventually { gate.held > held })
        }
        play(5...5)
        rig.am.override(nil)
        gate.open()
        await keeper.settle()
        #expect(rig.upcoming.count == 10, "no ten minutes' rest")
    }

    @Test func anOutageOfTheLibraryIsNoMissingSong() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...2)
        await keeper.settle()
        rig.model.play(KeepPlayingRig.songs(3...4), startAt: 0)
        rig.broken.withLock { $0 = true }
        await keeper.settle()
        #expect(rig.upcoming == ["s4"])
        rig.broken.withLock { $0 = false }
        rig.songEnds()
        await keeper.settle()
        #expect(rig.upcoming.count == 10)
    }

    /// A read of the library that never answers is given up, and the next song tries again.
    @Test func aReadThatHangsIsGivenUp() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        rig.files.withLock { $0 = ["mine": ""] }
        let gate = AnswerGate()
        rig.library.setHook { if $0.url?.path.hasSuffix("/api/playlist") == true { await gate.pass() } }
        keeper.sleep = { _ in while gate.held == 0 { try await Task.sleep(for: .milliseconds(5)) } }
        rig.model.noteRecentlyPlayed(.playlist(Playlist(id: "mine", name: "mine", songCount: 2, duration: 0, owner: "admin")))
        play(1...2)
        keeper.evaluate()
        #expect(await eventually { gate.held > 0 && keeper.foundNone }, "given up")
        rig.library.setHook(nil)
        keeper.sleep = { try await Task.sleep(for: $0) }
        rig.songEnds()
        #expect(await eventually { rig.upcoming.count == 10 })
        gate.open()
    }

    // MARK: - Listening

    @Test func aSkippedSongNeverSeedsAndATiredArtistRests() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...7)
        await keeper.settle()
        player.next(); await keeper.settle()   // s1 skipped: five to come, and nothing was heard to its end
        #expect(rig.asked == ["s7"])
        // An artist skipped twice: left out from then on.
        let x1 = Song(id: "z1", title: "Other", artist: "Artist x9", album: "", duration: 200)
        let x2 = Song(id: "z2", title: "Another", artist: "Artist x9", album: "", duration: 200)
        rig.model.play([x1, x2] + KeepPlayingRig.songs(20...20), startAt: 0)
        keeper.evaluate()
        player.next(); keeper.evaluate()
        player.next()
        await keeper.settle()
        #expect(rig.upcoming.count == 10 && !rig.upcoming.contains("x9"))
    }

    /// "End of song" let the song end: it was heard, and is followed.
    @Test func endOfSongIsNoSkip() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        play(1...7)
        await keeper.settle()
        rig.model.sleepTimer.start(.endOfSong)
        rig.songEnds()
        if player.queue.current?.song.id == "s1", let id = player.queue.current?.id { player.handle(.ended(id)) }
        await keeper.settle()
        #expect(!player.isPlaying && player.queue.current?.song.id == "s2" && rig.asked.isEmpty)
        player.toggle()
        await keeper.settle()
        #expect(Set(rig.asked) == ["s7", "s1"] && rig.upcoming.count == 10)
    }

    // MARK: - The model

    @Test func theWatchDoesntKeepTheModel() async throws {
        weak var gone: AppModel?
        weak var keeper: KeepPlaying?
        do {
            let model = try await rig.signedIn()
            play(1...1)
            await rig.keeper.settle()
            model.signOut()
            (gone, keeper) = (model, model.keepPlaying)
            rig.model = nil
        }
        #expect(await eventually { gone == nil && keeper == nil })
    }

    @Test func settingsAreSavedAndDamagedOnesReadAsDefaults() async throws {
        rig.defaults.set("yes", forKey: KeepPlaying.onKey)
        rig.defaults.set(99, forKey: KeepPlaying.countKey)
        let first = rig.launch()
        #expect(!first.keepPlaying.isOn && first.keepPlaying.count == 10)
        first.keepPlaying.isOn = true
        first.keepPlaying.count = 15
        let second = rig.launch()
        #expect(second.keepPlaying.isOn && second.keepPlaying.count == 15)
        #expect(KeepPlayingCopy.footer == "When your queue is nearly done, songs that sound like it line up by themselves. Not while repeat is on.")
    }

    // MARK: - Fuzz

    /// Top-ups, the user's songs, skips, songs ending, drags, removals, Shuffle and Repeat, in any order. Each run's seed is
    /// drawn from one generator, so the runs are independent.
    @Test func fuzzTheQueue() async throws {
        try await rig.signedIn()
        defer { rig.model.signOut() }
        let pool = KeepPlayingRig.ids("x", 1...400)
        var seeds = Automix.Generator(seed: 0x41A4)
        for id in pool + KeepPlayingRig.ids("u", 1...400) {
            rig.know((0..<60).map { _ in pool[Int.random(in: 0..<400, using: &seeds)] }, of: id)
        }
        var fresh = 0, topUps = 0
        for run in 0..<30 {
            let seed = seeds.next()
            var rng = Automix.Generator(seed: seed)
            func newSongs(_ n: Int) -> [Song] {
                KeepPlayingRig.songs((0..<n).map { _ in fresh = fresh % 400 + 1; return "u\(fresh)" })
            }
            keeper.count = Int.random(in: 5...25, using: &rng)
            player.repeatMode = .off
            let first = newSongs(Int.random(in: 1...9, using: &rng))
            player.setShuffled(Bool.random(using: &rng), seed: rng.next())
            rig.model.play(first, startAt: nil)
            var mine = Set(first.map(\.id))
            var modes = PlaybackModes(shuffle: player.isShuffled)
            await keeper.settle()
            for step in 0..<40 {
                if modes.repeatMode != .off, Int.random(in: 0..<3, using: &rng) == 0 {   // mostly off, so it tops up
                    modes.repeatMode = .off; player.repeatMode = .off
                    await keeper.settle()
                }
                let before = player.queue.current?.id
                var moves = false
                let op = Int.random(in: 0..<19, using: &rng) % 13
                switch op {
                case 0...2: player.next(); moves = true
                case 3...5: rig.songEnds(); moves = true
                case 6: let s = newSongs(Int.random(in: 1...3, using: &rng)); mine.formUnion(s.map(\.id)); rig.model.place(s, .end)
                    let order = player.queue.main.suffix(from: (player.queue.currentIndex ?? -1) + 1).map(\.id)
                    let lined = keeper.linedUp
                    #expect(order.suffix(lined.count).allSatisfy(lined.contains), "the user's first: seed \(seed) step \(step)")
                case 7: let s = newSongs(1); mine.formUnion(s.map(\.id)); rig.model.place(s, .next)
                case 8: modes.shuffle.toggle(); player.setShuffled(modes.shuffle, seed: rng.next())
                case 9: modes.repeatMode = modes.repeatMode.next; player.repeatMode = modes.repeatMode
                case 10:   // a drag: a lined-up song becomes theirs
                    let rows = player.queue.upcoming
                    if rows.count > 1 {
                        let row = Int.random(in: 0..<rows.count, using: &rng)
                        mine.insert(rows[row].song.id)
                        player.move(id: rows[row].id, to: Int.random(in: 0..<rows.count, using: &rng))
                    }
                case 11:
                    if let row = player.queue.upcoming.randomElement(using: &rng) { mine.remove(row.song.id); player.remove(id: row.id) }
                default:   // a lined-up song added by hand
                    if let row = player.queue.upcoming.first(where: { keeper.linedUp.contains($0.id) }) {
                        mine.insert(row.song.id); rig.model.place([row.song], .end)
                    }
                }
                let asked = rig.am.requests.count
                await keeper.settle()
                if rig.am.requests.count > asked { topUps += 1 }
                let all = (player.queue.main + player.queue.upNext).map(\.song.id)
                let at = Comment(rawValue: "seed \(seed) run \(run) step \(step) op \(op)")
                #expect(Set(all).count == all.count, "doubled: \(at)")
                #expect(mine.isSubset(of: all), "lost \(mine.subtracting(all)): \(at)")
                #expect(keeper.linedUp.count <= keeper.count, "too many: \(at)")
                #expect(modes.repeatMode == .off || keeper.linedUp.isEmpty, "repeat: \(at)")
                #expect(player.rememberedModes == modes, "saved a mode: \(at)")
                if !moves { #expect(player.queue.current?.id == before, "the song changed: \(at)") }
            }
        }
        #expect(topUps > 60, "the fuzz really topped up (\(topUps))")
    }
}
