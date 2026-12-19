import Foundation
import os
import MagpieCore
import MagpieTestSupport
@testable import AudioMuseKit
@testable import AurralKit
@testable import LidarrKit
@testable import ListenBrainzKit
@testable import NavidromeKit

/// Round 43 I1 fix round 1 (review I1, M9; D657): what the apps' clients really send, recorded by running each one
/// against a recording transport. `IOSCallsFixtureTests` compares `ios-calls.json` with it in both directions, so a row's
/// query names and write bodies are the clients' own, not a guess.
enum IOSCallsRecorder {
    /// One recorded call: its kind, verb, path pattern (as `ios-calls.json` spells it), query names and body.
    struct Call: Sendable {
        var kind: String
        var method: String
        var pattern: String
        var query: Set<String>
        var body: Data?
    }

    /// Records every request and answers with `answer` (or the inner transport).
    final class Recorder: HTTPTransport, @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: [URLRequest]())
        private let inner: HTTPTransport?
        private let answer: @Sendable (URLRequest) -> (Int, Data, [String: String])

        init(inner: HTTPTransport? = nil, answer: @escaping @Sendable (URLRequest) -> (Int, Data, [String: String]) = { _ in (200, Data("{}".utf8), [:]) }) {
            self.inner = inner; self.answer = answer
        }

        var requests: [URLRequest] { lock.withLock { $0 } }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { $0.append(request) }
            if let inner { return try await inner.send(request) }
            let (status, body, headers) = answer(request)
            guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                                        headerFields: headers) else { throw URLError(.badURL) }
            return (body, response)
        }
    }

    static let navidromeBase = URL(string: "http://nas.local:4533")!
    static let lidarrBase = URL(string: "http://nas.local:8686")!
    static let aurralBase = URL(string: "http://aurral-stub")!
    static let hub = URL(string: "https://music.example")!
    static let mbid = MBID("8f3471b5-7e6a-48da-86a9-c1c07a0f47ae")!

    /// Every call, from every client run below.
    static func all() async -> [Call] {
        var calls: [Call] = []
        calls += await navidrome()
        calls += await aurralLibrary()
        calls += await lidarr()
        calls += await aurralWrites()
        calls += await outside()
        calls += await audioMuse()
        return calls
    }

    // MARK: - Navidrome

    static let login = Data(#"{"id":"nd-1","isAdmin":false,"name":"Jordan","username":"jordan","token":"jwt","subsonicToken":"t","subsonicSalt":"s"}"#.utf8)
    static let subsonicOK = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","openSubsonic":true}}"#.utf8)

    /// Every public NavidromeClient call, with the options that change what it sends.
    static func exercise(_ c: NavidromeClient) async -> [URL] {
        _ = try? await c.connect()
        c.setLibraryScope(1)
        _ = try? await c.capabilities()
        _ = try? await c.musicFolders()
        for type in [AlbumListType.recent, .newest, .frequent, .alphabeticalByName, .random, .starred] {
            _ = try? await c.albumList(type, size: 20, offset: 40)
        }
        _ = try? await c.albums(genre: "Rock", size: 20, offset: 0)
        _ = try? await c.songs(genre: "Rock", count: 20, offset: 0)
        _ = try? await c.genres()
        _ = try? await c.starred()
        _ = try? await c.starredInEveryLibrary()
        _ = try? await c.album(id: "al-1")
        _ = try? await c.song(id: "so-1")
        _ = try? await c.songDetails(id: "so-1")
        _ = try? await c.artists()
        _ = try? await c.artist(id: "ar-1")
        _ = try? await c.playlists()
        _ = try? await c.playlist(id: "pl-1")
        _ = try? await c.search("song")
        _ = try? await c.randomSongs(size: 20)
        _ = try? await c.extensions()
        _ = try? await c.lyrics(songId: "so-1")
        _ = try? await c.topSongs(artistName: "Artist")
        _ = try? await c.similarSongs(id: "so-1", count: 20)
        try? await c.scrobble(songId: "so-1", submission: true, at: Date(timeIntervalSince1970: 1_700_000_000))
        try? await c.scrobble(songId: "so-1", submission: false, at: nil)
        try? await c.star(id: "so-1"); try? await c.unstar(id: "so-1")
        try? await c.star(albumId: "al-1"); try? await c.unstar(albumId: "al-1")
        try? await c.star(artistId: "ar-1"); try? await c.unstar(artistId: "ar-1")
        _ = try? await c.createPlaylist(name: "Mix", songIds: ["so-1", "so-2"])
        try? await c.updatePlaylist(id: "shared:pl-1", name: "Mix 2", adding: ["so-3"], removingIndexes: [0])
        try? await c.deletePlaylist(id: "shared:pl-1")
        try? await c.startScan(target: nil)
        try? await c.startScan(targets: ["1:Artist"])
        _ = try? await c.scanStatus()
        _ = try? await c.songsPage(start: 0, end: 100)
        _ = try? await c.songTitle(at: 10)
        _ = try? await c.songs(inLibrary: 1)
        _ = try? await c.songs(recordingMBID: mbid, excludingLibrary: 2)
        _ = try? await c.songs(recordingMBID: mbid, inLibrary: 1, under: "Finds")
        _ = try? await c.songs(titled: "Song", inLibrary: 1, under: "Finds")
        _ = try? await c.allArtists()
        for sort in [GenreAlbumSort.name, .artist, .newest, .oldest, .recentlyAdded, .mostPlayed, .random] {
            let query = GenreAlbumQuery(genres: ["Rock"], sort: sort, text: "a", favouritesOnly: true, seed: 7, playedOnly: true)
            _ = try? await c.albumsPage(query, genreIds: ["g1"], start: 0, end: 100)
        }
        _ = try? await c.albumsPage(GenreAlbumQuery(genres: ["Rock"], sort: .name), genreIds: ["g1"], start: 0, end: 100)
        _ = try? await c.genreIds()
        _ = try? await c.libraries()
        _ = try? await c.nativePlaylists()
        _ = try? await c.songPlaces(ids: ["so-1"], libraries: [1])
        c.setLibraryScope(nil as Int?)
        _ = try? await c.songsPage(start: 0, end: 100)
        _ = try? await c.allArtists()
        return [c.streamURL(songId: "so-1", maxBitRate: nil, format: nil),
                c.streamURL(songId: "so-1", maxBitRate: 320, format: "mp3", timeOffset: 30),
                c.coverArtURL(id: "al-1", size: 300)].compactMap { $0 }
    }

    static func navidrome() async -> [Call] {
        let recorder = Recorder { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/auth/login") { return (200, login, [:]) }
            if path.contains("/rest/") { return (200, subsonicOK, [:]) }
            return (200, Data("[]".utf8), ["X-Total-Count": "0"])
        }
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [navidromeBase]),
                                     credentials: NavidromeCredentials(username: "jordan", password: "x"), transport: recorder)
        let urls = await exercise(client)
        return (recorder.requests + urls.map { URLRequest(url: $0) }).compactMap { call("navidrome", $0, base: navidromeBase) }
    }

    /// The Aurral library flavour (D369), against the stub, which answers as Aurral 3's `/rest` does.
    static func aurralLibrary() async -> [Call] {
        let stub = StubAurralSubsonic(base: aurralBase)
        stub.setSongs([.init(id: "song:1", title: "One")])
        let recorder = Recorder(inner: stub)
        let client = NavidromeClient(endpoint: ServerEndpoint(bases: [aurralBase]),
                                     credentials: NavidromeCredentials(username: "", password: ""), transport: recorder,
                                     flavour: .aurral(username: StubAurralSubsonic.defaultUsername, password: StubAurralSubsonic.defaultPassword))
        let urls = await exercise(client)
        var calls = (recorder.requests + urls.map { URLRequest(url: $0) }).compactMap { call("aurral", $0, base: aurralBase) }
        if let art = LibraryArtOrigin.rebuild("http://aurral-stub/rest/artistImage?id=ar-1&sig=abc", on: aurralBase),
           let recorded = call("aurral", URLRequest(url: art), base: aurralBase) {
            calls.append(recorded)
        }
        return calls
    }

    // MARK: - AudioMuse-AI

    static let audioMuseBase = URL(string: "http://nas.local:8000")!

    static func audioMuse() async -> [Call] {
        let recorder = Recorder { request in
            if request.httpMethod == "POST" { return (200, Data("{}".utf8), ["Set-Cookie": "audiomuse_jwt=a.b.c; Path=/"]) }
            return (200, Data("[]".utf8), ["Content-Type": "application/json"])
        }
        let c = AudioMuseClient(base: audioMuseBase, username: "jordan", password: "magpie-hub", transport: recorder)
        try? await c.check()
        _ = try? await c.similar(SimilarRequest(id: "so-1", n: 20, oneCopy: true, walk: true))
        return recorder.requests.compactMap { call("audiomuse", $0, base: audioMuseBase) }
    }

    // MARK: - Lidarr's reads

    static func lidarr() async -> [Call] {
        let recorder = Recorder { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/system/status") { return (200, Data(#"{"version":"3.1.0"}"#.utf8), ["Date": "Thu, 18 Dec 2026 09:00:00 GMT"]) }
            if path.hasSuffix("/history") { return (200, Data(#"{"records":[],"totalRecords":0}"#.utf8), [:]) }
            if path.hasSuffix("/blocklist") { return (200, Data(#"{"records":[],"totalRecords":0}"#.utf8), [:]) }
            if path.hasSuffix("/config/mediamanagement") { return (200, Data(#"{"recycleBin":""}"#.utf8), [:]) }
            if path.hasSuffix("/filesystem") { return (200, Data(#"{"directories":[],"files":[]}"#.utf8), [:]) }
            return (200, Data("[]".utf8), [:])
        }
        let c = LidarrClient(base: lidarrBase, apiKey: "test-key", transport: recorder)
        _ = try? await c.status(); _ = try? await c.health(); _ = try? await c.rootFolders(); _ = try? await c.checkedRootFolders()
        _ = try? await c.qualityProfiles(); _ = try? await c.metadataProfiles(); _ = try? await c.metadataProfilesJSON()
        _ = try? await c.tags(); _ = try? await c.pluginTexts(); _ = try? await c.pluginsDetected(); _ = try? await c.recycleBin()
        _ = try? await c.artistLookup(mbid: mbid); _ = try? await c.artistLookup(term: "Artist"); _ = try? await c.artistLookupJSON(mbid: mbid)
        _ = try? await c.albumOwner(releaseGroup: mbid); _ = try? await c.albumCoverURL(releaseGroup: mbid)
        _ = try? await c.search(term: "Artist"); _ = try? await c.artists(); _ = try? await c.artist(id: 7)
        _ = try? await c.album(id: 8); _ = try? await c.albums(artistId: 7)
        _ = try? await c.trackFiles(artistId: 7); _ = try? await c.trackFiles(albumId: 8); _ = try? await c.trackFile(id: 9)
        _ = try? await c.queueDetails(albumIds: [8, 9]); _ = try? await c.queueDetailsNamed()
        _ = try? await c.grabbed(downloadId: "dl-1"); _ = try? await c.grabbedAlbums(downloadId: "dl-1")
        _ = try? await c.grabbedDownloads(albumId: 8, since: Date(timeIntervalSince1970: 1_700_000_000))
        _ = try? await c.downloadClients(); _ = try? await c.historySince(Date(timeIntervalSince1970: 1_700_000_000))
        _ = try? await c.command(id: 5); _ = try? await c.commands()
        _ = try? await c.directories(in: "/music"); _ = try? await c.files(in: "/music"); _ = try? await c.contents(in: "/music")
        _ = try? await c.filesystemExists(path: "/music/samples")
        _ = try? await c.tracks(artistId: 7); _ = try? await c.tracks(albumId: 8); _ = try? await c.serverDate()
        _ = try? await c.blocklist(artistId: 7); _ = try? await c.blocklistEntries(); _ = try? await c.importedFiles(artistId: 7)
        // Provisioning reads whole JSON (A15): the paths it names, through the client's own reader.
        for path in ["qualityprofile", "qualityprofile/schema", "metadataprofile", "metadataprofile/schema"] {
            _ = try? await c.json(path)
        }
        return recorder.requests.compactMap { call("lidarr", $0, base: lidarrBase) }
    }

    // MARK: - Aurral's writes

    /// Every Aurral write the client sends, on both contracts, with its body.
    static func aurralWrites() async -> [Call] {
        let recorder = Recorder()
        let user = AurralUser(id: 1, username: "jordan", role: "admin")
        for contract in [AurralContract.v1_213, .v2_3x] {
            let session = AurralSession(username: "jordan", password: "magpie-hub",
                                        login: AurralLogin(token: "magpie.hub.session", expiresAt: nil, user: user), contract: contract)
            let c = AurralClient(base: aurralBase, session: session, transport: recorder)
            _ = try? await AurralClient.signIn(base: aurralBase, username: "jordan", password: "magpie-hub", transport: recorder)
            _ = try? await c.startFlow("flow-1")
            _ = try? await c.addEditorialPlaylist("1111")
            _ = try? await c.notForMe(AurralRecommendedArtist(mbid: mbid, name: "Artist One", matchedTags: ["indie"]))
            _ = try? await c.downloadFlow("flow-1")
            _ = try? await c.retrySong(playlistId: "p1", jobId: "job-1")
            let tracks = [ChartFlowTrack(artistName: "Artist One", trackName: "Song One", albumName: "Album One", durationMs: 200_000)]
            _ = try? await c.createChartFlow(name: "Top Worldwide", tracks: tracks)
            _ = try? await c.appendChartFlowSongs(playlistId: "p1", tracks: tracks)
            _ = try? await c.removeChartFlowSongs(playlistId: "p1", jobIds: ["job-1"])
            try? await c.deleteChartFlow(playlistId: "p1")
            let recipe = FlowRecipe(name: "Morning", counts: [.discover: 6, .trending: 6], tags: ["indie"], scheduleDays: [1, 5], scheduleHour: 9)
            _ = try? await c.createRecipeFlow(recipe)
            try? await c.turnOnRecipeFlow("flow-1")
            var renamed = recipe; renamed.name = "Mornings"
            _ = try? await c.updateRecipeFlow("flow-1", from: recipe, to: renamed)
            try? await c.deleteRecipeFlow("flow-1")
            _ = try? await c.deleteFlow("flow-1")
            _ = try? await c.deleteSharedPlaylist("p1")
            try? await c.approveHeldSong("job-1")
            try? await c.denyHeldSong("job-1")
            _ = try? await c.askForAlbum(AurralAlbumAsk(albumMbid: mbid, albumName: "Album One", artistMbid: mbid, artistName: "Artist One"))
            _ = try? await c.askForSong(AurralSongAsk(artistName: "Artist One", trackName: "Song One", albumName: "Album One", durationMs: 200_000))
            _ = try? await c.stopSong(jobId: "job-1")
            _ = try? await c.trySongAgain(jobId: "job-1")
            _ = try? await c.stopAlbum(albumId: "42")
            try? await c.syncLiveChart(playlistId: "p1")
            try? await c.logout()
        }
        return recorder.requests.compactMap { request -> Call? in
            guard (request.httpMethod ?? "GET") != "GET", let url = request.url else { return nil }
            let path = String(url.path.dropFirst())
            guard let route = AurralRoute.route(method: request.httpMethod ?? "", path: path) else { return nil }
            return Call(kind: "aurral", method: request.httpMethod ?? "", pattern: "AurralRoute.\(route)", query: [], body: request.httpBody)
        }
    }

    // MARK: - The fixed outside services, through a Magpie server (D656)

    static func outside() async -> [Call] {
        let recorder = Recorder { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/validate-token") { return (200, Data(#"{"valid":true,"user_name":"jordan"}"#.utf8), [:]) }
            if path.hasSuffix("/recording-search/json") { return (200, Data("[]".utf8), [:]) }
            return (200, Data("{}".utf8), [:])
        }
        let lb = ListenBrainzClient(transport: recorder, token: "magpie-hub", clientVersion: "0.0.1", hubBase: hub)
        _ = try? await lb.searchRecordings("song")
        _ = try? await lb.tokenUser()
        _ = try? await lb.createdForPlaylists(user: "jordan")
        _ = try? await lb.playlistTracks(mbid)
        _ = try? await lb.topRecordingsForArtist(mbid)
        try? await lb.submitListens([submitSample], type: .single)
        let mb = MusicBrainzClient(transport: recorder, userAgent: "Magpie/1", limiter: RateLimiter(perSecond: 1000), hubBase: hub)
        _ = try? await mb.recording(mbid)
        _ = try? await mb.allReleases(recording: mbid)
        _ = try? await mb.searchRecordings(title: "Song", artist: "Artist")
        _ = try? await mb.officialReleaseGroups(artist: mbid)
        _ = try? await mb.officialReleases(releaseGroup: mbid)
        _ = await LrcLib(transport: recorder, userAgent: "Magpie/1", hubBase: hub)
            .get(title: "Song", artist: "Artist", album: "Album", duration: 200)
        return recorder.requests.compactMap { request -> Call? in
            guard let url = request.url else { return nil }
            let parts = url.path.split(separator: "/", maxSplits: 3).map(String.init)   // hub, ext, <svc>, rest
            guard parts.count == 4, parts[0] == "hub", parts[1] == "ext" else { return nil }
            var pattern = parts[3]
            pattern = pattern.replacingOccurrences(of: mbid.rawValue, with: ":mbid")
            pattern = pattern.replacingOccurrences(of: "1/user/jordan/", with: "1/user/:name/")
            return Call(kind: "ext/\(parts[2])", method: request.httpMethod ?? "GET", pattern: pattern,
                        query: names(url), body: request.httpBody)
        }
    }

    /// The listen the fixture's submit sample is.
    static let submitSample = Listen(listenedAt: Date(timeIntervalSince1970: 1_700_000_000), trackName: "Song One", artistName: "Artist One")

    // MARK: - Helpers

    static func names(_ url: URL) -> Set<String> {
        Set((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map(\.name))
    }

    /// A request under `base` as a row of `ios-calls.json`: its path below the base (Lidarr's ids read `:id`).
    static func call(_ kind: String, _ request: URLRequest, base: URL) -> Call? {
        guard let url = request.url, url.host() == base.host() else { return nil }
        var path = String(url.path.dropFirst(base.path.count))
        while path.hasPrefix("/") { path.removeFirst() }
        if kind == "lidarr" {
            path = path.split(separator: "/").map { $0.allSatisfy(\.isNumber) ? ":id" : String($0) }.joined(separator: "/")
        }
        return Call(kind: kind, method: request.httpMethod ?? "GET", pattern: path, query: names(url), body: request.httpBody)
    }
}
