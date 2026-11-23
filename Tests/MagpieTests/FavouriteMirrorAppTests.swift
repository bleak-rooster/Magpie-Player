import AurralKit
import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 29 E3: a Navidrome (the mock at `AurralOnlyFixture.home`) that knows some songs and albums and records every
/// star and unstar. It can be down, or lose the answer to the next star after applying it (or before).
final class MirrorNavidrome: @unchecked Sendable {
    private struct State {
        var songs: [[String: Any]] = []
        var albums: [[String: Any]] = []
        var starred: Set<String> = []
        var writes: [String] = []
        var down = false
        /// Lose the next star's or unstar's answer: after applying it (true) or before (false).
        var loseNextAnswer: Bool?
        /// What the mirror's file said when each write arrived (the pair must be saved first).
        var fileAtWrite: [FavouriteMirrorEntry?] = []
        var file: URL?
        // Fix round 1
        /// Every star and unstar as "<host> <method>:<id>" (two Navidrome accounts on two addresses).
        var hostWrites: [String] = []
        /// The music folders `getMusicFolders` lists.
        var folders = [1]
        /// Every `search3` asked, and how many have answered.
        var searches: [URLRequest] = []
        var searchesAnswered = 0
        /// The next `search3` waits here until released (a step caught mid-way).
        var pause: DispatchSemaphore?
        /// `getSong` answers this Subsonic error code instead (a refusal that isn't "not found").
        var songReadError: Int?
        // Round 29 P
        /// The next star or unstar waits here, before it is applied, until released (a send in flight).
        var writePause: DispatchSemaphore?
        /// Stars and unstars asked (counted on arrival, before any pause), and `getSong` reads answered.
        var writesAsked = 0
        var songReads = 0
    }
    private let lock = NSLock()
    private var state = State()
    private func locked<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    var writes: [String] { locked { $0.writes } }
    var starred: Set<String> { locked { $0.starred } }
    var fileAtWrite: [FavouriteMirrorEntry?] { locked { $0.fileAtWrite } }
    func setDown(_ on: Bool) { locked { $0.down = on } }
    func loseNextAnswer(applied: Bool) { locked { $0.loseNextAnswer = applied } }
    func watchFile(_ url: URL) { locked { $0.file = url } }
    var hostWrites: [String] { locked { $0.hostWrites } }
    var searches: [URLRequest] { locked { $0.searches } }
    var searchesAnswered: Int { locked { $0.searchesAnswered } }
    func setFolders(_ ids: [Int]) { locked { $0.folders = ids } }
    func setSongReadError(_ code: Int?) { locked { $0.songReadError = code } }
    /// The next `search3` waits until `release()` (at most 10 s).
    func pauseNextSearch() { locked { $0.pause = DispatchSemaphore(value: 0) } }
    func release() { locked { $0.pause?.signal() } }
    /// Round 29 P: the next star or unstar waits, before it is applied, until `releaseWrite()` (at most 10 s).
    func pauseNextWrite() { locked { $0.writePause = DispatchSemaphore(value: 0) } }
    func releaseWrite() { locked { $0.writePause?.signal() } }
    var writesAsked: Int { locked { $0.writesAsked } }
    var songReads: Int { locked { $0.songReads } }
    func addSong(_ id: String, title: String = "Lullaby", artist: String = "Artist One", duration: Int? = 201) {
        var row: [String: Any] = ["id": id, "title": title, "artist": artist, "album": "Album One"]
        if let duration { row["duration"] = duration }
        locked { $0.songs.append(row) }
    }
    func addAlbum(_ id: String, name: String = "Album One", artist: String = "Artist One") {
        locked { $0.albums.append(["id": id, "name": name, "artist": artist, "songCount": 2]) }
    }

