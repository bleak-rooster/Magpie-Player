import Network
import XCTest

/// Round 30 F (owner item 13, 2026-11-30): a tap on the A–Z bar lands on that letter's section, every time, on Library ›
/// Albums with a library far bigger than one page (D424, D425), and the list's own scroll indicator can be dragged beside
/// the bar (D427). The library is a fake one (325 albums, "#" then 12 a letter, A to Z) served on 127.0.0.1 by this test
/// runner itself (`FakeLibrary`), so the test needs no dev stack and never talks to a real server. Guard G0: loopback only.
final class LetterIndexUITests: XCTestCase {
    private var library: FakeLibrary!

    override func setUp() async throws {
        continueAfterFailure = false
        library = try await FakeLibrary.start()
    }

    override func tearDown() async throws {
        library?.stop()
    }

    /// Launches signed out and signs in to the fake library, then opens Library › Albums.
    @MainActor private func openAlbums(_ arguments: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieResetLayouts", "YES",
                               "-MagpieNetwork", "wifi"] + arguments
        app.launch()
        let address = app.textFields["connect-address-0"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(library.url)
        app.textFields["connect-username"].tap()
        app.textFields["connect-username"].typeText("jordan")
        app.secureTextFields["connect-password"].tap()
        app.secureTextFields["connect-password"].typeText("test-password")
        app.buttons["connect-continue"].tap()
        let notNow = app.buttons["Not Now"]   // the save-password prompt (see BrowseFlowTests)
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        // R32 I1 fix round 3b: the phone's bottom tab bar, or the iPad's top-bar tabs (buttons, not a tab bar there).
        let barTab = app.tabBars.buttons["Library"]
        let topTab = app.buttons.matching(identifier: "Library").firstMatch
        let reached = NSPredicate { _, _ in barTab.exists || topTab.exists }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: reached, evaluatedWith: nil)], timeout: 20), .completed,
                       "did not reach the tabs")
        let tab = barTab.exists ? barTab : topTab
        let albums = app.buttons["library-albums"]
        for _ in 0..<3 where !albums.exists {
            tab.tap()
            _ = albums.waitForExistence(timeout: 5)
        }
        albums.tap()
        XCTAssertTrue(app.buttons["album-0"].waitForExistence(timeout: 15), "the first page of albums")
        return app
    }

    /// The bar: "#" then A to Z, a slot a letter below 8 pt of padding (`LetterIndexBar`). The slot is read from the bar's
    /// own height (27 slots and the padding): 13 pt on every iPhone (D424), bigger in a tall regular-width iPad window
    /// (D446; R32 I1 fix round 3b).
    @MainActor private func tap(_ letter: String, in app: XCUIApplication) {
        let index = app.descendants(matching: .any)["letter-index"]
        XCTAssertTrue(index.waitForExistence(timeout: 5), "the letter index")
        let letters = ["#"] + (UInt8(ascii: "A")...UInt8(ascii: "Z")).map { String(UnicodeScalar($0)) }
        guard let i = letters.firstIndex(of: letter) else { return XCTFail("no letter \(letter)") }
        let slot = CGFloat(i)
        let height = (index.frame.height - 16) / CGFloat(letters.count)
        index.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 8 + (slot + 0.5) * height))
            .tap()
    }

    /// `album`'s tile is on screen in the top half of the window (the letter's first row, under its header), and the
    /// list's first album isn't.
    @MainActor private func expectLanded(on album: String, in app: XCUIApplication, _ what: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", album + ",")).firstMatch
        let window = app.windows.firstMatch.frame
        let landed = NSPredicate { _, _ in
            tile.exists && tile.isHittable && tile.frame.minY < window.midY
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landed, object: nil)], timeout: 15)
        XCTAssertEqual(result, .completed, "\(what): \(album) is not near the top (\(tile.exists ? "\(tile.frame)" : "not loaded"))",
                       file: file, line: line)
        if album != "01 Days" {   // "album-N" counts from the loaded window's start, so the "#" album by name
            let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '01 Days,'")).firstMatch
            XCTAssertFalse(Self.onScreen(first, in: app),
                           "\(what): the list went back to its first album (\"#\")", file: file, line: line)
        }
    }

    /// Owner item 13: the first touch after opening, a letter far past the first page (M: offset 157, read by paging
    /// forward), a letter further still (X: the window starts again there), one before the window (C) and "#" itself.
    @MainActor func testTapMLandsOnM() throws {
        let app = try openAlbums()
        tap("S", in: app)   // fix round 1 (M1): its seek used to meet "¿Quién Será?" (filed "#", sorted among the Q's)
        expectLanded(on: "Sane 01", in: app, "first touch, S, over the server's order")
        tap("G", in: app)   // and "¡Forward, Russia!" among the F's
        expectLanded(on: "Gane 01", in: app, "G, over the server's order")
        tap("M", in: app)
        expectLanded(on: "Mane 01", in: app, "M")
        attachShot(app, "albums-M")
        tap("X", in: app)
        expectLanded(on: "Xane 01", in: app, "X, far ahead")
        tap("C", in: app)
        expectLanded(on: "Cane 01", in: app, "C, before the window")
        tap("#", in: app)
        expectLanded(on: "01 Days", in: app, "# itself")
        tap("B", in: app)
        expectLanded(on: "Bane 01", in: app, "B, loaded")
        // A search typed and cleared: the bar comes back and its first touch lands.
        let field = app.textFields["kind-search-albums"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("lane")
        let clear = app.buttons["kind-search-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        XCTAssertTrue(app.descendants(matching: .any)["letter-index"].waitForExistence(timeout: 5), "the bar is back")
        tap("Q", in: app)
        expectLanded(on: "Qane 01", in: app, "Q, after a search was cleared")
        // Into an album and back: the bar's next touch lands.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Qane 02,'")).firstMatch.tap()
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.descendants(matching: .any)["letter-index"].waitForExistence(timeout: 5), "back on the list")
        tap("G", in: app)
        expectLanded(on: "Gane 01", in: app, "G, after opening an album and coming back")
    }

    /// The same over a slow library (each answer 150 ms late, as a server across the internet): the first touch's seek
    /// takes a while, and a second letter picked meanwhile wins (I2).
    @MainActor func testSlowLibraryTapLandsOnLetter() async throws {
        library.stop()
        library = try await FakeLibrary.start(delay: .milliseconds(150))
        let app = try openAlbums()
        tap("T", in: app)   // 241 albums in: past the first page and three more, so the window starts again at T
        expectLanded(on: "Tane 01", in: app, "slow library, first touch T")
        tap("B", in: app)   // before the window: it starts again at B
        expectLanded(on: "Bane 01", in: app, "slow library, B before the window")
        tap("F", in: app)
        tap("N", in: app)
        expectLanded(on: "Nane 01", in: app, "slow library, N picked while F was sought")
    }

    /// The same with small covers (three or more a row: the jump's row length follows the grid, D296).
    @MainActor func testSmallCoversTapLandsOnLetter() throws {
        let app = try openAlbums()
        let toggle = app.buttons["albums-cover-size"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()   // Large → Small
        tap("R", in: app)
        expectLanded(on: "Rane 01", in: app, "small covers, R")
        tap("E", in: app)
        expectLanded(on: "Eane 01", in: app, "small covers, E")
    }

    /// D427: the list's own scroll indicator (iOS's: press and hold its knob and it thickens, then drag it to scroll
    /// fast) runs just left of the A–Z bar, its whole touch area clear of the bar's, so the bar never takes a touch meant
    /// for it (RED before: the indicator's area was x 370–400 and the bar's 377–401 on this 402 pt phone). The drag
    /// itself is iOS's; XCUITest's synthesised press lands only after the knob has faded, so it isn't driven here.
    @MainActor func testScrollIndicatorSitsBesideTheBar() throws {
        let app = try openAlbums()
        app.swipeUp(velocity: .slow)   // shows the indicator
        let bar = app.descendants(matching: .any)["letter-index"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let indicator = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Vertical scroll bar'")).firstMatch
        XCTAssertTrue(indicator.waitForExistence(timeout: 5), "the list's scroll indicator")
        XCTAssertLessThanOrEqual(indicator.frame.maxX, bar.frame.minX + 1,
                                 "the indicator sits left of the A–Z bar: \(indicator.frame) vs \(bar.frame)")
        XCTAssertGreaterThan(indicator.frame.height, bar.frame.height, "the indicator runs the list's height, past the bar")
        attachShot(app, "albums-indicator-beside-bar")
        // Fix round 1 (M2): a tap at a tile's trailing edge, under the indicator's line, right after a scroll, still
        // opens the album (the list goes; its bar with it).
        app.swipeUp(velocity: .slow)
        // A tile wholly in view, below the search field and above the tab bar.
        let top = app.textFields["kind-search-albums"].frame.maxY + 40
        let bottom = app.windows.firstMatch.frame.maxY - 140
        let tile = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', Corin Hale'")).allElementsBoundByIndex
            .first { $0.exists && $0.frame.minY > top && $0.frame.maxY < bottom && $0.frame.maxX > indicator.frame.minX }
        let edge = try XCTUnwrap(tile, "a tile under the indicator's line")
        edge.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -3, dy: 0)).tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5), "the tap at the tile's trailing edge opened the album")
    }

    /// On screen: it exists and its frame is inside the window (no hit-test, which fails outright for a tile scrolled
    /// out of the window but not yet recycled).
    @MainActor private static func onScreen(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return !frame.isEmpty && app.windows.firstMatch.frame.insetBy(dx: 0, dy: 100).contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    @MainActor private func attachShot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

/// A fake library on 127.0.0.1, served by the test runner (the app on the same simulator reaches it on loopback): the
/// Subsonic ping, Navidrome's `auth/login`, and `getAlbumList2` in Navidrome's alphabetical order with `size`/`offset`.
/// Anything else is an empty "ok" (or `[]` for the native API), so other screens show nothing rather than fail sign-in.
final class FakeLibrary: @unchecked Sendable {
    /// 13 "#" albums, 12 for each letter A to Z, and names a real library has, in the order Navidrome sorts them: by a
    /// sort name (its sort tag, leading quotes, brackets and "¡" "¿" dropped, articles dropped, case and accents folded),
    /// so "¿Quién Será?" sits among the Q's and "¡Forward, Russia!" among the F's (fix round 1, M1, D425).
    static let albums: [String] = {
        let articles = ["The", "El", "La", "Los", "Las", "Le", "Les", "Os", "As", "O", "A"]
        func key(_ name: String, _ sortName: String?) -> String {
            var plain = (sortName ?? name).drop { "“”‘’'\"([{¡¿ ".contains($0) }
            for article in articles where plain.count > article.count + 1
                && plain.prefix(article.count).compare(article, options: .caseInsensitive) == .orderedSame
                && plain.dropFirst(article.count).first == " " {
                plain = plain.dropFirst(article.count + 1)
                break
            }
            return String(plain).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        var rows: [(String, String?)] = (1...13).map { (String(format: "%02d Days", $0), nil) }
        for c in UInt8(ascii: "A")...UInt8(ascii: "Z") {
            rows += (1...12).map { (String(format: "%@ane %02d", String(UnicodeScalar(c)), $0), nil) }
        }
        rows += [("The Beatles", nil), ("a-ha Hunting High and Low", nil), ("Ágætis byrjun", nil), ("10cc", nil),
                 ("bjork post", nil), ("¡Forward, Russia!", nil), ("“Heroes”", nil), ("¿Quién Será?", nil),
                 ("¡Viva la Vida!", nil), ("(What's the Story) Morning Glory?", nil), ("[Mirror Ball]", nil),
                 ("'74 Jailbreak", nil), ("Magical Mystery Tour", "Beatles Magical Mystery Tour")]
        return rows.sorted { key($0.0, $0.1) < key($1.0, $1.1) }.map(\.0)
    }()

    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-library")
    /// How late each answer comes (a slow server). Fix round 1 (M5): set once, before the listener starts.
    private let delay: DispatchTimeInterval
    private(set) var url = ""

    private init(listener: NWListener, delay: DispatchTimeInterval) {
        self.listener = listener
        self.delay = delay
    }

    static func start(delay: DispatchTimeInterval = .never) async throws -> FakeLibrary {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let library = FakeLibrary(listener: try NWListener(using: parameters), delay: delay)
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            let once = Once()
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
                let (status, headers, body) = self.answer(request.method, request.target)
                var head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Not Found")\r\nContent-Type: application/json\r\n"
                for (name, value) in headers { head += "\(name): \(value)\r\n" }
                head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                let reply = Data(head.utf8) + body
                let send: @Sendable () -> Void = { connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() }) }
                if self.delay == .never { send() } else { self.queue.asyncAfter(deadline: .now() + self.delay, execute: send) }
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    /// The request line, once the headers and any body (`Content-Length`) are in.
    private static func request(_ buffer: Data) -> (method: String, target: String)? {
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
        return (String(first[0]), String(first[1]))
    }

    private static func ok(_ body: String = "") -> Data {
        Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true\#(body.isEmpty ? "" : "," + body)}}"#.utf8)
    }

    private func answer(_ method: String, _ target: String) -> (Int, [(String, String)], Data) {
        let parts = URLComponents(string: target)
        let path = parts?.path ?? target
        let query = Dictionary((parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
        if method == "POST", path.hasSuffix("/auth/login") {
            return (200, [], Data(#"{"id":"u1","isAdmin":true,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}"#.utf8))
        }
        if path.hasPrefix("/api/") { return (200, [("X-Total-Count", "0")], Data("[]".utf8)) }
        if path.hasSuffix("/getCoverArt") || path.hasSuffix("/getCoverArt.view") { return (404, [], Data()) }
        if path.hasSuffix("/getAlbumList2") || path.hasSuffix("/getAlbumList2.view") {
            guard query["type"] == "alphabeticalByName" else { return (200, [], Self.ok(#""albumList2":{"album":[]}"#)) }
            let size = max(0, min(Int(query["size"] ?? "") ?? 10, 500))
            let offset = max(0, Int(query["offset"] ?? "") ?? 0)
            let names = Self.albums
            let slice = offset < names.count ? Array(names.indices[offset..<min(offset + size, names.count)]) : []
            let albums = slice.map { i in
                #"{"id":"al\#(i)","name":"\#(names[i])","artist":"Corin Hale","artistId":"ar1","songCount":10,"duration":2400}"#
            }
            return (200, [], Self.ok(#""albumList2":{"album":[\#(albums.joined(separator: ","))]}"#))
        }
        return (200, [], Self.ok())
    }
}

/// Runs its closure the first time only (the listener's state can change more than once).
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in defer { done = true }; return !done }
        if first { body() }
    }
}
