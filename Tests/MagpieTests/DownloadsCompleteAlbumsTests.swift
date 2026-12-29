import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Search
import Testing
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
"""#.utf8)

/// Round 30 C (owner, 2026-11-30, item 6: "there should be a toggle in the "Albums" section to show only albums that
/// have all of the songs downloaded"): "Only complete albums" in Downloads › Albums, and the car's Downloads albums
/// follow it (D412).
@MainActor @Suite(.serialized) final class DownloadsCompleteAlbumsTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "DownloadsCompleteAlbums-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "DownloadsCompleteAlbums.\(UUID().uuidString)")!

    deinit {
        store.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    func signedIn() async throws -> AppModel {
        let transport = HostSwitchTransport()
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok)
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        transport.inner.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: FakeFetcher())
        try await model.signIn(urls: [URL(string: "https://music.example")!], username: "jordan", password: "pw")
        await model.downloads!.settled()
        model.updatePreferences { $0.downloads.preDownload = 0 }
        return model
    }

    static func song(_ id: String, album: String, track: Int) -> Song {
        Song(id: id, title: "T\(id)", artist: "Sam", artistId: "ar-sam", album: "Album \(album)", albumId: album,
             track: track, duration: 200)
    }

    func record(_ model: AppModel, _ album: String, count: Int, songs: [Song]) async throws {
        _ = try await model.downloads!.store.recordAlbum(OfflineRecords.AlbumRecord(
            album: Album(id: album, name: "Album \(album)", artist: "Sam", artistId: "ar-sam", songCount: count, duration: 1000),
            songs: songs, savedAt: .now))
    }

    func shown(_ model: AppModel, completeOnly: Bool) async -> [String] {
        await model.downloadedAlbums(in: model.offlineCatalog, completeOnly: completeOnly).map(\.id)
    }

    /// Whole (count known from the album downloaded as one), part of an album (count known from its page's record),
    /// and songs downloaded alone (count never known): only the whole one is complete.
    @Test func onlyCompleteAlbums() async throws {
        let model = try await signedIn()
        let whole = (1...2).map { Self.song("w\($0)", album: "al-whole", track: $0) }
        let part = (1...3).map { Self.song("p\($0)", album: "al-part", track: $0) }
        model.download(whole, reason: .album("al-whole"))   // the count saved with the songs: 2
        model.download(Array(part.prefix(2)), reason: .album("al-part"))
        model.download([Self.song("o1", album: "al-one", track: 1)], reason: .song)
        await model.downloads!.settled()
        try await record(model, "al-part", count: 3, songs: part)   // its page read online: 3 songs
        #expect(await shown(model, completeOnly: false).sorted() == ["al-one", "al-part", "al-whole"])
        #expect(await shown(model, completeOnly: true) == ["al-whole"])
        // The rest of the part album lands: it becomes complete.
        model.download([part[2]], reason: .album("al-part"))
        await model.downloads!.settled()
        #expect(await shown(model, completeOnly: true).sorted() == ["al-part", "al-whole"])
        // A record's count (a page read online) wins over the count saved with the songs.
        try await record(model, "al-whole", count: 5, songs: whole)
        #expect(await shown(model, completeOnly: true) == ["al-part"], "the album has grown on the server: 2 of 5")
    }

    /// Round 44 L1 fix round 1 (M5; D696), Round 47 A2 (D722, D725): the letter index over Downloads › Albums runs over
    /// the list the switch shows: with "Only complete albums" on, "A" jumps to the one complete album's row, and a letter
    /// with nothing ("B") goes to the nearest one there is. Nothing is filtered: every album shown stays in the list.
    @Test func letterIndexFollowsTheCompleteOnlySwitch() async throws {
        let model = try await signedIn()
        let whole = (1...2).map { Self.song("w\($0)", album: "al-whole", track: $0) }
        model.download(whole, reason: .album("al-whole"))
        model.download([Self.song("o1", album: "al-one", track: 1)], reason: .song)
        await model.downloads!.settled()
        let catalog = await model.offlineCatalog
        for completeOnly in [false, true] {
            let albums = model.downloadedAlbums(in: catalog, completeOnly: completeOnly)
            let sections = LetterIndex.sections(albums, splitPastZ: true) { $0.name }
            #expect(albums.count == (completeOnly ? 1 : 2))
            #expect(Set(sections.map(\.key)) == ["A"], "every name starts with A")
            let jump = LetterMemoryJump(sections: sections, headed: true) { albums[$0].id }
            // Under 25 albums there are no headers: the jump goes to the row itself.
            #expect(jump.destination("A", barShown: true)?.target == albums.first?.id)
            #expect(jump.destination("B", barShown: true)?.target == albums.first?.id, "the nearest letter there is")
            #expect(sections.last?.range.upperBound == albums.count, "the whole list, nothing filtered")
        }
    }

    /// Count unknown (downloads from builds 8–9): complete while downloaded as an album and no song of it only cached.
    @Test func unknownCountRule() throws {
        /// As a build 8–9 sidecar reads: no `albumSongCount`.
        func entry(_ id: String, album: String, kind: AudioKind, reasons: [String]) throws -> AudioEntry {
            let json = #"{"songId":"\#(id)","quality":"original","fileName":"\#(id).flac","size":1,"kind":"\#(kind.rawValue)","reasons":[\#(reasons.joined(separator: ","))],"downloadedAt":0,"metadata":{"songId":"\#(id)","title":"T","artist":"Sam","artistId":"ar-sam","album":"A","albumId":"\#(album)","duration":200}}"#
            return try JSONDecoder().decode(AudioEntry.self, from: Data(json.utf8))
        }
        func asAlbum(_ id: String) -> String { #"{"album":{"_0":"\#(id)"}}"# }
        let song = #"{"song":{}}"#
        let index = try DownloadIndex(entries: [
            entry("a1", album: "al-a", kind: .download, reasons: [asAlbum("al-a")]),
            entry("b1", album: "al-b", kind: .download, reasons: [asAlbum("al-b")]),
            entry("b2", album: "al-b", kind: .cache, reasons: []),
            entry("c1", album: "al-c", kind: .download, reasons: [song]),
        ], playlists: [])
        #expect(index.isComplete(albumId: "al-a", knownCount: nil), "downloaded as an album, nothing only cached")
        #expect(!index.isComplete(albumId: "al-b", knownCount: nil), "a song of it is only cached")
        #expect(!index.isComplete(albumId: "al-c", knownCount: nil), "songs downloaded alone: never known whole")
        #expect(index.isComplete(albumId: "al-c", knownCount: 1), "a known count decides")
        #expect(!index.isComplete(albumId: "al-a", knownCount: 2))
        #expect(!index.isComplete(albumId: "nothing", knownCount: nil))
    }

    /// The car's Downloads albums follow the same switch, remembered on this phone.
    @Test func carFollows() async throws {
        let model = try await signedIn()
        model.download([Self.song("w1", album: "al-whole", track: 1)], reason: .album("al-whole"))
        model.download([Self.song("p1", album: "al-part", track: 1)], reason: .album("al-part"))
        await model.downloads!.settled()
        try await record(model, "al-part", count: 2, songs: [Self.song("p1", album: "al-part", track: 1)])
        let car = CarPlayLibraryAdapter(model: model)
        #expect(!model.downloadsCompleteAlbumsOnly, "off by default")
        #expect(await car.downloadedAlbums().map(\.id).sorted() == ["al-part", "al-whole"])
        model.downloadsCompleteAlbumsOnly = true
        #expect(defaults.bool(forKey: "magpie.downloads.completeAlbumsOnly"), "remembered on this phone")
        #expect(await car.downloadedAlbums().map(\.id) == ["al-whole"])
        model.downloadsCompleteAlbumsOnly = false
        #expect(await car.downloadedAlbums().map(\.id).sorted() == ["al-part", "al-whole"])
    }

    /// Fix round 1 (task M5): the switch is what hides an incomplete album: with it off every album shows; with it on the
    /// complete one shows, the incomplete one doesn't, and a song of it on the phone only as cache doesn't make it whole.
    @Test func switchHidesIncompleteAndCacheDoesNotCount() async throws {
        let model = try await signedIn()
        model.download([Self.song("w1", album: "al-whole", track: 1)], reason: .album("al-whole"))
        model.download([Self.song("c1", album: "al-cached", track: 1)], reason: .album("al-cached"))
        await model.downloads!.settled()
        try await record(model, "al-cached", count: 2,
                         songs: [Self.song("c1", album: "al-cached", track: 1), Self.song("c2", album: "al-cached", track: 2)])
        let file = tmp.appending(path: "incoming-c2")
        try Data(count: 64).write(to: file)
        _ = try await model.downloads!.store.add(file, metadata: AudioMetadata(Self.song("c2", album: "al-cached", track: 2)),
                                                quality: .original, kind: .cache, reason: nil, fileExtension: "flac",
                                                downloadsLimit: nil)
        await model.downloads!.refresh()
        #expect(await model.downloads!.store.entry(songId: "c2")?.kind == .cache, "the second song is only cached")
        #expect(await shown(model, completeOnly: false).sorted() == ["al-cached", "al-whole"])
        #expect(await shown(model, completeOnly: true) == ["al-whole"], "1 of 2 downloaded: the cached song doesn't count")
        let car = CarPlayLibraryAdapter(model: model)
        model.downloadsCompleteAlbumsOnly = true
        #expect(await car.downloadedAlbums().map(\.id) == ["al-whole"])
    }

    @Test func copy() {
        #expect(DownloadsFilterCopy.completeOnly == "Only complete albums")
        #expect(DownloadsFilterCopy.completeOnlyHint == "Shows albums with every song on this iPhone")
        #expect(DownloadsFilterCopy.noneComplete == "No complete albums yet")
        #expect(DownloadsFilterCopy.noneCompleteDetail == "Albums show here once every song is on this iPhone.")
    }
}
