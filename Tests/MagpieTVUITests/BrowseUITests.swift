import Network
import XCTest

/// Round 32 T2 (owner, 2026-12-06): browsing with the remote (plan §5.2, §5.5, §5.6; D466, D471). The library is a
/// fake in this runner on 127.0.0.1 (`TVBrowseLibrary`, as `TVSetupUITests` does): loopback only, nothing leaves the Mac.
final class BrowseUITests: XCTestCase {
    private var library: TVBrowseLibrary!

    override func setUp() async throws {
        continueAfterFailure = false
        library = try await TVBrowseLibrary.start()
    }

    override func tearDown() async throws {
        library?.stop()
    }

    /// Menu walks back through a tab's pages, and from the tab's root reaches the tab bar.
    @MainActor
    func testBackFromATabRootReachesTheTabBar() throws {
        let (app, remote) = signedIn()
        let libraryTab = app.tabBars.buttons["Library"]
        focusTab(libraryTab, remote)
        remote.press(.down)

        let artists = app.buttons["tv-library-artists"]
        XCTAssertTrue(artists.waitForExistence(timeout: 10))
        for _ in 0..<6 where !artists.hasFocus { remote.press(.left) }
        XCTAssertTrue(artists.hasFocus, "Artists comes first in Library")
        remote.press(.select)
        XCTAssertTrue(app.buttons["tv-rail-A"].waitForExistence(timeout: 10), "the Artists page with its letter rail")

        remote.press(.menu)
        XCTAssertTrue(artists.waitForExistence(timeout: 10), "Menu goes back to Library")
        XCTAssertFalse(app.buttons["tv-rail-A"].exists)

        remote.press(.menu)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !app.tabBars.buttons.allElementsBoundByIndex.contains(where: \.hasFocus) {
            _ = app.tabBars.firstMatch.waitForExistence(timeout: 0.5)
        }
        XCTAssertTrue(app.tabBars.buttons.allElementsBoundByIndex.contains(where: \.hasFocus),
                      "Menu at a tab's root reaches the tab bar")
    }