    static func ok(_ body: [String: Any]) -> MockTransport.Response {
        var envelope = body
        envelope["status"] = "ok"; envelope["version"] = "1.16.1"
        let data = (try? JSONSerialization.data(withJSONObject: ["subsonic-response": envelope])) ?? Data()
        return MockTransport.Response(status: 200, body: data, headers: ["Content-Type": "application/json"])
    }

    static func failed(_ code: Int) -> MockTransport.Response {
        let data = (try? JSONSerialization.data(withJSONObject: ["subsonic-response": [
            "status": "failed", "version": "1.16.1", "error": ["code": code, "message": "not found"]]])) ?? Data()
        return MockTransport.Response(status: 200, body: data, headers: [:])
    }

    static func id(_ r: URLRequest, _ names: [String]) -> String? {
        r.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { names.contains($0.name) }?.value
    }

    /// Answers the Subsonic calls the mirror makes. Installed before anything else is stubbed for these paths.
    func install(on mock: MockTransport) {
        mock.stub(pathSuffix: "/rest/getMusicFolders") { [self] _ in
            let (down, folders) = locked { ($0.down, $0.folders) }
            if down { throw URLError(.cannotConnectToHost) }
            return Self.ok(["musicFolders": ["musicFolder": folders.map { ["id": $0, "name": "Music \($0)"] }]])
        }
        mock.stub(pathSuffix: "/rest/search3") { [self] r in
            let pause = locked { s -> DispatchSemaphore? in
                s.searches.append(r)
                defer { s.pause = nil }
                return s.pause
            }
            _ = pause?.wait(timeout: .now() + 10)
            let (down, songs, albums) = locked { s in
                s.searchesAnswered += 1
                return (s.down, s.songs, s.albums)
            }
            if down { throw URLError(.cannotConnectToHost) }
            return Self.ok(["searchResult3": ["song": songs, "album": albums]])
        }
        mock.stub(pathSuffix: "/rest/getSong") { [self] r in
            let (down, songs, starred, refusal) = locked { s in
                s.songReads += 1
                return (s.down, s.songs, s.starred, s.songReadError)
            }
            if down { throw URLError(.cannotConnectToHost) }
            if let refusal { return Self.failed(refusal) }
            let want = Self.id(r, ["id"])
            guard var row = songs.first(where: { $0["id"] as? String == want }) else { return Self.failed(70) }
            if starred.contains(want ?? "") { row["starred"] = "2026-11-23T10:00:00Z" }
            return Self.ok(["song": row])
        }
        for (method, on) in [("star", true), ("unstar", false)] {
            mock.stub(pathSuffix: "/rest/\(method)") { [self] r in
                let target = Self.id(r, ["id", "albumId", "artistId"]) ?? ""
                let pause = locked { s -> DispatchSemaphore? in
                    s.writesAsked += 1
                    defer { s.writePause = nil }
                    return s.writePause
                }
                _ = pause?.wait(timeout: .now() + 10)
                return try locked { s in
                    if s.down { throw URLError(.cannotConnectToHost) }
                    s.writes.append("\(method):\(target)")
                    s.hostWrites.append("\(r.url?.host ?? "") \(method):\(target)")
                    s.fileAtWrite.append(s.file.flatMap { try? AtomicFile.read(FavouriteMirrorLedger.self, from: $0) }?
                        .entries.first { $0.navidromeId == target })
                    let lose = s.loseNextAnswer
                    s.loseNextAnswer = nil
                    if lose != false {
                        if on { s.starred.insert(target) } else { s.starred.remove(target) }
                    }
                    if lose != nil { throw URLError(.networkConnectionLost) }
                    return Self.ok([:])
                }
            }
        }
    }
}

