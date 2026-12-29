import DesignSystem
import Foundation
import MagpieCore
import MagpieTestSupport
import os
import Playback
import Search
import SwiftUI
import Testing
import UIKit
@testable import Magpie

private let loginJSON = Data(#"""
{"id":"u1","isAdmin":true,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
"""#.utf8)
private let home = URL(string: "http://nas.local:4533")!   // a home address: plain http needs no consent

private func ok(_ body: String = "") -> Data {
    Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"\#(body.isEmpty ? "" : "," + body)}}"#.utf8)
}

/// Round 47 A2 (owner, 2026-12-29: "you move to the position that has that letter then you can scroll up or down in the
/// alphabet"; "the albums and artists that are spelt with cyrillic or chinese characters … need an appropriate letter to
/// press"; D724–D728): the real phone screens, hosted in an iPhone-sized window over a fake library of 5,000 artists,
/// 20,000 albums and 100,000 songs, jumped through the bar's own touch path (`LetterIndexDriver`). A letter shows the
/// whole list, opened at the letter with its header at the top; nothing is filtered; names in other alphabets have the
/// globe after Z.
@MainActor @Suite(.serialized) final class LetterJumpRound47AppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "LetterJumpRound47-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "LetterJumpRound47.\(UUID().uuidString)")!
    let transport = HostSwitchTransport()
    /// Fix round 1 (M5): a Songs page read from this offset answers 500.
    let failingSongStart = OSAllocatedUnfairLock<Int?>(initialState: nil)

    deinit {
        store.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - The library

    /// `hash` names filed under "#", `perLetter` for each of A to Z, then `pastZ` in other alphabets (Cyrillic first,
    /// then Chinese, as the server orders them), every one unique and in the server's order.
    nonisolated static func names(hash: Int, perLetter: Int, pastZ: Int) -> [String] {
        (0..<hash).map { String(format: "%04d Days", $0) }
            + (UInt8(ascii: "A")...UInt8(ascii: "Z")).flatMap { c in
                (0..<perLetter).map { String(format: "%@ane %04d", String(UnicodeScalar(c)), $0) }
            }
            + (0..<pastZ / 2).map { String(format: "Ящик %04d", $0) }
            + (0..<(pastZ - pastZ / 2)).map { String(format: "周杰 %04d", $0) }
    }

    nonisolated static let artistNames = names(hash: 120, perLetter: 180, pastZ: 200)        // 5,000
    nonisolated static let albumNames = names(hash: 400, perLetter: 750, pastZ: 100)         // 20,000
    nonisolated static let songNames = names(hash: 1_000, perLetter: 3_800, pastZ: 200)      // 100,000
    nonisolated static let genreNames = names(hash: 10, perLetter: 20, pastZ: 30)            // 560

    /// Where `letter` ("#", A–Z, "~") starts in `names` (the server's offset).
    nonisolated static func start(of letter: String, in names: [String]) -> Int {
        let rank = LetterIndex.barLetters.firstIndex(of: letter) ?? 0
        return names.firstIndex { LetterIndex.rank($0) >= rank } ?? names.count
    }

    nonisolated static func query(_ request: URLRequest) -> [String: String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { a, _ in a }
    }

    /// Signed in to the fake library. `albums`: the albums' names (the server's order) when not the 20,000.
    func signedInModel(albums: [String] = LetterJumpRound47AppTests.albumNames) async throws -> AppModel {
        let artists = Self.artistNames, songs = Self.songNames, genres = Self.genreNames
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok())
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        transport.inner.stub(pathSuffix: "/rest/getAlbumList2") { request in
            let q = LetterJumpRound47AppTests.query(request)
            guard q["type"] == "alphabeticalByName" else { return .init(status: 200, body: ok(#""albumList2":{"album":[]}"#)) }
            let size = min(max(Int(q["size"] ?? "") ?? 10, 0), 500), offset = max(Int(q["offset"] ?? "") ?? 0, 0)
            let rows = (min(offset, albums.count)..<min(offset + size, albums.count)).map { i in
                #"{"id":"al\#(i)","name":"\#(albums[i])","artist":"Corin Hale","artistId":"ar1","songCount":10,"duration":2400}"#
            }
            return .init(status: 200, body: ok(#""albumList2":{"album":[\#(rows.joined(separator: ","))]}"#))
        }
        transport.inner.stub(pathSuffix: "/rest/getArtists") { _ in
            let rows = artists.enumerated().map { #"{"id":"ar\#($0.offset)","name":"\#($0.element)","albumCount":1}"# }
            return .init(status: 200, body: ok(#""artists":{"index":[{"name":"all","artist":[\#(rows.joined(separator: ","))]}]}"#))
        }
        transport.inner.stub(pathSuffix: "/rest/getPlaylists") { _ in
            let rows = artists.enumerated().map {
                #"{"id":"pl\#($0.offset)","name":"\#($0.element)","songCount":3,"duration":600,"owner":"jordan"}"#
            }
            return .init(status: 200, body: ok(#""playlists":{"playlist":[\#(rows.joined(separator: ","))]}"#))
        }
        transport.inner.stub(pathSuffix: "/rest/getGenres") { _ in
            let rows = genres.map { #"{"value":"\#($0)","songCount":3,"albumCount":1}"# }
            return .init(status: 200, body: ok(#""genres":{"genre":[\#(rows.joined(separator: ","))]}"#))
        }
        let failing = failingSongStart
        transport.inner.stub(pathSuffix: "/api/song") { request in
            let q = LetterJumpRound47AppTests.query(request)
            let start = max(Int(q["_start"] ?? "") ?? 0, 0), end = max(Int(q["_end"] ?? "") ?? 0, start)
            if failing.withLock({ $0 }) == start, end - start > LetterNameBlocks.blockSize {
                return .init(status: 500, body: Data("{}".utf8))
            }
            let rows = (min(start, songs.count)..<min(end, songs.count)).map { i in
                #"{"id":"s\#(i)","title":"\#(songs[i])","artist":"Corin Hale","album":"Saltwater Hymns","duration":200}"#
            }
            return .init(status: 200, body: Data("[\(rows.joined(separator: ","))]".utf8),
                         headers: ["X-Total-Count": "\(songs.count)"])
        }
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: FakeFetcher())
        try await model.signIn(urls: [home], username: "jordan", password: "pw")
        model.updatePreferences { $0.layout.albumArtistsOnly = true }   // Artists reads `getArtists`
        return model
    }

    // MARK: - Hosting

    /// Pushes onto the hosted stack (Back is popping it), as opening an item does.
    @MainActor @Observable final class Path {
        var items: [Int] = []
    }

    /// Hosts `content` in an iPhone-sized window; header and first-row frames come back through the views' probe.
    private func host(_ content: some View, model: AppModel, driver: LetterIndexDriver, path: Path = Path(),
                      announce: @escaping @MainActor (String) -> Void = { _ in }) async throws -> (UIWindow, LetterFrames) {
        let frames = LetterFrames()
        // Round 47 A2 fix round 1: the scene on screen (another test may leave a second window's scene in the background).
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try #require(scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let root = HostedStack(path: path) { content }
            .environment(model)
            .environment(\.songIsDownloaded, model.songIsDownloaded)
            .magpieTheme(Theme())
            .environment(\.letterLayoutProbe) { id, frame in frames.report(id, frame) }
            .environment(\.letterIndexDriver, driver)
            .environment(\.letterJumpAnnouncer, announce)
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        return (window, frames)
    }

    /// Waits for the A–Z bar, clears the frames (so only what moves counts), then touches `mark`'s slot ("#", A–Z, "~").
    private func touch(_ mark: String, _ driver: LetterIndexDriver, _ frames: LetterFrames) async {
        #expect(await eventually(10) { driver.isLive }, "the A–Z bar is on screen")
        frames.frames = [:]
        let i = CGFloat(LetterIndex.barLetters.firstIndex(of: mark) ?? 0)
        driver.touch(atBarY: LetterIndexBar.padding + (i + 0.5) * LetterIndexBar.minSlot)
    }

    /// The header of `mark` sits in the top quarter of the window (under the navigation bar and search field) with its
    /// run's first row straight below it: the jump landed on the letter, not near it, and not past its first row (a
    /// pinned header over its own run would still be at the top). `offset`: the header must name that server offset (a
    /// paged list opened at the letter, no estimate).
    @discardableResult
    private func expectLanded(_ frames: LetterFrames, _ mark: String, offset: Int? = nil, gap: CGFloat = 32,
                              _ what: String) async -> Bool {
        let prefix = offset.map { "letter-header-\(mark)-\($0)" } ?? "letter-header-\(mark)-"
        var landed = await eventually(15) { Self.landedHeader(frames, prefix: prefix, exact: offset != nil, gap: gap) != nil }
        // And it stays there once the list has settled (a page read above it, the landing check's repeats).
        if landed {
            await settled { frames.frames.filter { $0.key.hasPrefix("letter-") }.description }
            landed = Self.landedHeader(frames, prefix: prefix, exact: offset != nil, gap: gap) != nil
        }
        let near = frames.frames.filter { $0.key.hasPrefix("letter-") && !$0.value.isNull && $0.value.minY < 874 / 3 }
        #expect(landed, "\(what): \(mark)'s header isn't at the top with its first row under it: \(near)")
        return landed
    }

    /// The landed header's id and frame, if any.
    private static func landedHeader(_ frames: LetterFrames, prefix: String, exact: Bool, gap: CGFloat) -> (String, CGRect)? {
        frames.frames.first { key, f in
            guard exact ? key == prefix : key.hasPrefix(prefix), !f.isNull, f.minY > 0, f.minY < 874 / 4,
                  let row = frames.frames["letter-first-" + key], !row.isNull else { return false }
            return row.minY >= f.maxY - 1 && row.minY <= f.maxY + gap
        }.map { ($0.key, $0.value) }
    }

    /// Every mark, far jumps both ways, the ends and the marks next to each other.
    static let everyMark = ["M", "#", "~", "A", "Z", "B", "W", "C", "X", "D", "Y", "E", "V", "F", "U", "G", "T", "H",
                            "S", "I", "R", "J", "Q", "K", "P", "L", "O", "N"]

    // MARK: - In-memory lists land on their headers (D722)

    @Test func everyLetterLandsWithItsHeaderAtTheTop_Artists() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(ArtistsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the artists")
        #expect(Set(Self.everyMark) == Set(LetterIndex.barLetters))
        for mark in Self.everyMark {
            await touch(mark, driver, frames)
            await expectLanded(frames, mark, "Artists, \(mark)")
        }
    }

    @Test func everyLetterLandsWithItsHeaderAtTheTop_Playlists() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(PlaylistsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the playlists")
        for mark in Self.everyMark {
            await touch(mark, driver, frames)
            await expectLanded(frames, mark, "Playlists, \(mark)")
        }
    }

    @Test func everyLetterLandsWithItsHeaderAtTheTop_AllGenres() async throws {
        let model = try await signedInModel()
        model.updatePreferences { $0.genres.mode = .all }
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(GenresView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "All genres")
        for mark in Self.everyMark {
            await touch(mark, driver, frames)
            await expectLanded(frames, mark, "All genres, \(mark)")
        }
    }

    @Test func everyLetterLandsWithItsHeaderAtTheTop_DownloadsAlbums() async throws {
        let model = try await signedInModel()
        await model.downloads!.settled()
        model.updatePreferences { $0.downloads.preDownload = 0 }
        // 192 albums, one song each; enough in other alphabets that their run can reach the top of the screen.
        let names = Self.names(hash: 6, perLetter: 6, pastZ: 30)
        for (i, name) in names.enumerated() {
            let song = Song(id: "d\(i)", title: "T\(i)", artist: "Sam", artistId: "ar-sam", album: name, albumId: "dal\(i)",
                            track: 1, duration: 200)
            model.download([song], reason: .album("dal\(i)"))
        }
        await model.downloads!.settled()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(DownloadsView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "Downloads › Albums")
        for mark in Self.everyMark {
            await touch(mark, driver, frames)
            await expectLanded(frames, mark, gap: 48, "Downloads › Albums, \(mark)")
        }
    }

    // MARK: - Paged lists open at the letter (D721)

    /// Library › Songs: once the starts are found, M opens the window at M's first song: its header names M's server
    /// offset, with that song straight under it.
    @Test func songsLetterOpensAtItsFirstSong_noEstimate() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(SongsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: Self.songNames.count)
        #expect(await eventually(60) { cache.starts.count == 27 }, "every start found: \(cache.starts.count)")
        for mark in ["M", "C", "~", "#", "Z", "N"] {
            await touch(mark, driver, frames)
            await expectLanded(frames, mark, offset: Self.start(of: mark, in: Self.songNames), "Songs, \(mark)")
        }
    }

    @Test(arguments: [AlbumCoverSize.large, .small])
    func albumsLetterOpensAtItsFirstAlbum_smallAndLargeCovers(covers: AlbumCoverSize) async throws {
        let model = try await signedInModel()
        model.updatePreferences { $0.layout.albumCovers = covers }
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(AlbumsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        for mark in ["R", "E", "#", "~", "Q"] {
            await touch(mark, driver, frames)
            await expectLanded(frames, mark, offset: Self.start(of: mark, in: Self.albumNames), gap: 48,
                               "Albums (\(covers)), \(mark)")
        }
    }

    /// Names in other alphabets: the globe after Z opens Albums at the first Cyrillic album, and the Chinese ones follow
    /// in the same run.
    @Test func otherAlphabetsReachesTheCyrillicAndChineseAlbums() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(AlbumsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let start = Self.start(of: "~", in: Self.albumNames)
        #expect(Self.albumNames[start].hasPrefix("Ящик") && Self.albumNames.last?.hasPrefix("周杰") == true)
        await touch("~", driver, frames)
        await expectLanded(frames, "~", offset: start, gap: 48, "Albums, Other alphabets")
        let read = transport.inner.requests.contains { r in
            r.url?.path.hasSuffix("/rest/getAlbumList2") == true && Self.query(r)["offset"] == "\(start)"
        }
        #expect(read, "the page holding the Cyrillic and Chinese albums was read from their start")
    }

    /// The open D425 case: a letter straight after a "#" name the server sorts after Z ("“Heroes”" before I, "¡Viva la
    /// Vida!" before W) lands on the letter (it was a known issue before round 47).
    @Test func aLetterAfterAPastZHashNameLandsRight() async throws {
        let model = try await signedInModel(albums: LetterJumpAppTests47.serverOrdered)
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(AlbumsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        for letter in ["S", "T", "I", "G", "W", "C"] {
            await touch(letter, driver, frames)
            await expectLanded(frames, letter, gap: 48, "server order, \(letter)")
        }
    }

    /// The page reads of Library › Songs so far (a page is `songsPageSize` rows; a seek reads a block of eight; other
    /// readers in the app read other sizes).
    private func songPageReads() -> [Int] {
        transport.inner.requests.compactMap { request in
            guard request.url?.path.hasSuffix("/api/song") == true else { return nil }
            let q = Self.query(request)
            let start = Int(q["_start"] ?? "") ?? 0, end = Int(q["_end"] ?? "") ?? 0
            return end - start == AppModel.songsPageSize ? start : nil
        }
    }

    /// The page reads of Library › Albums so far (`albumsPageSize` albums; a seek reads a block of eight).
    private func albumPageReads() -> [Int] {
        transport.inner.requests.compactMap { request in
            guard request.url?.path.hasSuffix("/rest/getAlbumList2") == true else { return nil }
            let q = Self.query(request)
            guard q["type"] == "alphabeticalByName", Int(q["size"] ?? "") == AppModel.albumsPageSize else { return nil }
            return Int(q["offset"] ?? "")
        }
    }

    /// Fix round 1 (I1; D721's fallback): a known letter is its page and the page before it (two reads), the list lands
    /// on the letter, and nothing more is read once it has settled (no earlier page straight after a jump).
    @Test func aKnownLetterIsItsPageAndThePageBefore_andNothingMore() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(SongsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { self.songPageReads().count >= 1 }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: Self.songNames.count)
        #expect(await eventually(60) { cache.starts.count == 27 })
        let m = Self.start(of: "M", in: Self.songNames), h = Self.start(of: "H", in: Self.songNames)
        let before = songPageReads().count
        await touch("M", driver, frames)
        await expectLanded(frames, "M", offset: m, "M")
        await settled { "\(self.songPageReads().count) \(self.scrollView(in: window)?.contentOffset.y ?? 0)" }
        #expect(songPageReads().dropFirst(before).sorted() == [m - 100, m], "M: \(songPageReads().dropFirst(before))")
        let afterM = songPageReads().count
        await touch("H", driver, frames)
        await expectLanded(frames, "H", offset: h, "H")
        await settled { "\(self.songPageReads().count) \(self.scrollView(in: window)?.contentOffset.y ?? 0)" }
        #expect(songPageReads().dropFirst(afterM).sorted() == [h - 100, h], "H: \(songPageReads().dropFirst(afterM))")
    }

    // MARK: - Scrolling up from a jump (D721)

    /// Polls until `read` gives the same answer forty times running (the layout has settled, and a landing check's
    /// repeats, about 64 ms, are over), or 5 seconds pass.
    private func settled(_ read: @escaping () -> String) async {
        var last = read(), same = 0
        _ = await eventually(5) {
            let now = read()
            same = now == last ? same + 1 : 0
            last = now
            return same >= 40
        }
    }

    /// Scrolls up to the top of what is held until a page is asked for: in steps the list sees one by one, as a finger
    /// would, and if that hasn't reached it, straight to the top (the two simulators take a program's scroll
    /// differently: iOS 27 puts a single jump of the offset back, iOS 26.2 sometimes the steps).
    private func scrollUpToTheTop(in window: UIWindow) async throws {
        let scroll = try #require(scrollView(in: window))
        let top = -scroll.adjustedContentInset.top
        let reads = songPageReads().count
        for _ in 0..<3 where songPageReads().count == reads {
            for _ in 0..<60 where scroll.contentOffset.y > top + 1 && songPageReads().count == reads {
                let target = max(top, scroll.contentOffset.y - 400)
                scroll.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                var held = 0
                _ = await eventually(1) {   // the list has seen this step (its offset holds) before the next
                    held = abs(scroll.contentOffset.y - target) < 1 ? held + 1 : 0
                    return held >= 3 || self.songPageReads().count != reads
                }
            }
            guard songPageReads().count == reads else { return }
            scroll.setContentOffset(CGPoint(x: 0, y: top), animated: false)
            _ = await eventually(2) { self.songPageReads().count != reads }
        }
    }

    /// The scroll view the hosted list scrolls in (SwiftUI's own, a `UIScrollView`): the tallest one.
    private func scrollView(in window: UIWindow) -> UIScrollView? {
        func all(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(window).max { $0.contentSize.height < $1.contentSize.height }
    }

    /// Scrolling up from M reads the songs before M's start, a page at a time, as they are needed.
    @Test func scrollingUpFromAJumpReadsEarlierSongs() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(SongsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: Self.songNames.count)
        #expect(await eventually(60) { cache.starts.count == 27 })
        let m = Self.start(of: "M", in: Self.songNames)
        await touch("M", driver, frames)
        await expectLanded(frames, "M", offset: m, "M")
        #expect(songPageReads().contains(m - 100), "the page before M came with M")
        for step in 1...3 {
            // To the top of what is held ("Loading earlier songs…"): the page before is read, and it arrives.
            await settled { "\(self.scrollView(in: window)?.contentOffset.y ?? 0)" }
            let height = try #require(scrollView(in: window)).contentSize.height
            try await scrollUpToTheTop(in: window)
            let page = m - 100 * (step + 1)
            #expect(await eventually(10) { self.songPageReads().contains(page) }, "page \(page) after \(songPageReads().suffix(4))")
            #expect(await eventually(10) { (self.scrollView(in: window)?.contentSize.height ?? 0) > height + 3_000 },
                    "page \(page) is in")
        }
        let lHeader = frames.frames.keys.contains { $0.hasPrefix("letter-header-L-") }
        #expect(lHeader, "L's songs are on screen above M's")
    }

    /// Fix round 1 (I1; D721's fallback): after a jump the list stays where it landed and reads no earlier page until it
    /// is scrolled up: "Loading earlier songs…" is a page above, out of sight.
    @Test func aJumpReadsNoEarlierPageUntilScrolledUp() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(SongsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: Self.songNames.count)
        #expect(await eventually(60) { cache.starts.count == 27 })
        let m = Self.start(of: "M", in: Self.songNames)
        let before = songPageReads().count
        let asked = OSAllocatedUnfairLock<Date?>(initialState: nil)
        transport.setHook { request in
            guard request.url?.path.hasSuffix("/api/song") == true,
                  LetterJumpRound47AppTests.query(request)["_start"] == "\(m - 100)" else { return }
            asked.withLock { $0 = $0 ?? Date() }
        }
        defer { transport.setHook(nil) }
        frames.firstAtTop = [:]
        await touch("M", driver, frames)
        let header = "letter-header-M-\(m)"
        await expectLanded(frames, "M", offset: m, "M")
        let landed = try #require(frames.frames[header])
        let height = try #require(scrollView(in: window)).contentSize.height
        await settled { "\(self.songPageReads().count) \(String(describing: frames.frames[header]))" }
        #expect(songPageReads().dropFirst(before).sorted() == [m - 100, m], "\(songPageReads().dropFirst(before))")
        let now = try #require(scrollView(in: window)).contentSize.height
        #expect(abs(now - height) < 200, "no page arrived above after the jump: \(height) → \(now)")
        // The page before came with the jump, before M landed, never after it (what pushed the rows down).
        let askedAt = try #require(asked.withLock { $0 }, "the page before M was read")
        let landedAt = try #require(frames.firstAtTop[header])
        #expect(askedAt < landedAt, "the page before M was read after M landed")
        #expect(frames.frames[header].map { abs($0.minY - landed.minY) <= 1 } == true, "M stayed where it landed")
        #expect(frames.frames["letter-earlier-row"]?.isNull != false, "the loading row is out of sight")
    }

    /// The same for Albums, large and small covers.
    @Test(arguments: [AlbumCoverSize.large, .small])
    func aJumpReadsNoEarlierPageUntilScrolledUp_Albums(covers: AlbumCoverSize) async throws {
        let model = try await signedInModel()
        model.updatePreferences { $0.layout.albumCovers = covers }
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(AlbumsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let cache = model.letterPositionCache(kind: "albums", total: nil)
        #expect(await eventually(60) { cache.starts.count == 27 })
        let r = Self.start(of: "R", in: Self.albumNames), size = AppModel.albumsPageSize
        let before = albumPageReads().count
        let asked = OSAllocatedUnfairLock<Date?>(initialState: nil)
        let earlier = "\(r - size)"
        transport.setHook { request in
            guard request.url?.path.hasSuffix("/rest/getAlbumList2") == true,
                  LetterJumpRound47AppTests.query(request)["offset"] == earlier else { return }
            asked.withLock { $0 = $0 ?? Date() }
        }
        defer { transport.setHook(nil) }
        frames.firstAtTop = [:]
        await touch("R", driver, frames)
        let header = "letter-header-R-\(r)"
        await expectLanded(frames, "R", offset: r, gap: 48, "R")
        let landed = try #require(frames.frames[header])
        let height = try #require(scrollView(in: window)).contentSize.height
        await settled { "\(self.albumPageReads().count) \(String(describing: frames.frames[header]))" }
        let now = try #require(scrollView(in: window)).contentSize.height
        #expect(abs(now - height) < 200, "\(covers): no page arrived above after the jump: \(height) → \(now)")
        let askedAt = try #require(asked.withLock { $0 }, "the page before R was read")
        let landedAt = try #require(frames.firstAtTop[header])
        #expect(askedAt < landedAt, "\(covers): the page before R was read after R landed")
        #expect(albumPageReads().dropFirst(before).sorted() == [r - size, r], "\(covers): \(albumPageReads().dropFirst(before))")
        #expect(frames.frames[header].map { abs($0.minY - landed.minY) <= 1 } == true, "\(covers): R stayed where it landed")
    }

    /// Fix round 1 (D728): scrolled up to "Loading earlier songs…" and left still, the page before is read once, and the
    /// row that was first goes back to the top (the loading row out of sight again), so nothing else is read.
    @Test func atTheTopAndStillTheRowThatWasFirstIsPutBack() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(SongsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: Self.songNames.count)
        #expect(await eventually(60) { cache.starts.count == 27 })
        let m = Self.start(of: "M", in: Self.songNames)
        await touch("M", driver, frames)
        await expectLanded(frames, "M", offset: m, "M")
        await settled { "\(self.scrollView(in: window)?.contentOffset.y ?? 0)" }
        frames.frames["letter-earlier-row"] = nil
        try await scrollUpToTheTop(in: window)
        // (The page is asked for as the list comes within a quarter screen of its top, so the row may not have reached
        // the top quarter by then; it was laid out.)
        #expect(await eventually(5) { frames.frames.keys.contains("letter-earlier-row") },
                "Loading earlier songs… was reached")
        #expect(await eventually(10) { self.songPageReads().contains(m - 200) }, "the page before is read")
        await settled { "\(self.songPageReads().count) \(self.scrollView(in: window)?.contentOffset.y ?? 0)" }
        let row = frames.frames["letter-earlier-row"]
        #expect(row == nil || row?.isNull == true || (row?.maxY ?? 0) < 0, "put back: the loading row is out of sight")
        #expect(!songPageReads().contains(m - 300), "one page, no more: \(songPageReads().suffix(4))")
    }

    /// Fix round 1 (M5): a far letter that can't be read is said to VoiceOver, once, with the usual words.
    @Test func aFarLetterThatFailsIsAnnounced() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let said = Said()
        let (window, frames) = try await host(SongsListView(), model: model, driver: driver, announce: { said.lines.append($0) })
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: Self.songNames.count)
        #expect(await eventually(60) { cache.starts.count == 27 })
        let w = Self.start(of: "W", in: Self.songNames)
        failingSongStart.withLock { $0 = w }
        await touch("W", driver, frames)
        #expect(await eventually(10) { said.lines.count == 1 }, "announced: \(said.lines)")
        #expect(["Something went wrong. Try again in a moment.", "Your music server isn't answering right now."]
                    .contains(said.lines.first ?? ""), "the usual words: \(said.lines)")
        failingSongStart.withLock { $0 = nil }
    }

    // MARK: - Back, search, and no filter left

    /// Opening something and coming Back keeps the list where it was: nothing is read again, nothing restored by letter.
    @Test func backKeepsThePlace() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let path = Path()
        let (window, frames) = try await host(SongsListView(), model: model, driver: driver, path: path)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: Self.songNames.count)
        #expect(await eventually(60) { cache.starts.count == 27 })
        let t = Self.start(of: "T", in: Self.songNames)
        await touch("T", driver, frames)
        await expectLanded(frames, "T", offset: t, "T")
        _ = await eventually(3) { self.songPageReads().contains(t - 100) }
        await settled { "\(self.scrollView(in: window)?.contentOffset.y ?? 0)" }   // the page before T is in above it
        let reads = songPageReads().count
        let place = try #require(scrollView(in: window)).contentOffset
        path.items = [1]
        #expect(await eventually(5) { !driver.isLive }, "the list went under the pushed page")
        path.items = []
        #expect(await eventually(5) { driver.isLive }, "back on the list")
        await settled { "\(self.scrollView(in: window)?.contentOffset.y ?? 0)" }
        let back = try #require(scrollView(in: window)).contentOffset
        #expect(abs(back.y - place.y) <= 1, "the list is where it was: \(place) → \(back)")
        #expect(songPageReads().count == reads, "nothing read again")
    }

    /// The kind search field (a `UITextField` under SwiftUI's `TextField`).
    private func searchField(in window: UIWindow) -> UITextField? {
        func all(_ view: UIView) -> [UITextField] { ((view as? UITextField).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(window).first
    }

    /// A typed search covers the list (D224): the bar goes; when it's cleared the list is where it was.
    @Test func searchStillCoversTheList() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, frames) = try await host(ArtistsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(20) { frames.frames["letter-header-#-0"] != nil }, "the artists")
        await touch("P", driver, frames)
        await expectLanded(frames, "P", "P")
        let field = try #require(searchField(in: window), "the Search artists field")
        field.becomeFirstResponder()
        field.insertText("lane")
        #expect(await eventually(5) { !driver.isLive }, "the bar goes under the results")
        frames.frames = [:]
        for _ in 0..<4 { field.deleteBackward() }
        #expect(await eventually(5) { driver.isLive }, "the bar is back")
        field.resignFirstResponder()
        let landed = await eventually(3) {
            frames.frames.isEmpty || Self.landedHeader(frames, prefix: "letter-header-P-", exact: false, gap: 32) != nil
        }
        #expect(landed, "the list is still at P: \(frames.frames)")
    }

    /// Owner: "The button to "See all letters" … should therefore be removed". No Show all, no "Showing B" bar, no
    /// letter filter left in the phone's letter UI.
    @Test func noShowAllAndNoShowingBarAnywhere() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let files = try #require(FileManager.default.enumerator(at: root.appending(path: "App"), includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for banned in ["LetterFilterCopy", "LetterFilterBar", "LetterFilterConfig", "LetterFilteredList",
                           "LetterFilterPlaceholder", "PagedLetterFilter", "letter-filter-", "PagedLetterList"] {
                #expect(!source.contains(banned), "\(file.lastPathComponent) still has \(banned)")
            }
            if source.contains(".letterIndex(") {
                #expect(!source.contains("\"Show all\"") && !source.contains("Showing "),
                        "\(file.lastPathComponent): a Show all or Showing line beside a letter bar")
            }
        }
    }
}

/// The hosted stack: the list, and a page pushed over it on demand (Back pops it).
private struct HostedStack<Content: View>: View {
    @Bindable var path: LetterJumpRound47AppTests.Path
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack(path: $path.items) {
            content().navigationDestination(for: Int.self) { _ in Text("An album") }
        }
    }
}

/// Round 30 F's server-ordered album names (D425): Navidrome sorts albums by a sort name (sort tag, leading quotes,
/// brackets and "¡" "¿" dropped, articles dropped, case and accents folded).
@MainActor enum LetterJumpAppTests47 {
    static let serverOrdered: [String] = {
        func key(_ name: String, _ sortName: String?) -> String {
            let s = (sortName ?? name).drop { "“”‘’'\"([{¡¿ ".contains($0) }
            return String(LetterIndex.sortName(String(s), ignoringArticles: LetterIndex.navidromeArticles))
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        var rows: [(String, String?)] = LetterJumpAppTests.names.map { ($0, nil) }
        rows += [("The Beatles", nil), ("a-ha Hunting High and Low", nil), ("Ágætis byrjun", nil), ("10cc", nil),
                 ("bjork post", nil), ("¡Forward, Russia!", nil), ("“Heroes”", nil), ("¿Quién Será?", nil),
                 ("¡Viva la Vida!", nil), ("(What's the Story) Morning Glory?", nil), ("[Mirror Ball]", nil),
                 ("'74 Jailbreak", nil), ("Magical Mystery Tour", "Beatles Magical Mystery Tour")]
        return rows.sorted { key($0.0, $0.1) < key($1.0, $1.1) }.map(\.0)
    }()
}

/// What VoiceOver was told (M5).
@MainActor final class Said {
    var lines: [String] = []
}