    /// A playlist's long-press offers Play, Shuffle, Play Next and Play Later; Play starts it (Now Playing opens full
    /// screen, Round 33 P1; the Now Playing tab appears).
    @MainActor
    func testLongPressOffersPlayNextAndPlayLater() throws {
        let (app, remote) = signedIn()
        focusTab(app.tabBars.buttons["Playlists"], remote)
        let tile = app.buttons["tv-playlist-p1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        for direction in [XCUIRemote.Button.down, .down, .left] where !tile.hasFocus { remote.press(direction) }
        XCTAssertTrue(tile.hasFocus, "the playlist tile has focus")
        remote.press(.select, forDuration: 1.5)

        // The system menu lists each action as a cell holding its label.
        let item = { (title: String) in app.cells.containing(NSPredicate(format: "label == %@", title)).firstMatch }
        for title in ["Play", "Shuffle", "Play Next", "Play Later"] {
            XCTAssertTrue(item(title).waitForExistence(timeout: 10), "\(title) in the long-press menu")
        }
        let play = item("Play")
        for _ in 0..<6 where !play.hasFocus { remote.press(.up) }
        XCTAssertTrue(play.hasFocus)
        remote.press(.select)
        // Round 33 P1 (D504): Play opens Now Playing full screen at once; Menu leaves the tab there as the way back.
        XCTAssertTrue(app.otherElements["tv-now-playing-full-screen"].waitForExistence(timeout: 15), "Play started the playlist")
        XCTAssertGreaterThanOrEqual(library.playlistReads, 1)
        remote.press(.menu)
        XCTAssertTrue(app.tabBars.buttons["Now Playing"].waitForExistence(timeout: 15), "Play queued the playlist")
    }

    /// Fix round 1 (I4): a song row's long-press Go to Album opens the album's page in the same tab.
    @MainActor
    func testGoToAlbumOpensTheAlbum() throws {
        let (app, remote) = signedIn()
        focusTab(app.tabBars.buttons["Playlists"], remote)
        let tile = app.buttons["tv-playlist-p1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        for direction in [XCUIRemote.Button.down, .down, .left] where !tile.hasFocus { remote.press(direction) }
        XCTAssertTrue(tile.hasFocus)
        remote.press(.select)

        let row = app.buttons["tv-song-s1"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the playlist's page")
        // In a list, focus lands on the row's cell.
        let rowCell = app.cells.containing(.button, identifier: "tv-song-s1").firstMatch
        let rowFocused = { row.hasFocus || (rowCell.exists && rowCell.hasFocus) }
        for _ in 0..<6 where !rowFocused() { remote.press(.down) }
        XCTAssertTrue(rowFocused(), "the first song row has focus")
        remote.press(.select, forDuration: 1.5)
        let item = app.cells.containing(NSPredicate(format: "label == %@", "Go to Album")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "Go to Album in the row's menu")
        for _ in 0..<6 where !item.hasFocus { remote.press(.down) }
        XCTAssertTrue(item.hasFocus)
        remote.press(.select)

        XCTAssertTrue(app.staticTexts["North"].waitForExistence(timeout: 15), "the album's page")
        XCTAssertGreaterThanOrEqual(library.albumReads, 1)
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Weekly Flow"].waitForExistence(timeout: 10), "Menu goes back to the playlist")
    }

    /// Round 47 A3 (D729–D731): a letter on the Songs rail opens the list at that letter's first song with focus on it,
    /// and focus moving up from there reaches the letter before (the page above is read, nothing is filtered).
    @MainActor
    func testTVSongsLetterThenUpReachesTheLetterBefore() throws {
        let (app, remote) = signedIn()
        focusTab(app.tabBars.buttons["Library"], remote)
        remote.press(.down)
        let songs = app.buttons["tv-library-songs"]
        XCTAssertTrue(songs.waitForExistence(timeout: 10))
        for _ in 0..<6 where !app.buttons["tv-library-artists"].hasFocus { remote.press(.left) }   // Artists comes first
        for _ in 0..<6 where !songs.hasFocus { remote.press(.right) }
        XCTAssertTrue(songs.hasFocus, "Songs has focus in Library")
        remote.press(.select)

        let rail = app.buttons["tv-rail-C"]
        XCTAssertTrue(rail.waitForExistence(timeout: 15), "the Songs page with its letter rail")
        XCTAssertFalse(app.buttons["tv-rail-all"].exists, "no Show all")
        XCTAssertTrue(app.buttons["tv-rail-other"].exists, "the globe after Z")
        for _ in 0..<12 where !rail.hasFocus { remote.press(.left) }
        for _ in 0..<30 where !rail.hasFocus { remote.press(.down) }
        XCTAssertTrue(rail.hasFocus, "the rail's C has focus")
        remote.press(.select)

        let first = app.buttons["tv-song-c00"]
        XCTAssertTrue(first.waitForExistence(timeout: 15), "the list opens at C")
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !first.hasFocus { _ = first.waitForExistence(timeout: 0.3) }
        XCTAssertTrue(first.hasFocus, "the letter's first song has focus")
        let before = app.buttons["tv-song-b39"]
        XCTAssertTrue(before.waitForExistence(timeout: 15), "the page above is read as focus reaches the first row")
        remote.press(.up)
        XCTAssertTrue(before.hasFocus, "up reaches the last song of the letter before")
    }

    // MARK: - Helpers

    /// Launches signed out, signs in to the fake by typing, and waits for Home.
    @MainActor
    private func signedIn() -> (XCUIApplication, XCUIRemote) {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest"]
        app.launch()
        let remote = XCUIRemote.shared
        let welcome = app.buttons["tv-welcome-sign-in"]
        focus(welcome, remote)
        remote.press(.select)
        type(library.url, into: app.textFields["tv-sign-in-address"], app, remote)
        type("jordan", into: app.textFields["tv-sign-in-username"], app, remote)
        type("test-password-not-real", into: app.secureTextFields["tv-sign-in-password"], app, remote)
        focus(app.buttons["tv-sign-in-button"], remote)
        remote.press(.select)
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 20))
        return (app, remote)
    }

    /// Moves up to the tab bar, then sideways until `tab` has focus (selecting it, as tvOS does on focus).
    @MainActor
    private func focusTab(_ tab: XCUIElement, _ remote: XCUIRemote, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(tab.waitForExistence(timeout: 10), file: file, line: line)
        for _ in 0..<8 where !tab.hasFocus && !tabBarHasFocus(tab) { remote.press(.up) }
        for direction in [XCUIRemote.Button.right, .left] {
            for _ in 0..<8 where !tab.hasFocus { remote.press(direction) }
        }
        XCTAssertTrue(tab.hasFocus, "couldn't focus \(tab)", file: file, line: line)
    }

    @MainActor
    private func tabBarHasFocus(_ tab: XCUIElement) -> Bool {
        XCUIApplication().tabBars.buttons.allElementsBoundByIndex.contains(where: \.hasFocus)
    }

    @MainActor
    private func focus(_ element: XCUIElement, _ remote: XCUIRemote, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), file: file, line: line)
        for direction in [XCUIRemote.Button.down, .up] {
            for _ in 0..<10 where !element.hasFocus { remote.press(direction) }
            if element.hasFocus { return }
        }
        XCTAssertTrue(element.hasFocus, "couldn't focus \(element)", file: file, line: line)
    }

    @MainActor
    private func type(_ text: String, into field: XCUIElement, _ app: XCUIApplication, _ remote: XCUIRemote) {
        focus(field, remote)
        remote.press(.select)
        app.typeText(text)
        remote.press(.menu)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
    }
}

