import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import os
import Testing
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt-r30","subsonicToken":"tok-r30","token":"jwt-r30","username":"jordan"}
"""#.utf8)
private let home = URL(string: "https://music.example")!

private func songJSON(_ id: String, track: Int) -> String {
    #"{"id":"\#(id)","title":"T\#(id)","artist":"Ann","artistId":"ar-ann","album":"Album al1","albumId":"al1","duration":200,"coverArt":"mf-\#(id)","track":\#(track)}"#
}

/// Holds every request until opened: a library that hasn't answered yet (the launch's login included).
private final class PageReadGate: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (open: false, waiting: [CheckedContinuation<Void, Never>]()))

    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let resumeNow = state.withLock { s -> Bool in
                if s.open { return true }
                s.waiting.append(c)
                return false
            }
            if resumeNow { c.resume() }
        }
    }

    func open() {
        let waiting = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.open = true
            defer { s.waiting = [] }
            return s.waiting
        }
        waiting.forEach { $0.resume() }
    }
}

/// What a page's load showed, in order.
@MainActor private final class Shown<Outcome> {
    var all: [Outcome] = []
}

/// Round 30 C (owner, 2026-11-30, item 7: "Ensure that the downloads section works even if the app can't connect to the
/// servers and is trying to connect for 30 seconds"): a page opened from Downloads while the library hasn't answered
/// shows the phone's copy at once, and the server's page replaces it when the library answers (D411). Against stubs.
@MainActor @Suite(.serialized) final class PhoneFirstPagesAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "PhoneFirstPagesAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "PhoneFirstPagesAppTests.\(UUID().uuidString)")!
    let transport = HostSwitchTransport()
    private let gate = PageReadGate()

    init() {
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok)
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        transport.inner.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
        transport.inner.stub(pathSuffix: "/rest/getAlbumList2",
                             body: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","albumList2":{"album":[]}}}"#.utf8))
        let songs = (1...3).map { songJSON("s\($0)", track: $0) }.joined(separator: ",")
        page("/rest/getAlbum", #""album":{"id":"al1","name":"Album al1","artist":"Ann","artistId":"ar-ann","year":2004,"songCount":3,"duration":600,"coverArt":"al-al1","song":[\#(songs)]}"#)
        page("/rest/getArtist", #""artist":{"id":"ar-ann","name":"Ann","albumCount":1,"album":[{"id":"al1","name":"Album al1","artist":"Ann","artistId":"ar-ann","year":2004,"songCount":3,"duration":600,"coverArt":"al-al1"}]}"#)
        page("/rest/getPlaylist", #""playlist":{"id":"p1","name":"Sam's mix","owner":"sam","songCount":3,"duration":600,"entry":[\#(songs)]}"#)
    }

    private func page(_ path: String, _ body: String) {
        transport.inner.stub(pathSuffix: path, body: Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(body)}}"#.utf8))
    }

    deinit {
        store.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    func makeModel() -> AppModel {
        AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                 matchIndexDirectory: nil, dataDirectory: tmp, transport: transport, probeTransport: transport,
                 engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false,
                 network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
    }

    static func song(_ id: String, track: Int) -> Song {
        Song(id: id, title: "T\(id)", artist: "Ann", artistId: "ar-ann", album: "Album al1", albumId: "al1",
             track: track, duration: 200, coverArtId: "mf-\(id)")
    }

    /// The first launch: signed in, the album and the playlist downloaded, their pages read online (recorded).
    func firstLaunch() async throws {
        let model = makeModel()
        try await model.signIn(urls: [home], username: "jordan", password: "pw")
        await model.downloads!.settled()
        model.updatePreferences { $0.downloads.preDownload = 0 }
        let songs = (1...3).map { Self.song("s\($0)", track: $0) }
        model.download(songs, reason: .album("al1"))
        model.download(songs, reason: .playlist("p1"),
                       playlist: DownloadedPlaylist(id: "p1", name: "Sam's mix", coverArtId: nil, songIds: songs.map(\.id),
                                                    savedAt: .now, owner: "sam", kind: .playlist))
        await model.downloads!.settled()
        await AlbumView.load(model, albumId: "al1") { _ in }
        await ArtistView.load(model, artistId: "ar-ann") { _ in }
        await PlaylistView.load(model, playlistId: "p1", fromPhone: false) { _ in }
        let downloads = try #require(model.downloads)
        #expect(await eventually {
            let records = await downloads.store.records()
            return records.albums["al1"] != nil && records.artists["ar-ann"] != nil && records.playlists["p1"] != nil
        })
        model.stopDownloads(erase: false)
        await model.downloadsTeardown?.value
    }

    /// The next launch, with a library that doesn't answer (until `gate.open()`).
    func relaunchUnanswered() async throws -> AppModel {
        try await firstLaunch()
        let gate = self.gate
        transport.setHook { _ in await gate.wait() }
        let model = makeModel()
        model.resumeSavedSession()
        let downloads = try #require(model.downloads)
        #expect(await eventually { downloads.isStarted }, "the phone's store opens without the library")
        return model
    }

    func isChecking(_ outcome: AlbumView.Outcome?) -> Bool {
        if case .shown(let s)? = outcome { s.source == .phoneChecking } else { false }
    }

    // MARK: - D411

    /// RED before D411: the read waited for the launch's login (and then its own deadline) before the phone's copy.
    @Test func albumFromThePhoneWhileTheLibraryHasntAnswered() async throws {
        let model = try await relaunchUnanswered()
        let shown = Shown<AlbumView.Outcome>()
        let load = Task { await AlbumView.load(model, albumId: "al1") { shown.all.append($0) } }
        #expect(await eventually(1) { self.isChecking(shown.all.first) }, "the phone's copy within a second")
        if case .shown(let page)? = shown.all.first { #expect(page.album.songs?.map(\.id) == ["s1", "s2", "s3"]) }
        gate.open()
        await load.value
    }

    @Test func artistFromThePhoneWhileTheLibraryHasntAnswered() async throws {
        let model = try await relaunchUnanswered()
        let shown = Shown<ArtistView.Outcome>()
        let load = Task { await ArtistView.load(model, artistId: "ar-ann") { shown.all.append($0) } }
        #expect(await eventually(1) {
            if case .shown(let page)? = shown.all.first { page.source == .phoneChecking } else { false }
        })
        gate.open()
        await load.value
    }

    @Test func playlistFromThePhoneWhileTheLibraryHasntAnswered() async throws {
        let model = try await relaunchUnanswered()
        let shown = Shown<PlaylistView.Outcome>()
        let load = Task { await PlaylistView.load(model, playlistId: "p1", fromPhone: false) { shown.all.append($0) } }
        #expect(await eventually(1) {
            if case .shown(let page)? = shown.all.first { page.source == .phoneChecking && page.songs.count == 3 } else { false }
        })
        gate.open()
        await load.value
    }

    /// When the library answers, the server's page replaces the copy in place.
    @Test func serverReplacesInPlace() async throws {
        let model = try await relaunchUnanswered()
        let shown = Shown<AlbumView.Outcome>()
        let load = Task { await AlbumView.load(model, albumId: "al1") { shown.all.append($0) } }
        #expect(await eventually(1) { self.isChecking(shown.all.first) })
        gate.open()
        await load.value
        guard case .shown(let last)? = shown.all.last else { Issue.record("nothing shown last"); return }
        #expect(last.source == .server && last.album.songs?.count == 3)
        #expect(shown.all.count == 2, "the copy, then the server's page: nothing else")
    }

    /// Played from the copy: the server's page waits for the next visit, so nothing moves under the song playing.
    @Test func playingFromTheCopyKeepsIt() async throws {
        let model = try await relaunchUnanswered()
        let shown = Shown<AlbumView.Outcome>()
        let load = Task { await AlbumView.load(model, albumId: "al1") { shown.all.append($0) } }
        #expect(await eventually(1) { self.isChecking(shown.all.first) })
        if case .shown(let copy)? = shown.all.first { model.play(copy.album.songs ?? [], startAt: 0) }
        gate.open()
        await load.value
        // Fix round 1 (M2): the library answered, so the copy stays with no note (no false "couldn't reach").
        #expect(shown.all.count == 2, "the checking copy, then the same copy without its note")
        if case .shown(let kept)? = shown.all.last {
            #expect(kept.source == .phone && kept.album.songs?.map(\.id) == ["s1", "s2", "s3"])
        } else { Issue.record("nothing kept") }
        // The next visit: the server's page.
        var next: AlbumView.Outcome?
        await AlbumView.load(model, albumId: "al1") { next = $0 }
        if case .shown(let page)? = next { #expect(page.source == .server) } else { Issue.record("no next page") }
    }

    /// Fix round 1 (I1): opened while the launch's login is pending, the copy says "Checking your library…" (no Try
    /// again), never the couldn't-reach note; that comes only when the read gets no answer (D341).
    @Test func checkingNoteUntilTheReadFails() async throws {
        let model = try await relaunchUnanswered()
        let shown = Shown<AlbumView.Outcome>()
        let load = Task { await AlbumView.load(model, albumId: "al1") { shown.all.append($0) } }
        #expect(await eventually(1) { self.isChecking(shown.all.first) })
        #expect(OfflinePageCopy.checkingLibrary == "Checking your library\u{2026}")
        transport.setDown(["music.example"])   // the library doesn't answer: the read fails
        gate.open()
        await load.value
        guard case .shown(let last)? = shown.all.last else { Issue.record("nothing shown last"); return }
        #expect(last.source == .phoneCopy, "now the couldn't-reach note, with Try again")
        #expect(OfflinePageCopy.phoneCopy == "Couldn\u{2019}t reach your library. Showing what\u{2019}s on this phone.")
    }

    /// A page with nothing on the phone waits for the library, as before.
    @Test func nothingOnThePhoneWaits() async throws {
        let model = try await relaunchUnanswered()
        let shown = Shown<AlbumView.Outcome>()
        let load = Task { await AlbumView.load(model, albumId: "al-elsewhere") { shown.all.append($0) } }
        // Nothing is shown while the library hasn't answered (checked once the other pages would have shown).
        #expect(await eventually(1) { self.isChecking(shown.all.first) } == false)
        #expect(shown.all.isEmpty)
        gate.open()
        await load.value
    }

    /// Signed in and answered: the server's page only, as before.
    @Test func answeredLibraryShowsTheServersPageOnly() async throws {
        let model = makeModel()
        try await model.signIn(urls: [home], username: "jordan", password: "pw")
        await model.downloads!.settled()
        await model.reconnectNow()
        model.download([Self.song("s1", track: 1)], reason: .song)
        await model.downloads!.settled()
        let shown = Shown<AlbumView.Outcome>()
        await AlbumView.load(model, albumId: "al1") { shown.all.append($0) }
        #expect(shown.all.count == 1)
        if case .shown(let page)? = shown.all.first { #expect(page.source == .server) }
    }
}
