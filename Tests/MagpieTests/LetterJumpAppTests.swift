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

/// Round 30 F (owner item 13, 2026-11-30): the real Library screens, hosted in an iPhone-sized window over a fake
/// library far bigger than a page, jumped by the A–Z bar's own touch path (`LetterIndexDriver`: a touch at a letter's
/// place in the bar, through the bar's mapping and pick): each letter lands on its header at the top of the list, from
/// the first touch, across server pages, with small covers, and on Artists, Songs and Playlists (D424, D425).
@MainActor @Suite(.serialized) final class LetterJumpAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "LetterJumpAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "LetterJumpAppTests.\(UUID().uuidString)")!
    let transport = HostSwitchTransport()

    /// 13 "#" names, then 12 for each letter A to Z (325), in the server's order (no leading articles).
    static let names: [String] = (1...13).map { String(format: "%02d Days", $0) }
        + (UInt8(ascii: "A")...UInt8(ascii: "Z")).flatMap { c in
            (1...12).map { String(format: "%@ane %02d", String(UnicodeScalar(c)), $0) }
        }

    deinit {
        store.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    nonisolated static func query(_ request: URLRequest) -> [String: String] {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { a, _ in a }
    }

    /// Signed in to a fake library of 325 albums, artists, songs and playlists named as `names`.
    func signedInModel(names: [String] = LetterJumpAppTests.names) async throws -> AppModel {
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok())
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        transport.inner.stub(pathSuffix: "/rest/getAlbumList2") { request in
            let q = LetterJumpAppTests.query(request)
            guard q["type"] == "alphabeticalByName" else { return .init(status: 200, body: ok(#""albumList2":{"album":[]}"#)) }
            let size = min(max(Int(q["size"] ?? "") ?? 10, 0), 500), offset = max(Int(q["offset"] ?? "") ?? 0, 0)
            let rows = (min(offset, names.count)..<min(offset + size, names.count)).map { i in
                #"{"id":"al\#(i)","name":"\#(names[i])","artist":"Corin Hale","artistId":"ar1","songCount":10,"duration":2400}"#
            }
            return .init(status: 200, body: ok(#""albumList2":{"album":[\#(rows.joined(separator: ","))]}"#))
        }
        transport.inner.stub(pathSuffix: "/rest/getArtists") { _ in
            let rows = names.enumerated().map { #"{"id":"ar\#($0.offset)","name":"\#($0.element)","albumCount":1}"# }
            return .init(status: 200, body: ok(#""artists":{"index":[{"name":"all","artist":[\#(rows.joined(separator: ","))]}]}"#))
        }
        transport.inner.stub(pathSuffix: "/rest/getPlaylists") { _ in
            let rows = names.enumerated().map {
                #"{"id":"pl\#($0.offset)","name":"\#($0.element)","songCount":3,"duration":600,"owner":"jordan"}"#
            }
            return .init(status: 200, body: ok(#""playlists":{"playlist":[\#(rows.joined(separator: ","))]}"#))
        }
        transport.inner.stub(pathSuffix: "/api/song") { request in
            let q = LetterJumpAppTests.query(request)
            let start = max(Int(q["_start"] ?? "") ?? 0, 0), end = max(Int(q["_end"] ?? "") ?? 0, start)
            let rows = (min(start, names.count)..<min(end, names.count)).map { i in
                #"{"id":"s\#(i)","title":"\#(names[i])","artist":"Corin Hale","album":"Saltwater Hymns","duration":200}"#
            }
            return .init(status: 200, body: Data("[\(rows.joined(separator: ","))]".utf8),
                         headers: ["X-Total-Count": "\(names.count)"])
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

    /// Hosts `content` in an iPhone-sized window; header frames come back through the views' probe.
    private func host(_ content: some View, model: AppModel, driver: LetterIndexDriver)
        async throws -> (UIWindow, LetterFrames) {
        let frames = LetterFrames()
        // Round 47 A2 fix round 1: the scene on screen (another test may leave a second window's scene in the background).
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try #require(scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let root = NavigationStack { content }
            .environment(model)
            .environment(\.songIsDownloaded, model.songIsDownloaded)
            .magpieTheme(Theme())
            .environment(\.letterLayoutProbe) { id, frame in frames.frames[id] = frame }
            .environment(\.letterIndexDriver, driver)
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        return (window, frames)
    }

    /// Waits for the A–Z bar, then touches `letter` in the middle of its slot (down and up).
    private func touch(_ letter: String, _ driver: LetterIndexDriver) async {
        #expect(await eventually(10) { driver.isLive }, "the A–Z bar is on screen")
        let i = CGFloat(LetterIndexBar.letters.firstIndex(of: letter) ?? 0)
        driver.touch(atBarY: LetterIndexBar.padding + (i + 0.5) * LetterIndexBar.minSlot)
    }

    /// Round 44 L1 (owner, 2026-12-21; D697, D698): Library › Songs over a fake server: once the background finder has every
    /// letter's start (single-row reads), a letter is exactly one page read from its start, and a second known letter one
    /// more. (What is on screen is asserted by the UI tests, which can read it; a hosted window can't.)
    @Test func songsLetterIsOnePageReadOnceTheStartIsKnown() async throws {
        let model = try await signedInModel()
        let driver = LetterIndexDriver()
        let (window, _) = try await host(SongsListView(), model: model, driver: driver)
        defer { window.isHidden = true }
        #expect(await eventually(10) { self.pageReads() >= 1 }, "the first page")
        let cache = model.letterPositionCache(kind: "songs", total: 325)
        #expect(await eventually(30) { cache.starts.count == 27 }, "every letter's start is found: \(cache.starts.count)")
        #expect(cache.starts[13] == 13 + 12 * 12, "M starts after 13 numbers and A to L: \(cache.starts[13] ?? -1)")
        let before = pageReads()
        await touch("M", driver)
        // Round 47 A2 fix round 1 (D721's fallback): the letter's page and the one before it (the window opens a page above
        // the letter, so nothing is read above the rows once it has landed).
        #expect(await eventually(10) { self.pageReads() - before == 2 }, "two page reads for a known start")
        await touch("H", driver)
        #expect(await eventually(10) { self.pageReads() - before == 4 }, "and two more for the next letter")
    }

    /// The page reads of Songs so far (a page is 100 rows; a seek reads one).
    private func pageReads() -> Int {
        transport.inner.requests.filter { request in
            guard request.url?.path.hasSuffix("/api/song") == true else { return false }
            let q = LetterJumpAppTests.query(request)
            return (Int(q["_end"] ?? "") ?? 0) - (Int(q["_start"] ?? "") ?? 0) > 1
        }.count
    }
}

/// Header frames on screen, by id.
@MainActor final class LetterFrames {
    var frames: [String: CGRect] = [:]
    /// Round 47 A2 fix round 1: when each id was first reported on screen in the top quarter of the window.
    var firstAtTop: [String: Date] = [:]

    func report(_ id: String, _ frame: CGRect) {
        frames[id] = frame
        if !frame.isNull, frame.minY > 0, frame.minY < 874 / 4, firstAtTop[id] == nil { firstAtTop[id] = Date() }
    }
}