/// Round 29 E3 (owner, 2026-11-23, Q4: "Have the functionality implemented from Aurral but ensure it also loads into
/// navidrome if it is set up like that"; D389, D390): favourites through Aurral in Aurral only, mirrored into the
/// Navidrome kept signed in beside it; Navidrome (with Aurral) unchanged.
@MainActor @Suite(.serialized) final class FavouriteMirrorAppTests {
    let f = AurralOnlyFixture()
    let nd = MirrorNavidrome()
    /// The mirror's clock (the daily pass and the 14 days).
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    init() { nd.install(on: f.transport.navidrome) }
    deinit { f.clean() }

    /// Aurral only with Navidrome beside it, the mirror on this test's clock, and the mirror's file watched.
    func beside() async throws -> AppModel {
        let model = try await f.aurralOnlyBesideNavidrome()
        model.favouriteMirror.now = { [unowned self] in self.clock }
        let scope = try #require(model.navidromeScope), account = try #require(model.favouriteMirrorAccount)
        nd.watchFile(FavouriteMirrorFile(root: f.tmp, scope: scope, account: account).url)
        return model
    }

    func navidromeWrites(_ model: AppModel) -> [String] { nd.writes }

    func ledger(_ model: AppModel) throws -> FavouriteMirrorLedger {
        try #require(model.favouriteMirror.ledger)
    }

    // MARK: - Through Aurral

