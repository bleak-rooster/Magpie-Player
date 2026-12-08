import Network
import XCTest

/// Round 33 A1 (owner, 2026-12-08, R4; D515, D516, D522): Discover with the remote. The music server and Aurral are one
/// fake in this runner on 127.0.0.1 (`TVDiscoverFakes`: the music server at `/`, Aurral under `/aurral`): loopback only,
/// nothing leaves the Mac. The music server's sign-in is typed; Aurral's is seeded (`-MagpieTVUITestAurral`, DEBUG only)
/// through the app's real sign-in.
final class DiscoverUITests: XCTestCase {
    private var fakes: TVDiscoverFakes!

    override func setUp() async throws {
        continueAfterFailure = false
        fakes = try await TVDiscoverFakes.start()
    }

    override func tearDown() async throws {
        fakes?.stop()
    }

    /// Discover shows after Playlists with the user's flows and Aurral playlists; a flow opens its songs with Play and
    /// Shuffle; Playlists leaves Aurral's out.
    @MainActor
    func testDiscoverShowsAFlowAndOpensIt() throws {
        let (app, remote) = signedIn()
        let discover = app.tabBars.buttons["Discover"]
        XCTAssertTrue(discover.waitForExistence(timeout: 20), "the Discover tab")
        focusTab(discover, remote)

        let flow = app.buttons["tv-discover-f1"]
        XCTAssertTrue(flow.waitForExistence(timeout: 20), "the flow's tile, once Aurral is signed in")
        // Round 34 D1: the Show picker sits above the grid; down past it into the tiles.
        let tiles = ["f1", "f2", "f9", "s1"].map { app.buttons["tv-discover-\($0)"] }
        for _ in 0..<4 where !tiles.contains(where: \.hasFocus) { remote.press(.down) }
        XCTAssertTrue(app.buttons["tv-discover-s1"].exists, "the Aurral playlist's tile, in the same grid")
        XCTAssertTrue(app.buttons["tv-discover-f2"].exists, "a flow still being made has a tile that says so")
        XCTAssertTrue(app.buttons["tv-discover-f2"].label.contains("Not ready yet"))
        attach("A1-discover", app)
        for direction in [XCUIRemote.Button.left, .left, .left, .left] where !flow.hasFocus { remote.press(direction) }
        if !flow.hasFocus { for _ in 0..<5 where !flow.hasFocus { remote.press(.right) } }
        XCTAssertTrue(flow.hasFocus, "the flow's tile has focus")
        remote.press(.select)

        XCTAssertTrue(app.buttons["tv-page-play"].waitForExistence(timeout: 15), "the flow's page with Play")
        XCTAssertTrue(app.buttons["tv-page-shuffle"].exists, "and Shuffle")
        XCTAssertTrue(app.buttons["tv-song-s1"].exists, "its songs from the library")
        XCTAssertGreaterThanOrEqual(fakes.playlistReads, 1)
        attach("A1-discover-page", app)

        // Fix round 1: Play opens Now Playing full screen (P1), Menu comes back; then the tab bar with something queued
        // shows every tab unclipped, Search and Settings as icons named for VoiceOver.
        let play = app.buttons["tv-page-play"]
        for _ in 0..<8 where !play.hasFocus && !app.buttons["tv-page-shuffle"].hasFocus { remote.press(.up) }
        for _ in 0..<3 where !play.hasFocus { remote.press(.left) }
        XCTAssertTrue(play.hasFocus, "Play has focus")
        remote.press(.select)
        XCTAssertTrue(app.otherElements["tv-now-playing-full-screen"].waitForExistence(timeout: 15), "Now Playing opened")
        remote.press(.menu)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.otherElements["tv-now-playing-full-screen"])
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "Menu closed Now Playing")
        remote.press(.menu)
        XCTAssertTrue(flow.waitForExistence(timeout: 10), "Menu goes back to Discover")
        for _ in 0..<8 where !app.tabBars.buttons.allElementsBoundByIndex.contains(where: \.hasFocus) { remote.press(.up) }
        let bar = app.tabBars.firstMatch
        let names = ["Home", "Playlists", "Discover", "Library", "Search", "Now Playing", "Settings"]
        for name in names {
            let tab = app.tabBars.buttons[name]
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "the \(name) tab")
            XCTAssertTrue(bar.frame.contains(tab.frame), "\(name) isn't clipped")
        }
        let order = names.map { app.tabBars.buttons[$0].frame.minX }
        XCTAssertEqual(order, order.sorted(), "Home, Playlists, Discover, Library, Search, Now Playing, Settings")
        // The bar is centred and scrolls what doesn't fit: every tab in sight means the first and last are centred.
        let screen = app.windows.firstMatch.frame
        let first = app.tabBars.buttons["Home"].frame, last = app.tabBars.buttons["Settings"].frame
        XCTAssertLessThan(abs((first.minX + last.maxX) / 2 - screen.midX), 60, "the tabs fit the bar: none scrolled away")
        XCTAssertLessThanOrEqual(last.maxX, screen.maxX - 90, "Settings is on screen, inside the safe area")
        attach("A1-tab-bar-queued", app)

        remote.press(.down)
        XCTAssertTrue(flow.waitForExistence(timeout: 10), "Menu goes back to Discover")
        focusTab(app.tabBars.buttons["Playlists"], remote)
        XCTAssertTrue(app.buttons["tv-playlist-p4"].waitForExistence(timeout: 15), "your own playlist stays in Playlists")
        XCTAssertFalse(app.buttons["tv-playlist-p1"].exists, "the flow's playlist is in Discover, not Playlists")
        XCTAssertFalse(app.buttons["tv-playlist-p2"].exists, "the Aurral playlist's too")
        XCTAssertFalse(app.buttons["tv-playlist-p3"].exists, "Round 34 D1: and another user's (it's in Discover under All)")
        // Fix round 1 (I2): Home's Playlists shelf leaves them out too.
        focusTab(app.tabBars.buttons["Home"], remote)
        XCTAssertTrue(app.buttons["tv-playlist-p4"].waitForExistence(timeout: 15), "your own playlist on Home")
        XCTAssertFalse(app.buttons["tv-playlist-p1"].exists, "the flow's playlist isn't on Home's shelf")
        XCTAssertFalse(app.buttons["tv-playlist-p2"].exists)
        XCTAssertEqual(fakes.aurralWrites, [], "nothing but sign-in went to Aurral as a POST")
    }

    /// Round 34 D1 (owner, 2026-12-08): "there should be a setting to only show your own playlists/flows." Discover has
    /// Playlists' Show picker; under All another user's flow is a tile with their name; Yours hides it, and Playlists
    /// shows Yours too (one stored choice).
    @MainActor
    func testDiscoverShowPickerYoursHidesAnotherUsersTile() throws {
        let (app, remote) = signedIn()
        focusTab(app.tabBars.buttons["Discover"], remote)
        let sams = app.buttons["tv-discover-f9"]
        XCTAssertTrue(sams.waitForExistence(timeout: 20), "sam's flow is a tile under All")
        XCTAssertTrue(sams.label.contains("made by sam"), "with whose it is: \(sams.label)")
        XCTAssertTrue(app.buttons["tv-discover-f1"].exists)

        let picker = app.segmentedControls["tv-discover-show"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Discover's Show picker")
        let yours = picker.buttons["Yours"]
        XCTAssertTrue(yours.exists, "with All and Yours")
        // Down from the tab bar into the grid (the focus engine may skip the picker, which sits to the left), up once to
        // the picker above it; then right to Yours and Select. tvOS reports focus on the control, not on its segment, so
        // the choice is checked by what is selected.
        let tiles = ["f1", "f2", "f9", "s1"].map { app.buttons["tv-discover-\($0)"] }
        let bar = app.tabBars.buttons
        for _ in 0..<3 where !tiles.contains(where: \.hasFocus) { remote.press(.down) }
        XCTAssertTrue(tiles.contains(where: \.hasFocus), "a tile has focus")
        for _ in 0..<6 { remote.press(.left) }   // the first tile, under the picker
        remote.press(.up)
        XCTAssertFalse(tiles.contains(where: \.hasFocus), "focus is on the picker, not a tile")
        XCTAssertFalse(bar.allElementsBoundByIndex.contains(where: \.hasFocus), "nor the tab bar")
        for _ in 0..<3 where !yours.isSelected {
            remote.press(.right)
            remote.press(.select)
        }
        XCTAssertTrue(yours.isSelected, "Yours is chosen")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sams)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "Yours hides sam's tile")
        XCTAssertTrue(app.buttons["tv-discover-f1"].exists, "and keeps your own")
        attach("D1-discover-yours", app)

        focusTab(app.tabBars.buttons["Playlists"], remote)
        let playlistsPicker = app.segmentedControls["tv-playlists-show"]
        XCTAssertTrue(playlistsPicker.waitForExistence(timeout: 10))
        XCTAssertTrue(playlistsPicker.buttons["Yours"].isSelected, "Playlists shows Yours too")
        XCTAssertTrue(app.buttons["tv-playlist-p4"].waitForExistence(timeout: 15), "your own playlist")
        XCTAssertFalse(app.buttons["tv-playlist-p3"].exists, "another user's Aurral playlist isn't in Playlists")
        attach("D1-playlists-yours", app)
    }

    // MARK: - Helpers

    @MainActor
    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Launches signed out with Aurral seeded, signs in to the fake music server by typing, and waits for Home.
    @MainActor
    private func signedIn() -> (XCUIApplication, XCUIRemote) {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest", "-MagpieTVUITestAurral", fakes.url + "/aurral"]
        app.launch()
        let remote = XCUIRemote.shared
        focus(app.buttons["tv-welcome-sign-in"], remote)
        remote.press(.select)
        type(fakes.url, into: app.textFields["tv-sign-in-address"], app, remote)
        type("jordan", into: app.textFields["tv-sign-in-username"], app, remote)
        type("test-password-not-real", into: app.secureTextFields["tv-sign-in-password"], app, remote)
        focus(app.buttons["tv-sign-in-button"], remote)
        remote.press(.select)
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 20))
        return (app, remote)
    }

    @MainActor
    private func focusTab(_ tab: XCUIElement, _ remote: XCUIRemote, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(tab.waitForExistence(timeout: 10), file: file, line: line)
        for _ in 0..<8 where !tab.hasFocus && !XCUIApplication().tabBars.buttons.allElementsBoundByIndex.contains(where: \.hasFocus) {
            remote.press(.up)
        }
        for direction in [XCUIRemote.Button.right, .left] {
            for _ in 0..<8 where !tab.hasFocus { remote.press(direction) }
        }
        XCTAssertTrue(tab.hasFocus, "couldn't focus \(tab)", file: file, line: line)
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

/// A music server at `/` and an Aurral under `/aurral`, on 127.0.0.1. jordan's flows "Weekly Flow" (its playlist p1, two
/// songs) and "Fresh Finds" (no playlist yet), jordan's Aurral playlist "Chill Mix" (p2, "jordan - Chill Mix"), and
/// jordan's own "Road Trip" (p4). Round 34 D1: and sam's flow "Late Night" (p3, "sam - Late Night"), which Aurral shows
/// jordan too. Never anything but loopback.
final class TVDiscoverFakes: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "tv-discover-fakes")
    private let lock = NSLock()
    private var reads = 0
    private var posts: [String] = []
    private(set) var url = ""

    var playlistReads: Int { lock.withLock { reads } }
    /// Every POST to Aurral other than the session's login and logout.
    var aurralWrites: [String] { lock.withLock { posts.filter { !$0.hasSuffix("/api/auth/login") && !$0.hasSuffix("/api/auth/logout") } } }

    private init(listener: NWListener) { self.listener = listener }

    static func start() async throws -> TVDiscoverFakes {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let fakes = TVDiscoverFakes(listener: try NWListener(using: parameters))
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            let once = TVOnce()
            fakes.listener.stateUpdateHandler = { [listener = fakes.listener] state in
                switch state {
                case .ready: once.run { done.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): once.run { done.resume(throwing: error) }
                default: break
                }
            }
            fakes.listener.newConnectionHandler = { [weak fakes] connection in fakes?.serve(connection) }
            fakes.listener.start(queue: fakes.queue)
        }
        fakes.url = "http://127.0.0.1:\(port)"
        return fakes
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
                let (status, body) = self.answer(request.method, request.path)
                let head = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    private static func request(_ buffer: Data) -> (method: String, path: String)? {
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
        return (String(first[0]), URLComponents(string: target)?.path ?? target)
    }

    private static func ok(_ body: String) -> Data {
        Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true\#(body)}}"#.utf8)
    }

    private static let songs = #"[{"id":"s1","title":"One","artist":"Sam","album":"North","albumId":"al1","duration":200},{"id":"s2","title":"Two","artist":"Sam","album":"North","albumId":"al1","duration":200}]"#

    private func answer(_ method: String, _ path: String) -> (Int, Data) {
        if path.hasPrefix("/aurral/") { return aurral(method, String(path.dropFirst("/aurral".count))) }
        if method == "POST", path.hasSuffix("/auth/login") {
            return (200, Data(#"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}"#.utf8))
        }
        if path.hasPrefix("/api/") { return (200, Data("[]".utf8)) }
        let name = path.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: ".view", with: "") ?? ""
        switch name {
        case "getPlaylists":
            return (200, Self.ok(#","playlists":{"playlist":[{"id":"p1","name":"Weekly Flow","songCount":2,"duration":400,"owner":"jordan"},{"id":"p2","name":"jordan - Chill Mix","songCount":2,"duration":400,"owner":"jordan"},{"id":"p3","name":"sam - Late Night","songCount":2,"duration":400,"owner":"jordan"},{"id":"p4","name":"Road Trip","songCount":2,"duration":400,"owner":"jordan"}]}"#))
        case "getPlaylist":
            lock.withLock { reads += 1 }
            return (200, Self.ok(#","playlist":{"id":"p1","name":"Weekly Flow","songCount":2,"duration":400,"owner":"jordan","entry":\#(Self.songs)}"#))
        default:
            return (200, Self.ok(""))
        }
    }

    private func aurral(_ method: String, _ path: String) -> (Int, Data) {
        if method == "POST" { lock.withLock { posts.append(path) } }
        switch (method, path) {
        case ("GET", "/api/health"):
            return (200, Data(#"{"status":"ok","appVersion":"3.0.1"}"#.utf8))
        case ("POST", "/api/auth/login"):
            return (200, Data(#"{"token":"test-token-not-real","expiresAt":4102444800000,"user":{"id":1,"username":"jordan","role":"user","permissions":{"accessFlow":true}}}"#.utf8))
        case ("POST", "/api/auth/logout"):
            return (200, Data("{}".utf8))
        case ("GET", "/api/playlists/status"):
            return (200, Data(#"{"flows":[{"id":"f1","name":"Weekly Flow","ownerUserId":1,"ownerUsername":"jordan"},{"id":"f2","name":"Fresh Finds","ownerUserId":1,"ownerUsername":"jordan"},{"id":"f9","name":"Late Night","ownerUserId":2,"ownerUsername":"sam"}],"sharedPlaylists":[{"id":"s1","name":"Chill Mix","ownerUserId":1,"ownerUsername":"jordan"}],"flowStats":{}}"#.utf8))
        default:
            return (404, Data("{}".utf8))
        }
    }
}
