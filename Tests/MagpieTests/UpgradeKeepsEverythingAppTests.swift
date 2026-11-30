import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Playback
import Testing
import UIKit
@testable import Magpie

/// Round 30 C (owner, 2026-11-30, item 3: "When the app is updated, none of the downloaded music, cached music or
/// artworks should be lost. This includes when moving from test flight to a production build eventually."): a launch
/// over build 31's files keeps every one of them (D408, D409), the scope formula is pinned by golden values, and the
/// app-side formats (artwork names, the quick grid, flow plays, queued downloads, preferences) still read.
///
/// The fixtures in `Packages/MagpieKit/Tests/Fixtures/compat-b31` were written by `writeFixtures` below from
/// f317b13's encoders (run once with `TEST_RUNNER_MAGPIE_WRITE_COMPAT_B31=1`). They are never rewritten to make a
/// later build pass: a format change ships a migration and a new fixture folder beside this one.
@MainActor @Suite(.serialized) final class UpgradeKeepsEverythingAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "UpgradeKeepsEverything-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "UpgradeKeepsEverything.\(UUID().uuidString)")!
    let fm = FileManager.default

    static let base = URL(string: "https://music.example")!
    static let username = "jordan"
    /// `FindsSetupStore.navidromeScope(music.example, jordan)` in build 31.
    nonisolated static let scope = "26c7e64d5f9fb2b890f2ca18"
    /// Another account's folder left on the phone: kept (D408).
    static let otherScope = "0123456789abcdef01234567"
    nonisolated static let fixedDate = Date(timeIntervalSince1970: 1_795_000_000)

    static var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Packages/MagpieKit/Tests/Fixtures/compat-b31", directoryHint: .isDirectory)
    }

    deinit {
        store.clear()
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Golden values

    @Test func scopeFormulaIsPinned() {
        #expect(FindsSetupStore.navidromeScope(base: Self.base, username: Self.username) == Self.scope)
        #expect(FindsSetupStore.navidromeScope(base: URL(string: "https://music.example/")!, username: Self.username)
                == Self.scope, "a trailing slash is the same account")
        #expect(FindsSetupStore.navidromeScope(base: URL(string: "HTTPS://Music.Example")!, username: Self.username)
                == Self.scope, "the address in another case is the same account")
        #expect(AppModel.libraryScope(base: Self.base, username: Self.username, source: .navidrome) == Self.scope)
        #expect(AppModel.libraryScope(base: Self.base, username: "Jordan", source: .aurralOnly) == "c3cab3404d48a4e2e450c18c")
        #expect(FindsSetupStore.navidromeScope(base: URL(string: "https://nas.local:4533")!, username: Self.username)
                == "b3f613611ccd2514dafebf1d")
    }

    @Test func artworkNamesArePinned() throws {
        #expect(ArtworkDiskCache.fileName(coverArtId: "al-1", size: 300)
                == "c1d41929ff97f93837401fe6c023049b9e603172a4775dfd4774c343af0059ad")
        #expect(ArtworkDiskCache.fileName(coverArtId: "al-1", size: 120)
                == "2d12567772d4cd5292899a23e2ebd2fe9a7c087fab5891d2c6b5a6c6c053aa16")
        let folder = Self.fixtures.appending(path: "Magpie/Artwork/\(Self.scope)")
        for size in [120, 300, 600, 1000] {
            let name = ArtworkDiskCache.fileName(coverArtId: "al-1", size: size)
            #expect(fm.fileExists(atPath: folder.appending(path: name).path), "build 31's cover at \(size) px is found by name")
        }
        // The sweep and the artwork cache agree where artwork lives: a tombstoned scope's artwork goes.
        let scoped = ArtworkDiskCache.folder(root: tmp).appending(path: Self.otherScope)
        try fm.createDirectory(at: scoped, withIntermediateDirectories: true)
        try AudioScopes.tombstone(root: tmp, scope: Self.otherScope)
        AudioScopes.sweep(root: tmp, keeping: Self.scope)
        #expect(!fm.fileExists(atPath: scoped.path))
    }

    // MARK: - App-side formats

    @Test func quickGridAndFlowPlaysRead() {
        let root = Self.fixtures
        let grid = QuickAccessStore(root: root, scope: Self.scope).load()
        #expect(grid.map(\.id) == ["album-al-1", "playlist-p-1"])
        #expect(grid.first?.title == "First Light" && grid.first?.subtitle == "Sam" && grid.first?.playedAt == Self.fixedDate)
        let plays = FlowPlaysStore(root: root, scope: Self.scope).load()
        #expect(plays == ["flow-1": Self.fixedDate, "flow-2": Self.fixedDate.addingTimeInterval(-60)])
    }

    @Test func queuedDownloadsRead() throws {
        let data = try Data(contentsOf: Self.fixtures.appending(path: "Magpie/Audio/\(Self.scope)/\(DownloadManager.pendingName)"))
        let pending = try JSONDecoder().decode([DownloadManager.PendingJob].self, from: data)
        #expect(pending.map(\.metadata.songId) == ["s-9"])
        #expect(pending.first?.reason == .album("al-2") && pending.first?.quality == .original && pending.first?.full == nil)
    }

    @Test func preferencesRead() throws {
        let saved = UserDefaults(suiteName: "UpgradeKeepsEverything.prefs.\(UUID().uuidString)")!
        for area in [PlaybackPreferences.key, DownloadPreferences.key, LayoutPreferences.key, ScrobblePreferences.key,
                     GenrePreferences.key, CarPlayPreferences.key] {
            let data = try Data(contentsOf: Self.fixtures.appending(path: "Preferences/\(area).json"))
            saved.set(data, forKey: area)
        }
        let read = PreferencesStore(defaults: saved).load()
        #expect(read == Self.fixturePreferences.normalisedForTests)
        #expect(read.downloads.concurrent == 4 && read.downloads.quality == .aacHigh && read.playback.cellular == .opusMedium)
    }

    // MARK: - A launch over build 31's files

    /// RED before D408 for the other account's folder (the sweep deleted it); the signed-in scope's files were kept.
    @Test func launchOverBuild31FilesKeepsEveryFile() async throws {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fm.copyItem(at: Self.fixtures.appending(path: "Magpie"), to: tmp.appending(path: "Magpie"))
        let other = tmp.appending(path: "Magpie/Audio/\(Self.otherScope)")
        try fm.copyItem(at: tmp.appending(path: "Magpie/Audio/\(Self.scope)"), to: other)
        try fm.copyItem(at: tmp.appending(path: "Magpie/Artwork/\(Self.scope)"),
                        to: tmp.appending(path: "Magpie/Artwork/\(Self.otherScope)"))
        let before = listing()

        let fetcher = FakeFetcher(); fetcher.hold(after: 0)   // the queued download stays queued: nothing new lands
        let model = try await signedIn(fetcher: fetcher)
        #expect(model.navidromeScope == Self.scope, "the same account reads the same folder")
        let downloads = try #require(model.downloads)
        #expect(await eventually { downloads.isStarted })
        #expect(await eventually { fetcher.inFlight == 1 }, "build 31's queued download is picked up again")

        let entries = await downloads.store.entries()
        #expect(entries.count == 5)
        #expect(entries.filter { $0.kind == .download }.count == 4 && entries.filter { $0.kind == .cache }.count == 1)
        #expect(downloads.localFiles.count == 5)
        #expect(await downloads.store.playlists().map(\.id) == ["p-1"])
        #expect(await downloads.store.records().albums.keys.contains("al-1"))
        #expect(await downloads.store.savedLyrics(songId: "s-1")?.lyrics?.lines.count == 2)

        let after = listing()
        let missing = before.subtracting(after)
        #expect(missing.isEmpty, "every file of build 31 is still there: \(missing.sorted())")
        model.downloads?.cancelAll()
        fetcher.release()
    }

    /// The sign-out's tombstone is on disk the moment it returns, before anything is erased; the erase then takes the
    /// audio, the artwork and the tombstone (D408).
    @Test func signOutTombstonesBeforeItErases() async throws {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fm.copyItem(at: Self.fixtures.appending(path: "Magpie"), to: tmp.appending(path: "Magpie"))
        let fetcher = FakeFetcher(); fetcher.hold(after: 0)
        let model = try await signedIn(fetcher: fetcher)
        let downloads = try #require(model.downloads)
        #expect(await eventually { downloads.isStarted })
        let audio = tmp.appending(path: "Magpie/Audio/\(Self.scope)")
        let artwork = tmp.appending(path: "Magpie/Artwork/\(Self.scope)")
        let tombstone = tmp.appending(path: "Magpie/Audio/.erase-\(Self.scope)")
        model.signOut()
        #expect(fm.fileExists(atPath: tombstone.path), "written before the erase starts")
        #expect(fm.fileExists(atPath: artwork.path), "fix round 1 (M1): the artwork is still there when the tombstone lands")
        fetcher.release()
        #expect(await eventually { !self.fm.fileExists(atPath: audio.path) && !self.fm.fileExists(atPath: artwork.path) })
        #expect(await eventually { !self.fm.fileExists(atPath: tombstone.path) })
    }

    /// A sign-out killed after its tombstone: the next sign-in finishes the erase before the store opens.
    @Test func killedSignOutIsFinishedAtTheNextSignIn() async throws {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fm.copyItem(at: Self.fixtures.appending(path: "Magpie"), to: tmp.appending(path: "Magpie"))
        try AudioScopes.tombstone(root: tmp, scope: Self.scope)
        let model = try await signedIn(fetcher: FakeFetcher())
        let downloads = try #require(model.downloads)
        #expect(await eventually { downloads.isStarted })
        #expect(await downloads.store.entries().isEmpty, "the owner signed out: that music went")
        #expect(!fm.fileExists(atPath: tmp.appending(path: "Magpie/Audio/.erase-\(Self.scope)").path))
        #expect(!fm.fileExists(atPath: tmp.appending(path: "Magpie/Artwork/\(Self.scope)").path))
    }

    /// Fix round 1 (security CM1): a tombstoned scope is erased before its store is built, so a store asked at once
    /// never reads the old index.
    @Test func tombstonedScopeIsErasedBeforeItsStoreOpens() async throws {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fm.copyItem(at: Self.fixtures.appending(path: "Magpie"), to: tmp.appending(path: "Magpie"))
        let index = tmp.appending(path: "Magpie/Audio/\(Self.scope)/index.json")
        #expect(fm.fileExists(atPath: index.path))
        try AudioScopes.tombstone(root: tmp, scope: Self.scope)
        let model = try await signedIn(fetcher: FakeFetcher())
        let downloads = try #require(model.downloads)
        #expect(await downloads.store.entries().isEmpty, "asked at once: the old index is gone already")
        #expect(!fm.fileExists(atPath: index.path))
        #expect(!AudioScopes.isTombstoned(root: tmp, scope: Self.scope))
        await model.downloadsTeardown?.value
        #expect(await downloads.store.entries().isEmpty)
    }

    /// Fix round 1 (security CM2): a tombstoned scope whose erase fails is never opened: downloads stay off this session
    /// and the tombstone stays; the next start erases it, and a download made after that survives a further sweep.
    @Test func failedEraseLeavesDownloadsOff() async throws {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fm.copyItem(at: Self.fixtures.appending(path: "Magpie"), to: tmp.appending(path: "Magpie"))
        try AudioScopes.tombstone(root: tmp, scope: Self.scope)
        let audio = tmp.appending(path: "Magpie/Audio")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: audio.path)   // the scope folder can't be removed
        let first = try await signedIn(fetcher: FakeFetcher())
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: audio.path)
        #expect(first.downloads == nil, "no store or manager under a tombstone")
        #expect(AudioScopes.isTombstoned(root: tmp, scope: Self.scope), "kept for the next start")
        // Fix round 2 (R1, no dead buttons): Download isn't offered, and the line says why.
        #expect(first.downloadsUnavailable && !DownloadButton.isOffered(first))
        // Fix round 3: nor the flow's Download capsule, nor a song menu's Download item.
        #expect(!DiscoverPlaylistView.showsDownloadToPhone(first) && !SongDownloadMenuItem.isOffered(first))
        #expect(DownloadsUnavailableLine.text == "Downloads can\u{2019}t start right now. Close and reopen Magpie to try again.")
        #expect(DownloadsUnavailableLine.symbol == "exclamationmark.triangle")
        // Back in the foreground with the erase now possible: downloads start, the line goes, Download is offered.
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(await eventually { first.downloads != nil }, "the foreground retry starts downloads")
        #expect(!first.downloadsUnavailable && DownloadButton.isOffered(first))
        #expect(DiscoverPlaylistView.showsDownloadToPhone(first) && SongDownloadMenuItem.isOffered(first))
        #expect(!AudioScopes.isTombstoned(root: tmp, scope: Self.scope))
        let retried = try #require(first.downloads)
        #expect(await eventually { retried.isStarted })
        first.download([Self.song("s-retry", track: 8)], reason: .song)
        await retried.settled()
        #expect(await retried.store.entry(songId: "s-retry") != nil, "downloads work after the retry")
        first.stopDownloads(erase: false)
        await first.downloadsTeardown?.value

        let next = try await signedIn(fetcher: FakeFetcher())
        let downloads = try #require(next.downloads, "the erase succeeds: downloads on")
        #expect(!AudioScopes.isTombstoned(root: tmp, scope: Self.scope))
        #expect(await eventually { downloads.isStarted })
        #expect(await downloads.store.entries().map(\.songId) == ["s-retry"], "the signed-out music went; the retry's download stays")
        next.download([Self.song("s-new", track: 7)], reason: .song)
        await downloads.settled()
        #expect(await downloads.store.entry(songId: "s-new") != nil)
        AudioScopes.sweep(root: tmp, keeping: Self.otherScope)
        let reread = AudioStore(root: tmp, scope: Self.scope)
        await reread.load()
        #expect(await reread.entries().map(\.songId).sorted() == ["s-new", "s-retry"],
                "no tombstone outlived the erase: a further sweep keeps the new download")
    }

    @Test func scopesAreLowercaseHex() {
        for scope in [Self.scope, AppModel.libraryScope(base: Self.base, username: "Jordan", source: .aurralOnly),
                      FindsSetupStore.navidromeScope(base: URL(string: "https://nas.local:4533")!, username: "sam")] {
            #expect(scope.wholeMatch(of: /[0-9a-f]{24}/) != nil, "\(scope) is the shape AudioScopes accepts (CL4)")
        }
    }

    // MARK: - Helpers

    func signedIn(fetcher: FakeFetcher) async throws -> AppModel {
        let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
        let login = Data(#"""
        {"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
        """#.utf8)
        let transport = HostSwitchTransport()
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok)
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: login)
        transport.inner.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport,
                             probeTransport: transport, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false, network: FakeNetwork(.wifi),
                             audioFetcher: fetcher)
        try await model.signIn(urls: [Self.base], username: Self.username, password: "pw")
        return model
    }

    /// Every file under `Magpie/Audio` and `Magpie/Artwork`, with the size of each audio and artwork file.
    func listing() -> Set<String> {
        var out = Set<String>()
        for part in ["Audio", "Artwork"] {
            let folder = tmp.appending(path: "Magpie/\(part)")
            guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { continue }
            for case let file as URL in walk {
                guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                let relative = String(file.path.dropFirst(folder.path.count))
                // The store's own JSON may be rewritten in place (same content, other key order): names only.
                let sized = file.pathExtension == "json" ? "" : "#\(values.fileSize ?? -1)"
                out.insert(part + relative + sized)
            }
        }
        return out
    }

    // MARK: - Writing the fixtures (once, from f317b13)

    static var fixturePreferences: Preferences {
        var p = Preferences.standard
        p.downloads.concurrent = 4
        p.downloads.quality = .aacHigh
        p.downloads.keepFavourites = true
        p.playback.cellular = .opusMedium
        p.layout.albumArtistsOnly = true
        p.scrobbling.viaListenBrainz = true
        return p
    }

    static func song(_ id: String, track: Int, album: String = "al-1") -> Song {
        Song(id: id, title: "Song \(track)", artist: "Sam", artistId: "ar-1", album: "First Light", albumId: album,
             track: track, disc: 1, duration: 200 + Double(track), suffix: "flac", bitRate: 900, coverArtId: "mf-\(id)",
             genre: "Folk", replayGain: ReplayGain(trackGain: -6.5, albumGain: -7, trackPeak: 0.9, albumPeak: 0.95))
    }

    /// Off unless `MAGPIE_WRITE_COMPAT_B31=1`: writes the build-31 fixtures with this build's encoders.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAGPIE_WRITE_COMPAT_B31"] == "1"))
    func writeFixtures() async throws {
        let out = tmp.appending(path: "compat-b31")
        let audioStore = AudioStore(root: out, scope: Self.scope, now: { Self.fixedDate })
        await audioStore.load()
        let songs = (1...3).map { Self.song("s-\($0)", track: $0) }
        func add(_ song: Song, kind: AudioKind, reason: DownloadReason?, quality: StreamQuality, ext: String,
                 albumCount: Int? = nil) async throws {
            let file = out.appending(path: "incoming-\(song.id)")
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            try Data(repeating: UInt8(song.track ?? 0), count: 512 + (song.track ?? 0)).write(to: file)
            var metadata = AudioMetadata(song)
            metadata.albumCoverArtId = albumCount == nil ? nil : "al-1"
            metadata.albumSongCount = albumCount
            metadata.samplingRate = 44_100
            metadata.bitDepth = 16
            try await audioStore.add(file, metadata: metadata, quality: quality, kind: kind, reason: reason,
                                     fileExtension: ext, downloadsLimit: nil)
        }
        for song in songs { try await add(song, kind: .download, reason: .album("al-1"), quality: .original, ext: "flac", albumCount: 3) }
        try await add(Self.song("s-4", track: 4, album: "al-2"), kind: .download, reason: .song, quality: .aacHigh, ext: "aac")
        try await audioStore.addReason(.favourites, songIds: ["s-4"])
        try await add(Self.song("s-5", track: 5, album: "al-3"), kind: .cache, reason: nil, quality: .mp3Medium, ext: "mp3")
        try await audioStore.markPlayed(songId: "s-5")
        let playlist = DownloadedPlaylist(id: "p-1", name: "Late nights", coverArtId: "pl-1", songIds: ["s-1", "s-4"],
                                          savedAt: Self.fixedDate, owner: "jordan", kind: .playlist, changed: Self.fixedDate)
        try await audioStore.savePlaylist(playlist)
        try await audioStore.addReason(.playlist("p-1"), songIds: ["s-1", "s-4"])
        try await audioStore.saveCover(Data(repeating: 0xFF, count: 300), coverArtId: "al-1")
        let album = Album(id: "al-1", name: "First Light", artist: "Sam", artistId: "ar-1", year: 2024, songCount: 3,
                          duration: 606, coverArtId: "al-1")
        _ = try await audioStore.recordAlbum(OfflineRecords.AlbumRecord(album: album, songs: songs, savedAt: Self.fixedDate))
        _ = try await audioStore.recordArtist(OfflineRecords.ArtistRecord(
            artist: Artist(id: "ar-1", name: "Sam", albumCount: 1, coverArtId: "ar-1"), albums: [album], savedAt: Self.fixedDate))
        _ = try await audioStore.recordPlaylist(playlist)
        _ = try await audioStore.saveLyrics(OfflineLyrics(
            songId: "s-1", source: .library,
            lyrics: Lyrics(synced: true, lines: [LyricLine(start: 0, text: "Morning"), LyricLine(start: 4.5, text: "comes")]),
            savedAt: Self.fixedDate))
        let pending = [DownloadManager.PendingJob(metadata: AudioMetadata(Self.song("s-9", track: 9, album: "al-2")),
                                                  reason: .album("al-2"), quality: .original, playlistId: nil, full: nil)]
        try AtomicFile.write(pending, to: audioStore.directory.appending(path: DownloadManager.pendingName))

        let artwork = ArtworkDiskCache(root: out)
        for size in [120, 300, 600, 1000] {
            await artwork.save(Data(repeating: UInt8(size % 255), count: size), scope: Self.scope, coverArtId: "al-1",
                               size: size, generation: 0)
        }
        QuickAccessStore(root: out, scope: Self.scope).save([
            RecentPlay(kind: .album, itemId: "al-1", title: "First Light", subtitle: "Sam", coverArtId: "al-1", playedAt: Self.fixedDate),
            RecentPlay(kind: .playlist, itemId: "p-1", title: "Late nights", subtitle: nil, coverArtId: "pl-1",
                       playedAt: Self.fixedDate.addingTimeInterval(-120)),
        ])
        FlowPlaysStore(root: out, scope: Self.scope).save(["flow-1": Self.fixedDate, "flow-2": Self.fixedDate.addingTimeInterval(-60)])
        let prefsFolder = out.appending(path: "Preferences")
        try fm.createDirectory(at: prefsFolder, withIntermediateDirectories: true)
        let p = Self.fixturePreferences
        let areas: [(String, Data?)] = [
            (LayoutPreferences.key, p.layout.encoded()), (PlaybackPreferences.key, p.playback.encoded()),
            (DownloadPreferences.key, p.downloads.encoded()), (ScrobblePreferences.key, p.scrobbling.encoded()),
            (GenrePreferences.key, p.genres.encoded()), (CarPlayPreferences.key, p.carPlay.encoded()),
        ]
        for (key, data) in areas { try #require(data).write(to: prefsFolder.appending(path: "\(key).json")) }

        if fm.fileExists(atPath: Self.fixtures.path) { try fm.removeItem(at: Self.fixtures) }
        try fm.copyItem(at: out, to: Self.fixtures)
    }
}

extension Preferences {
    /// What a load gives back for these values (each area normalised, as `PreferenceArea.decode` does).
    var normalisedForTests: Preferences {
        Preferences(layout: layout.normalised(), playback: playback.normalised(), downloads: downloads.normalised(),
                    scrobbling: scrobbling.normalised(), genres: genres.normalised(), carPlay: carPlay.normalised())
    }
}