/// A Navidrome stand-in on 127.0.0.1 with a little music: one album, one playlist of two songs. Everything else is an
/// empty "ok" (or `[]` for the native API). Never anything but loopback.
final class TVBrowseLibrary: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "tv-browse-library")
    private let lock = NSLock()
    private var playlists = 0
    private var albums = 0
    private(set) var url = ""

    var playlistReads: Int { lock.withLock { playlists } }
    var albumReads: Int { lock.withLock { albums } }

    private init(listener: NWListener) { self.listener = listener }

    static func start() async throws -> TVBrowseLibrary {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let library = TVBrowseLibrary(listener: try NWListener(using: parameters))
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            let once = TVOnce()
            library.listener.stateUpdateHandler = { [listener = library.listener] state in
                switch state {
                case .ready: once.run { done.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): once.run { done.resume(throwing: error) }
                default: break
                }
            }
            library.listener.newConnectionHandler = { [weak library] connection in library?.serve(connection) }
            library.listener.start(queue: library.queue)
        }
        library.url = "http://127.0.0.1:\(port)"
        return library
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.request(buffer) {
                let body = self.answer(request.method, request.path, request.query)
                let total = request.path == "/api/song" ? "X-Total-Count: \(Self.songTitles.count)\r\n" : ""
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\(total)Connection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    private static func request(_ buffer: Data) -> (method: String, path: String, query: [URLQueryItem])? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let length = lines.dropFirst().compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }.first ?? 0
        guard buffer.count - end.upperBound >= length else { return nil }
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        let target = String(first[1])
        let parts = URLComponents(string: target)
        return (String(first[0]), parts?.path ?? target, parts?.queryItems ?? [])
    }

    private static func ok(_ body: String) -> Data {
        Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true\#(body)}}"#.utf8)
    }

    private static let songs = #"[{"id":"s1","title":"One","artist":"Sam","artistId":"ar1","album":"North","albumId":"al1","duration":200},{"id":"s2","title":"Two","artist":"Sam","artistId":"ar1","album":"North","albumId":"al1","duration":200}]"#

    /// Round 47 A3: 120 songs by title, 40 each under A, B and C ("Apple 00"…, ids "a00"…), for the Songs rail's jump.
    private static let songTitles: [(id: String, title: String)] = ["a": "Apple", "b": "Berry", "c": "Cherry"].sorted { $0.key < $1.key }
        .flatMap { letter, word in (0..<40).map { (id: "\(letter)\(String(format: "%02d", $0))", title: "\(word) \(String(format: "%02d", $0))") } }

    /// The native song list's page for `_start`/`_end`.
    private static func songPage(_ query: [URLQueryItem]) -> Data {
        let start = Int(query.first { $0.name == "_start" }?.value ?? "0") ?? 0
        let end = Int(query.first { $0.name == "_end" }?.value ?? "0") ?? 0
        let rows = songTitles.indices.filter { $0 >= start && $0 < end }.map {
            #"{"id":"\#(songTitles[$0].id)","title":"\#(songTitles[$0].title)","artist":"Sam","album":"North","albumId":"al1","artistId":"ar1","duration":200}"#
        }
        return Data("[\(rows.joined(separator: ","))]".utf8)
    }

    private func answer(_ method: String, _ path: String, _ query: [URLQueryItem] = []) -> Data {
        if method == "POST", path.hasSuffix("/auth/login") {
            return Data(#"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}"#.utf8)
        }
        if path == "/api/song" { return Self.songPage(query) }
        if path.hasPrefix("/api/") { return Data("[]".utf8) }
        let name = path.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: ".view", with: "") ?? ""
        switch name {
        case "getAlbumList2":
            return Self.ok(#","albumList2":{"album":[{"id":"al1","name":"North","artist":"Sam","songCount":2,"duration":400}]}"#)
        case "getPlaylists":
            return Self.ok(#","playlists":{"playlist":[{"id":"p1","name":"Weekly Flow","songCount":2,"duration":400,"owner":"jordan"}]}"#)
        case "getPlaylist":
            lock.withLock { playlists += 1 }
            return Self.ok(#","playlist":{"id":"p1","name":"Weekly Flow","songCount":2,"duration":400,"owner":"jordan","entry":\#(Self.songs)}"#)
        case "getArtist":   // Round 33 P1: the artist page's Play and Shuffle (D506)
            return Self.ok(#","artist":{"id":"ar1","name":"Sam","albumCount":1,"album":[{"id":"al1","name":"North","artist":"Sam","artistId":"ar1","songCount":2,"duration":400}]}"#)
        case "getAlbum":
            lock.withLock { albums += 1 }
            return Self.ok(#","album":{"id":"al1","name":"North","artist":"Sam","songCount":2,"duration":400,"song":\#(Self.songs)}"#)
        default:
            return Self.ok("")
        }
    }
}
