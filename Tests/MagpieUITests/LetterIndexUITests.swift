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
        try openList("library-albums", firstItem: "album-0", arguments)
    }

    /// Round 44 L1: Library › `row` (the button's identifier), once `firstItem` is on screen.
    @MainActor private func openList(_ row: String, firstItem: String, _ arguments: [String] = []) throws -> XCUIApplication {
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
        let albums = app.buttons[row]
        for _ in 0..<3 where !albums.exists {
            tab.tap()
            _ = albums.waitForExistence(timeout: 5)
        }
        albums.tap()
        XCTAssertTrue(app.descendants(matching: .any)[firstItem].waitForExistence(timeout: 15), "the first page of \(row)")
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

    /// Round 44 L1 (owner, 2026-12-21; D696): `letter`'s rows (named "<L>ane NN", or "NN Days" for "#") are on screen and no
    /// other letter's is anywhere (a lazy list builds only what is near, so a row of another letter existing at all
    /// means it was in the list).
    @MainActor private func expectOnly(_ letter: String, in app: XCUIApplication, _ what: String,
                                       file: StaticString = #filePath, line: UInt = #line) {
        let own: (String) -> Bool = { letter == "#" ? $0.contains(" Days") : $0.hasPrefix("\(letter)ane ") }
        let mine = NSPredicate { _, _ in
            let rows = Self.rowNames(in: app)
            return rows.count >= 3 && rows.allSatisfy(own)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: mine, object: nil)], timeout: 20)
        XCTAssertEqual(result, .completed, "\(what): only \(letter) rows, saw \(Self.rowNames(in: app))", file: file, line: line)
    }

    /// The names of the rows or tiles on screen (their label up to the first comma).
    @MainActor private static func rowNames(in app: XCUIApplication) -> [String] {
        let pattern = NSPredicate(format: "label MATCHES %@", #"^([A-Z]ane \d\d|\d\d Days)\b.*"#)
        return app.descendants(matching: .any).matching(pattern).allElementsBoundByIndex.compactMap { element in
            guard element.exists, element.elementType == .button || element.elementType == .cell else { return nil }
            return element.label.components(separatedBy: ",").first
        }
    }

    @MainActor private func expectShowing(_ letter: String, in app: XCUIApplication, file: StaticString = #filePath,
                                          line: UInt = #line) {
        let text = letter == "#" ? "starting with a number or symbol" : "starting with \(letter)"
        let bar = app.descendants(matching: .any).matching(identifier: "letter-filter-showing").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "the \"Showing \(letter)\" bar", file: file, line: line)
        XCTAssertTrue(bar.label.contains("Showing") && bar.label.contains(text), "its words: \(bar.label)", file: file, line: line)
        XCTAssertTrue(app.buttons["letter-filter-show-all"].exists, "Show all", file: file, line: line)
    }

    /// Owner (2026-12-21): a letter shows only that letter, over a library far bigger than a page (letters far ahead, before
    /// the window, "#"), with the "Showing" bar; Show all and the same letter again bring everything back at the top.
    @MainActor func testTapShowsOnlyThatLetter() throws {
        let app = try openAlbums()
        tap("M", in: app)
        expectOnly("M", in: app, "M, far past the first page")
        expectShowing("M", in: app)
        attachShot(app, "albums-M-only")
        tap("X", in: app)
        expectOnly("X", in: app, "X, far ahead")
        tap("C", in: app)
        expectOnly("C", in: app, "C, before X")
        tap("#", in: app)
        expectOnly("#", in: app, "# itself")
        expectShowing("#", in: app)
        // Show all: the whole list, at its top.
        app.buttons["letter-filter-show-all"].tap()
        XCTAssertTrue(app.buttons["album-0"].waitForExistence(timeout: 10), "the whole list again, at its top")
        XCTAssertFalse(app.buttons["letter-filter-show-all"].exists, "the bar is gone")
        // The same letter again.
        tap("B", in: app)
        expectOnly("B", in: app, "B")
        tap("B", in: app)
        XCTAssertTrue(app.buttons["album-0"].waitForExistence(timeout: 10), "the same letter again shows all")
        // A letter with nothing: none in this library start with a digit-free "Q"? (Q has 12.) Use a search typed and cleared.
        let field = app.textFields["kind-search-albums"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        tap("D", in: app)
        expectOnly("D", in: app, "D before a search")
        field.tap()
        field.typeText("lane")
        XCTAssertFalse(app.buttons["letter-filter-show-all"].waitForExistence(timeout: 3), "a search ends the letter filter")
        let clear = app.buttons["kind-search-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        XCTAssertTrue(app.buttons["album-0"].waitForExistence(timeout: 10), "the whole list after the search")
        // Into an album and back: the filter is kept.
        tap("Q", in: app)
        expectOnly("Q", in: app, "Q")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Qane 02,'")).firstMatch.tap()
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        expectOnly("Q", in: app, "Q kept after opening an album and coming back")
        expectShowing("Q", in: app)
    }

    /// Round 44 L1 fix round 1 (I1; D696): leaving for another tab ends the filter (every tab's stack stays alive).
    @MainActor func testLeavingForAnotherTabEndsTheFilter() throws {
        let app = try openAlbums()
        tap("M", in: app)
        expectOnly("M", in: app, "M")
        let home = app.tabBars.buttons["Home"].exists ? app.tabBars.buttons["Home"] : app.buttons.matching(identifier: "Home").firstMatch
        let library = app.tabBars.buttons["Library"].exists ? app.tabBars.buttons["Library"] : app.buttons.matching(identifier: "Library").firstMatch
        home.tap()
        library.tap()
        XCTAssertTrue(app.buttons["album-0"].waitForExistence(timeout: 10), "the whole list after another tab")
        XCTAssertFalse(app.buttons["letter-filter-show-all"].exists, "no filter bar")
    }

    /// The finger dragged along the bar changes the letter live: the list is the last letter's when it lifts.
    @MainActor func testDragAlongTheBarFiltersLive() throws {
        let app = try openAlbums()
        let index = app.descendants(matching: .any)["letter-index"]
        XCTAssertTrue(index.waitForExistence(timeout: 5))
        func at(_ letter: String) -> XCUICoordinate {
            let letters = ["#"] + (UInt8(ascii: "A")...UInt8(ascii: "Z")).map { String(UnicodeScalar($0)) }
            let slot = CGFloat(letters.firstIndex(of: letter) ?? 0)
            let height = (index.frame.height - 16) / CGFloat(letters.count)
            return index.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 8 + (slot + 0.5) * height))
        }
        at("E").press(forDuration: 0.1, thenDragTo: at("H"))
        expectOnly("H", in: app, "the drag ended on H")
    }

    /// The same over a slow library (each answer 150 ms late, as a server across the internet): a second letter chosen
    /// while the first still loads wins, and nothing of the first ever shows.
    @MainActor func testSlowLibraryLatestLetterWins() async throws {
        library.stop()
        library = try await FakeLibrary.start(delay: .milliseconds(150))
        let app = try openAlbums()
        tap("T", in: app)
        tap("B", in: app)
        tap("F", in: app)
        tap("N", in: app)
        expectOnly("N", in: app, "slow library, N chosen last")
        expectShowing("N", in: app)
    }

    /// The same with small covers (three or more a row).
    @MainActor func testSmallCoversShowOnlyThatLetter() throws {
        let app = try openAlbums()
        let toggle = app.buttons["albums-cover-size"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()   // Large → Small
        tap("R", in: app)
        expectOnly("R", in: app, "small covers, R")
        tap("E", in: app)
        expectOnly("E", in: app, "small covers, E")
    }

    /// Artists (every one in memory): a letter shows only that letter at once, with Show all.
    @MainActor func testArtistsShowOnlyThatLetter() throws {
        let app = try openList("library-artists", firstItem: "letter-index")
        tap("M", in: app)
        expectOnly("M", in: app, "Artists, M")
        expectShowing("M", in: app)
        tap("M", in: app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '01 Days'")).firstMatch.waitForExistence(timeout: 10),
                      "the same letter again shows every artist")
    }

    /// Songs (server-paged): a letter shows only that letter; once the letters' starts are found a letter is one page read.
    @MainActor func testSongsShowOnlyThatLetterInOnePageRead() throws {
        let app = try openList("library-songs", firstItem: "song-0")
        // Wait for the background finder to have looked for every letter (27 seeks of eight-name block reads, then quiet).
        let quiet = NSPredicate { [library] _, _ in library!.songSeekReads > 10 && library!.secondsSinceSongRead > 1.5 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: quiet, object: nil)], timeout: 60), .completed,
                       "the letters' starts are found")
        let before = library.songPageReads
        tap("M", in: app)
        expectOnly("M", in: app, "Songs, M")
        XCTAssertEqual(library.songPageReads - before, 1, "one page read for a known start")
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

    /// Round 44 L1: Songs' reads, counted (a page is many rows; a letter seek reads one) and when the last one came.
    private let counts = NSLock()
    private var seekReads = 0, pageReads = 0
    private var lastSongRead = Date()
    var songSeekReads: Int { counts.withLock { seekReads } }
    var songPageReads: Int { counts.withLock { pageReads } }
    var secondsSinceSongRead: TimeInterval { counts.withLock { Date().timeIntervalSince(lastSongRead) } }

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
        // Round 44 L1: Songs in title order (the same names, `_start`/`_end`, with the total), and Artists.
        if path.hasSuffix("/api/song") {
            let names = Self.albums
            let start = min(max(Int(query["_start"] ?? "") ?? 0, 0), names.count)
            let end = min(max(Int(query["_end"] ?? "") ?? 0, start), names.count)
            counts.withLock {
                // Round 45 LF (D710): the seeks read aligned blocks of eight; a page is a longer read.
                if end - start > 8 { pageReads += 1 } else { seekReads += 1 }
                lastSongRead = Date()
            }
            let rows = (start..<end).map { i in
                #"{"id":"s\#(i)","title":"\#(names[i])","artist":"Corin Hale","album":"Saltwater Hymns","duration":200}"#
            }
            return (200, [("X-Total-Count", "\(names.count)")], Data("[\(rows.joined(separator: ","))]".utf8))
        }
        if path.hasPrefix("/api/") { return (200, [("X-Total-Count", "0")], Data("[]".utf8)) }
        if path.hasSuffix("/getArtists") || path.hasSuffix("/getArtists.view") {
            let rows = Self.albums.enumerated().map { #"{"id":"ar\#($0.offset)","name":"\#($0.element)","albumCount":1}"# }
            return (200, [], Self.ok(#""artists":{"index":[{"name":"all","artist":[\#(rows.joined(separator: ","))]}]}"#))
        }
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