    @Test func aurralOnly_favouriteGoesToAurral() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(f.library.starred == ["song:1"])
        #expect(f.library.methods.contains("star"))
        #expect(model.isFavourite(.song("song:1")))
        await model.setFavourite(.song("song:1"), false)
        await model.favouriteMirrorSettled()
        #expect(f.library.starred.isEmpty && f.library.methods.contains("unstar"))
        #expect(f.navidromeAsked == 0, "no Navidrome: nothing is sent to it")
    }

    @Test func aurralOnly_favouritesListFromAurral() async throws {
        let model = try await beside()
        defer { model.signOut() }
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        let before = f.navidromeAsked
        let starred = try await model.request { try await $0.starred() }
        #expect(starred.songs.map(\.id) == ["song:2"])
        #expect(f.library.methods.last == "getStarred2")
        #expect(f.navidromeAsked == before, "Favourites read from Aurral, not Navidrome")
    }

    // MARK: - Mirrored into Navidrome

    @Test func mirror_songByArtistTitleLength() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")   // "Lullaby" by Artist One, 201 s (Aurral's: 200 s)
        nd.addSong("nd-2", title: "Sunday", duration: 90)
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(f.library.starred == ["song:1"], "Aurral first")
        #expect(nd.writes == ["star:nd-1"])
        let entry = try #require(try ledger(model).entry(.song, "song:1"))
        #expect(entry.navidromeId == "nd-1" && entry.done && !entry.sending)
        #expect(model.favouriteMirror.waiting == 0)
    }

    @Test func mirror_albumByArtistAndName() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addAlbum("nd-al1")
        nd.addAlbum("nd-al2", name: "Album Two")
        await model.setFavourite(.album("album:al1"), true)
        await model.favouriteMirrorSettled()
        #expect(f.library.starred == ["album:al1"])
        #expect(nd.writes == ["star:nd-al1"])
    }

    @Test func mirror_neverByNameAlone() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1", duration: nil)   // same artist and title, length unknown
        nd.addSong("nd-2", duration: 260)   // same artist and title, a minute longer
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes.isEmpty)
        #expect(model.favouriteMirror.waiting == 1)
    }

    @Test func mirror_noMatchAurralStands() async throws {
        let model = try await beside()
        defer { model.signOut() }
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(f.library.starred == ["song:1"] && model.isFavourite(.song("song:1")), "Aurral's favourite stands")
        #expect(nd.writes.isEmpty)
        #expect(model.favouriteMirror.waiting == 1)
        #expect(FavouriteMirrorCopy.waiting(1)
                == "1 favourite isn\u{2019}t in Navidrome yet. Magpie adds it when Navidrome has the song.")
        #expect(FavouriteMirrorCopy.waiting(3)
                == "3 favourites aren\u{2019}t in Navidrome yet. Magpie adds them when Navidrome has the songs.")
        #expect(FavouriteMirrorCopy.waiting(0) == nil)
        // Navidrome down: the same, and nothing more is sent.
        nd.setDown(true)
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        #expect(f.library.starred == ["song:1", "song:2"] && nd.writes.isEmpty && model.favouriteMirror.waiting == 2)
    }

    @Test func mirror_pairSavedBeforeSend() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"])
        let atSend = try #require(nd.fileAtWrite.first ?? nil, "the pair was on disk when the star arrived")
        #expect(atSend.aurralId == "song:1" && atSend.navidromeId == "nd-1" && atSend.sending && !atSend.done)
    }

    @Test func mirror_lostAnswerRecheckedFirst() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        // The star arrived, its answer didn't: the pair stays "sending".
        nd.loseNextAnswer(applied: true)
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"])
        #expect(try ledger(model).entry(.song, "song:1")?.sending == true)
        // The next pass reads Navidrome first: already starred, so nothing is sent again.
        model.runFavouriteMirrorPass(force: true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"])
        #expect(try ledger(model).entry(.song, "song:1")?.done == true)
        // The star never arrived: the read says so, and it is sent once more.
        nd.addSong("nd-2", title: "Sunday", duration: 199)
        nd.loseNextAnswer(applied: false)
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        model.runFavouriteMirrorPass(force: true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1", "star:nd-2", "star:nd-2"])
        #expect(nd.starred == ["nd-1", "nd-2"])
    }

    @Test func mirror_unfavouriteMirrors() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        await model.setFavourite(.song("song:1"), false)
        await model.favouriteMirrorSettled()
        #expect(f.library.starred.isEmpty, "Aurral first")
        #expect(nd.writes == ["star:nd-1", "unstar:nd-1"])
        #expect(try ledger(model).entry(.song, "song:1") == nil)
        // A favourite still waiting for a match is simply dropped: nothing is sent.
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        #expect(model.favouriteMirror.waiting == 1)
        await model.setFavourite(.song("song:2"), false)
        await model.favouriteMirrorSettled()
        #expect(model.favouriteMirror.waiting == 0 && nd.writes == ["star:nd-1", "unstar:nd-1"])
    }

    @Test func mirror_pendingRetriedThenDropped() async throws {
        let model = try await beside()
        defer { model.signOut() }
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(model.favouriteMirror.waiting == 1)
        // Navidrome gets the song; within the day nothing is tried again.
        nd.addSong("nd-1")
        clock += 3_600
        model.runFavouriteMirrorPassIfDue()
        await model.favouriteMirrorSettled()
        #expect(nd.writes.isEmpty)
        // A day on, it is.
        clock += 86_400
        model.runFavouriteMirrorPassIfDue()
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"] && model.favouriteMirror.waiting == 0)
        // One that never matches is dropped after 14 days.
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        #expect(model.favouriteMirror.waiting == 1)
        clock += 15 * 86_400
        model.runFavouriteMirrorPassIfDue()
        await model.favouriteMirrorSettled()
        #expect(model.favouriteMirror.waiting == 0 && nd.writes == ["star:nd-1"])
    }

    @Test func mirror_nextAnswerTriesTheWaiting() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        nd.addSong("nd-2", title: "Sunday", duration: 199)
        nd.setDown(true)
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes.isEmpty && model.favouriteMirror.waiting == 1)
        // Navidrome answers the next favourite's mirror: the one that waited goes too, the same day.
        nd.setDown(false)
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        #expect(Set(nd.writes) == ["star:nd-1", "star:nd-2"] && model.favouriteMirror.waiting == 0)
    }

    @Test func mirror_noNavidromeSendsNothing() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.library.setSongs([.init(id: "song:1", title: "Lullaby")])
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        model.runFavouriteMirrorPass(force: true)
        await model.favouriteMirrorSettled()
        #expect(f.navidromeAsked == 0 && nd.writes.isEmpty)
        #expect(model.favouriteMirror.waiting == 0, "nothing waits for a Navidrome that isn't there")
    }

    @Test func mirror_navidromeModeUnchanged() async throws {
        let model = try await f.navidromeWithAurral()
        defer { model.signOut() }
        nd.addSong("nd-1")
        await model.setFavourite(.song("nd-1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"], "Navidrome's favourites, as today")
        #expect(f.library.requests.isEmpty, "nothing asked of Aurral's library")
        #expect(model.favouriteMirror.ledger == nil && model.favouriteMirror.waiting == 0)
        #expect(model.libraryEdits.notice == nil)
    }

    @Test func mirror_signOutForgetsTheList() async throws {
        let model = try await beside()
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        let scope = try #require(model.navidromeScope)
        let file = FavouriteMirrorFile(root: f.tmp, scope: scope, account: try #require(model.favouriteMirrorAccount))
        #expect(FileManager.default.fileExists(atPath: file.url.path))
        model.signOut()
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
        #expect(model.favouriteMirror.ledger == nil && model.favouriteMirror.waiting == 0)
    }

    // MARK: - Fix round 1

    /// I1, M5: Navidrome signed out and another account connected while a step is mid-way: nothing more reaches the
    /// first account; the second gets its own favourite, on its own list.
    @Test func mirror_accountSwitchMidStep() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        let accountA = try #require(model.favouriteMirrorAccount)
        nd.pauseNextSearch()
        await model.setFavourite(.song("song:1"), true)
        let deadline = Date().addingTimeInterval(10)
        while nd.searches.isEmpty, Date() < deadline { await Task.yield() }
        #expect(nd.searches.count == 1, "the step is in its search")
        model.signOutOfNavidrome()
        try await model.connectNavidromeBeside(urls: [URL(string: "http://192.168.1.3:4533")!], username: "sam", password: "pw")
        let accountB = try #require(model.favouriteMirrorAccount)
        #expect(accountB != accountA)
        // The owner favourites the same song again, now with the second account beside.
        await model.setFavourite(.song("song:1"), true)
        nd.release()
        await model.favouriteMirrorSettled()
        #expect(!nd.hostWrites.contains { $0.hasPrefix("192.168.1.2 ") }, "nothing reaches the signed-out account: \(nd.hostWrites)")
        #expect(nd.hostWrites == ["192.168.1.3 star:nd-1"])
        #expect(model.favouriteMirror.ledger?.navidromeAccount == accountB)
        let scope = try #require(model.navidromeScope)
        #expect(FavouriteMirrorFile(root: f.tmp, scope: scope, account: accountB).load().entry(.song, "song:1")?.done == true)
        #expect(FavouriteMirrorFile(root: f.tmp, scope: scope, account: accountA).load().entry(.song, "song:1")?.done != true,
                "A's list keeps its own state")
        #expect(model.favouriteMirrorWaiting == 0)
    }

    /// I2: a search that fills its page proves nothing: the item waits. The artist is in the query to keep pages small.
    @Test func mirror_fullPageWaits() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        for i in 2...50 { nd.addSong("nd-\(i)", title: "Other \(i)") }
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes.isEmpty && model.favouriteMirror.waiting == 1)
        let query = nd.searches.last.flatMap { MirrorNavidrome.id($0, ["query"]) }
        #expect(query == "Artist One Lullaby")
    }

    /// M1: two Aurral items that match one Navidrome item: the second never pairs with it, and an unfavourite of one
    /// never unstars what the other still wants.
    @Test func mirror_oneNavidromeItemTwoAurralItems() async throws {
        let model = try await beside()
        defer { model.signOut() }
        f.library.setSongs([.init(id: "song:1", title: "Lullaby"), .init(id: "song:3", title: "Lullaby")])
        nd.addSong("nd-1")
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        await model.setFavourite(.song("song:3"), false)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"], "song:1 still wants nd-1 favourited")
        await model.setFavourite(.song("song:3"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"])
        #expect(try ledger(model).entry(.song, "song:3")?.navidromeId == nil, "never paired with song:1's item")
        #expect(model.favouriteMirror.waiting == 1)
    }

    /// M2: re-proving a lost answer drops the pair only when Navidrome says the item is gone; another refusal keeps it.
    @Test func mirror_reproveRefusalKeepsThePair() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        nd.loseNextAnswer(applied: false)
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        nd.setSongReadError(50)   // "not authorised", not "not found"
        model.runFavouriteMirrorPass(force: true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"], "nothing sent while the re-proof is refused")
        let entry = try #require(try ledger(model).entry(.song, "song:1"))
        #expect(entry.navidromeId == "nd-1" && entry.sending)
        nd.setSongReadError(nil)
        model.runFavouriteMirrorPass(force: true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1", "star:nd-1"] && nd.starred == ["nd-1"])
    }

    /// M4: the Navidrome account's Finds and Discover libraries unknown (several folders, none learnt): nothing is
    /// searched or sent, the favourite waits, and it counts as tried. M3: an unfavourite that couldn't be searched waits.
    @Test func mirror_unknownLibrariesWait() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        nd.setFolders([1, 2])
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.searches.isEmpty && nd.writes.isEmpty && model.favouriteMirror.waiting == 1)
        #expect(try ledger(model).entry(.song, "song:1")?.tried == clock)
        await model.setFavourite(.song("song:2"), false)
        await model.favouriteMirrorSettled()
        #expect(try ledger(model).entry(.song, "song:2")?.wants == false, "kept: nothing proved Navidrome lacks it")
        // Folders unreadable: tried all the same.
        nd.setDown(true)
        clock += 2 * 86_400
        model.runFavouriteMirrorPassIfDue()
        await model.favouriteMirrorSettled()
        #expect(try ledger(model).entry(.song, "song:1")?.tried == clock)
    }

    /// M4: with the account's libraries known, the search is limited to the main ones (never Finds).
    @Test func mirror_findsLibraryNeverSearched() async throws {
        let model = try await beside()
        defer { model.signOut() }
        let account = try #require(model.favouriteMirrorAccount)
        f.defaults.set([1, 2], forKey: AppModel.musicFoldersKey(account))
        f.defaults.set(2, forKey: AppModel.findsLibraryKey(account))
        nd.setFolders([1, 2])
        nd.addSong("nd-1")
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        let folders = nd.searches.last.map { r in
            URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "musicFolderId" }
                .compactMap(\.value) ?? []
        }
        #expect(folders == ["1"])
        #expect(nd.writes == ["star:nd-1"])
        // A folder Magpie hasn't seen (it could be a new Finds library): wait.
        nd.setFolders([1, 2, 3])
        nd.addSong("nd-2", title: "Sunday", duration: 199)
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"] && model.favouriteMirror.waiting == 1)
    }

    /// M7: a favourite also tries what is due (a session in the car never "becomes active").
    @Test func mirror_favouriteAlsoTriesWhatIsDue() async throws {
        let model = try await beside()
        defer { model.signOut() }
        await model.setFavourite(.song("song:1"), true)
        await model.favouriteMirrorSettled()
        nd.addSong("nd-1")
        clock += 25 * 3_600
        await model.setFavourite(.song("song:2"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"] && model.favouriteMirror.waiting == 1)
    }

    /// M8: the recording-id rung end to end in the app: Navidrome's rows for the recording, Finds' left out, the lowest
    /// id of the rest.
    @Test func mirror_songByRecordingIdInApp() async throws {
        let model = try await beside()
        defer { model.signOut() }
        let rec = "11111111-1111-1111-1111-111111111111"
        let mock = MockTransport()
        mock.stub(pathSuffix: "/rest/ping", body: AurralOnlyFixture.ok)
        mock.stub(method: "POST", pathSuffix: "/auth/login", body: AurralOnlyFixture.loginJSON)
        mock.stub(pathSuffix: "/api/song") { r in
            guard MirrorNavidrome.id(r, ["mbz_recording_id"]) == rec else {
                return MockTransport.Response(status: 200, body: Data("[]".utf8), headers: [:])
            }
            let rows: [[String: Any]] = [["id": "nd-9", "title": "Lullaby", "mbzRecordingID": rec, "libraryId": 1],
                                         ["id": "nd-3", "title": "Lullaby", "mbzRecordingID": rec, "libraryId": 1],
                                         ["id": "nd-1", "title": "Lullaby", "mbzRecordingID": rec, "libraryId": 7]]
            return MockTransport.Response(status: 200, body: try JSONSerialization.data(withJSONObject: rows),
                                          headers: ["X-Total-Count": "3"])
        }
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [AurralOnlyFixture.home]),
                                     credentials: NavidromeCredentials(username: "jordan", password: "pw"), transport: mock)
        let item = FavouriteMirrorItem(kind: .song, title: "Lullaby", artist: "Artist One", duration: 200, mbid: MBID(rec))
        let found = try await model.favouriteMirrorFind(item, client: client, separate: [7])
        #expect(found == .found("nd-3"))
        #expect(mock.requests.contains { $0.url?.path.hasSuffix("/api/song") == true })
        #expect(!mock.requests.contains { $0.url?.path.hasSuffix("/rest/search3") == true }, "the recording rung answered")
    }

    // MARK: - Round 29 P (E3 m1, m2)

    /// E3 m2 (D389): an old star in flight, the owner unfavourites, then signs out of Navidrome and back in to the same
    /// account. The old chain's links stop (the mirror's epoch moved on), and the new chain waits for the star in flight
    /// to land before it re-proves: Navidrome ends up not favourited.
    @Test func mirror_sameAccountReloginOldStarInFlight() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        nd.pauseNextWrite()
        await model.setFavourite(.song("song:1"), true)
        var deadline = Date().addingTimeInterval(10)
        while nd.writesAsked == 0, Date() < deadline { await Task.yield() }
        #expect(nd.writesAsked == 1, "the star is in flight")
        await model.setFavourite(.song("song:1"), false)
        model.signOutOfNavidrome()
        try await model.connectNavidromeBeside(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        model.runFavouriteMirrorPass(force: true)
        // The new chain either re-proves at once (the old behaviour) or waits for the old links.
        deadline = Date().addingTimeInterval(10)
        while nd.songReads == 0, !model.favouriteMirror.waitingForRetired, Date() < deadline { await Task.yield() }
        nd.releaseWrite()
        await model.favouriteMirrorSettled()
        #expect(!nd.starred.contains("nd-1"), "Navidrome ends up not favourited: \(nd.writes)")
        #expect(nd.writes == ["star:nd-1", "unstar:nd-1"])
        #expect(try ledger(model).entry(.song, "song:1") == nil)
    }

    /// E3 m1 (D389): the work `forget` stops is kept only until the next work starts (which waits for it), so the
    /// list of stopped work never grows; `favouriteMirrorSettled` still waits for all of it.
    @Test func mirror_retiredWorkBounded() async throws {
        let model = try await beside()
        defer { model.signOut() }
        nd.addSong("nd-1")
        for _ in 0..<5 {
            await model.setFavourite(.song("song:1"), true)
            model.signOutOfNavidrome()
            try await model.connectNavidromeBeside(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        }
        #expect(model.favouriteMirror.retired.count <= 1, "\(model.favouriteMirror.retired.count) kept")
        model.runFavouriteMirrorPass(force: true)
        await model.favouriteMirrorSettled()
        #expect(model.favouriteMirror.retired.isEmpty)
        #expect(nd.starred == ["nd-1"] && model.favouriteMirror.waiting == 0)
    }

    // MARK: - Said once (D390)

    @Test func flowSongNoteOnce() async throws {
        let model = try await f.aurralOnly()
        defer { model.signOut() }
        f.library.setSongs([.init(id: "flow-song:f1:1", title: "Drift"), .init(id: "flow-song:f1:2", title: "Tide"),
                            .init(id: "song:1", title: "Lullaby")])
        #expect(FavouriteMirrorCopy.flowSongNote == "Favouriting a song from a flow also keeps it in your library.")
        await model.setFavourite(.song("song:1"), true)
        #expect(model.libraryEdits.notice == nil, "not a flow song")
        await model.setFavourite(.song("flow-song:f1:1"), true)
        #expect(model.libraryEdits.notice?.text == FavouriteMirrorCopy.flowSongNote)
        model.libraryEdits.notice = nil
        await model.setFavourite(.song("flow-song:f1:2"), true)
        #expect(model.libraryEdits.notice == nil, "said once per account")
        await model.favouriteMirrorSettled()
    }

    // MARK: - The four setups

    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func fourSetups_favourites(_ lidarr: Bool, _ aurral: Bool) async throws {
        if lidarr { try f.lidarrStore.save(LidarrConnection(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key")) }
        let model = f.makeModel()
        try await model.signIn(urls: [AurralOnlyFixture.home], username: "jordan", password: "pw")
        defer { model.signOut() }
        if aurral {
            _ = try await model.connectAurral(base: f.aurral.base, username: StubAurral.defaultUsername,
                                              password: StubAurral.defaultPassword)
        }
        nd.addSong("nd-1")
        await model.setFavourite(.song("nd-1"), true)
        await model.favouriteMirrorSettled()
        #expect(nd.writes == ["star:nd-1"])
        #expect(f.library.requests.isEmpty)
        #expect(model.favouriteMirror.ledger == nil && model.libraryEdits.notice == nil)
    }
}

/// Round 29 E3's cells of E1's Aurral-only matrix (plan §7.2): online, a favourite reaches Aurral and Navidrome hears
/// only the mirror's lookups and star; offline, nothing is sent anywhere.
extension AurralOnlyMatrix {
    static let mirrorPaths = ["/rest/ping", "/rest/getMusicFolders", "/rest/search3", "/rest/getSong", "/rest/getAlbum", "/rest/getArtist",
                              "/rest/star", "/rest/unstar", "/api/song", "/auth/login"]

    static var favouriteMirrorCheck: Check {
        { model, f, cell in
            // An earlier check's reachability probe may have found the library: the cell's state is set again.
            if cell.state == .automatic { model.serverReachable = false }
            #expect(model.isOffline == (cell.state != .online), "\(cell)")
            let navidromeBefore = f.transport.navidrome.requests.count
            let starredBefore = f.library.starred
            await model.setFavourite(.song("song:1"), true)
            await model.favouriteMirrorSettled()
            let heard = f.transport.navidrome.requests.dropFirst(navidromeBefore).filter { $0.url?.port == 4533 }
            switch cell.state {
            case .online:
                #expect(f.library.starred.contains("song:1"), "\(cell): the favourite reached Aurral")
                #expect(heard.allSatisfy { r in mirrorPaths.contains { r.url?.path.hasSuffix($0) == true } },
                        "\(cell): Navidrome hears only the mirror")
                if !cell.navidrome { #expect(heard.isEmpty, "\(cell): no Navidrome, nothing sent") }
                await model.setFavourite(.song("song:1"), false)
                await model.favouriteMirrorSettled()
            default:
                #expect(f.library.starred == starredBefore, "\(cell): offline, nothing sent to Aurral")
                #expect(heard.isEmpty, "\(cell): offline, nothing sent to Navidrome")
            }
        }
    }
}
