import Network
import UIKit
import XCTest

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, D475): the Siri Remote's Play/Pause toggles what is playing from any tab,
/// end to end. The library is a fake in this runner on 127.0.0.1 that also streams a short silent WAV (byte ranges
/// answered), so the TV's real player plays; the app queues three songs once signed in (`-MagpieTVUITestQueue`, Debug
/// only), since browsing comes from another workstream. Loopback only: nothing leaves the Mac.
final class NowPlayingUITests: XCTestCase {
    private var library: NowPlayingFakeLibrary!

    override func setUp() async throws {
        continueAfterFailure = false
        library = try await NowPlayingFakeLibrary.start()
    }

    override func tearDown() async throws {
        library?.stop()
    }

    @MainActor
    func testPlayPauseTogglesFromAnyTab() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest", "-MagpieTVUITestQueue"]
        app.launch()
        let remote = XCUIRemote.shared
        signIn(app, remote)

        // Something is queued: the Now Playing tab shows; open it.
        let nowPlayingTab = app.tabBars.buttons["Now Playing"]
        XCTAssertTrue(nowPlayingTab.waitForExistence(timeout: 20))
        selectTab(nowPlayingTab, remote)
        let playPause = app.buttons["tv-now-playing-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["tv-now-playing"].label.hasPrefix("Test Song 1"))
        XCTAssertTrue(wait(for: playPause, label: "Pause"), "playing once queued (label \(playPause.label))")
        XCTAssertGreaterThanOrEqual(library.streams, 1)

        // On Now Playing: Play/Pause pauses, and plays again.
        remote.press(.playPause)
        XCTAssertTrue(wait(for: playPause, label: "Play"), "paused (label \(playPause.label))")
        remote.press(.playPause)
        XCTAssertTrue(wait(for: playPause, label: "Pause"), "playing again (label \(playPause.label))")

        // From another tab: Play/Pause pauses what is playing (it starts nothing there).
        let settingsTab = app.tabBars.buttons["Settings"]
        selectTab(settingsTab, remote)
        remote.press(.playPause)
        selectTab(nowPlayingTab, remote)
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        XCTAssertTrue(wait(for: playPause, label: "Play"), "paused from Settings (label \(playPause.label))")
        XCTAssertTrue(app.staticTexts["tv-now-playing"].label.hasPrefix("Test Song 1"),
                      "the same song: nothing else was started")
    }

    /// Plan §5.9: with the scrubber focused, a click on the right edge goes forward 10 s; Back from Now Playing goes
    /// to the tab bar and the music plays on (never trapped).
    @MainActor
    func testEdgeClickSkipsTenAndBackLeaves() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest", "-MagpieTVUITestQueue"]
        app.launch()
        let remote = XCUIRemote.shared
        signIn(app, remote)
        let nowPlayingTab = app.tabBars.buttons["Now Playing"]
        XCTAssertTrue(nowPlayingTab.waitForExistence(timeout: 20))
        selectTab(nowPlayingTab, remote)
        let playPause = app.buttons["tv-now-playing-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        XCTAssertTrue(wait(for: playPause, label: "Pause"))
        remote.press(.playPause)   // paused, so the time holds still while it is read
        XCTAssertTrue(wait(for: playPause, label: "Play"))

        let scrubber = app.otherElements["tv-now-playing-scrubber"]
        XCTAssertTrue(scrubber.waitForExistence(timeout: 10))
        let before = seconds(scrubber)
        remote.press(.up)     // Round 33 N1 (D508): the scrubber sits above the transport row
        remote.press(.right)  // the right edge: forward 10 s
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.seconds(scrubber) >= before + 9
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 10), .completed,
                       "forward 10 s from \(before) (now \(scrubber.value as? String ?? "?"))")

        remote.press(.menu)   // Back: to the tab bar, not trapped
        let tabFocused = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.tabBars.buttons.allElementsBoundByIndex.contains { $0.hasFocus }
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [tabFocused], timeout: 10), .completed)
        XCTAssertTrue(nowPlayingTab.exists, "the music is still queued")
    }

    // MARK: - Round 33 N1 (owner, 2026-12-08; R5, D508–D512)

    /// Focus starts on Play/Pause; Queue lists the current song (marked, and focused) and what comes next; Select on a
    /// coming song plays it and goes back to Now Playing. Screenshots of both are attached (`N1-now-playing`,
    /// `N1-queue`).
    @MainActor
    func testFocusStartsOnPlayPauseAndQueueSelectPlaysOne() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest", "-MagpieTVUITestQueue"]
        app.launch()
        let remote = XCUIRemote.shared
        signIn(app, remote)
        let nowPlayingTab = app.tabBars.buttons["Now Playing"]
        XCTAssertTrue(nowPlayingTab.waitForExistence(timeout: 20))
        selectTab(nowPlayingTab, remote)
        let playPause = app.buttons["tv-now-playing-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFocus(playPause), "focus starts on Play/Pause")
        XCTAssertTrue(wait(for: playPause, label: "Pause"))
        XCTAssertTrue(app.buttons["tv-now-playing-shuffle"].exists)
        XCTAssertTrue(app.buttons["tv-now-playing-repeat"].exists)
        XCTAssertTrue(app.buttons["tv-now-playing-lyrics"].exists)
        remote.press(.playPause)   // paused, so the screenshot's times hold still
        XCTAssertTrue(wait(for: playPause, label: "Play"))
        attachScreenshot("N1-now-playing")

        let queue = app.buttons["tv-now-playing-queue"]
        focusSideways(queue, remote)
        remote.press(.select)
        let current = app.buttons["tv-queue-row-uitest-1"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        XCTAssertTrue(current.label.contains("Now Playing"), "the current song is marked in words (\(current.label))")
        XCTAssertTrue(app.buttons["tv-queue-row-uitest-3"].exists, "what comes next is listed")
        XCTAssertTrue(waitFocus(current), "focus starts on the current song")
        attachScreenshot("N1-queue")

        remote.press(.down)
        let next = app.buttons["tv-queue-row-uitest-2"]
        XCTAssertTrue(waitFocus(next))
        remote.press(.select)
        XCTAssertTrue(playPause.waitForExistence(timeout: 10), "back on Now Playing")
        let title = app.staticTexts["tv-now-playing"]
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in title.label.hasPrefix("Test Song 2") },
                                              object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 10), .completed, "Test Song 2 plays (\(title.label))")
    }

    /// Lyrics opens the words for the song; synced lines follow it with the current line marked; Menu goes back to
    /// Now Playing. A screenshot is attached (`N1-lyrics`).
    @MainActor
    func testLyricsFollowTheSongAndMenuCloses() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest", "-MagpieTVUITestQueue"]
        app.launch()
        let remote = XCUIRemote.shared
        signIn(app, remote)
        let nowPlayingTab = app.tabBars.buttons["Now Playing"]
        XCTAssertTrue(nowPlayingTab.waitForExistence(timeout: 20))
        selectTab(nowPlayingTab, remote)
        let playPause = app.buttons["tv-now-playing-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        XCTAssertTrue(wait(for: playPause, label: "Pause"))

        let lyrics = app.buttons["tv-now-playing-lyrics"]
        focusSideways(lyrics, remote)
        remote.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["tv-lyrics-synced"].waitForExistence(timeout: 10))
        let currentLine = app.staticTexts["tv-lyrics-current"]
        XCTAssertTrue(currentLine.waitForExistence(timeout: 10), "a current line is marked")
        let first = currentLine.label
        let followed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            currentLine.exists && currentLine.label != first
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [followed], timeout: 15), .completed, "the words follow the song")
        attachScreenshot("N1-lyrics")

        remote.press(.menu)
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.descendants(matching: .any)["tv-lyrics-synced"])
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "Menu closed Lyrics")
        XCTAssertTrue(app.staticTexts["tv-now-playing"].label.hasPrefix("Test Song 1"))
    }

    /// Fix round 1 (M4): song 2's lyrics are unsynced: they show as plain text, the remote moves down through the
    /// lines, and Menu goes back to Now Playing. A screenshot is attached (`N1-lyrics-plain`).
    @MainActor
    func testUnsyncedLyricsScrollAndMenuCloses() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest", "-MagpieTVUITestQueue"]
        app.launch()
        let remote = XCUIRemote.shared
        signIn(app, remote)
        let nowPlayingTab = app.tabBars.buttons["Now Playing"]
        XCTAssertTrue(nowPlayingTab.waitForExistence(timeout: 20))
        selectTab(nowPlayingTab, remote)
        let playPause = app.buttons["tv-now-playing-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        XCTAssertTrue(wait(for: playPause, label: "Pause"))

        focusSideways(app.buttons["Next"], remote)   // on to song 2
        remote.press(.select)
        let title = app.staticTexts["tv-now-playing"]
        let onTwo = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in title.label.hasPrefix("Test Song 2") },
                                              object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [onTwo], timeout: 10), .completed, "Test Song 2 plays (\(title.label))")

        focusSideways(app.buttons["tv-now-playing-lyrics"], remote)
        remote.press(.select)
        let plain = app.descendants(matching: .any)["tv-lyrics-plain"]
        XCTAssertTrue(plain.waitForExistence(timeout: 10), "unsynced words as plain text")
        XCTAssertFalse(app.descendants(matching: .any)["tv-lyrics-synced"].exists)
        let first = app.descendants(matching: .any)["tv-lyrics-plain-line-0"]
        XCTAssertTrue(waitFocus(first), "focus starts on the first line")
        for _ in 0..<3 { remote.press(.down) }
        XCTAssertTrue(waitFocus(app.descendants(matching: .any)["tv-lyrics-plain-line-4"]),
                      "the remote moves down through the lines (the blank one is skipped)")
        attachScreenshot("N1-lyrics-plain")

        remote.press(.menu)
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: plain)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "Menu closed Lyrics")
        XCTAssertTrue(title.label.hasPrefix("Test Song 2"))
    }

    /// The screen as it is now, kept with the test's results (the report's screenshots are exported from them).
    @MainActor
    private func attachScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Polls (no sleeps) until `element` has focus.
    @MainActor
    private func waitFocus(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"),
                                                         object: element)], timeout: timeout) == .completed
    }

    /// Along the transport row until `element` has focus.
    @MainActor
    private func focusSideways(_ element: XCUIElement, _ remote: XCUIRemote,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), file: file, line: line)
        for direction in [XCUIRemote.Button.right, .left] {
            for _ in 0..<8 where !element.hasFocus { remote.press(direction) }
            if element.hasFocus { return }
        }
        XCTAssertTrue(element.hasFocus, "couldn't focus \(element)", file: file, line: line)
    }

    /// The elapsed seconds in the scrubber's value ("0:12 of 0:30").
    @MainActor
    private func seconds(_ scrubber: XCUIElement) -> Int {
        let value = (scrubber.value as? String) ?? ""
        let elapsed = value.components(separatedBy: " of ").first ?? ""
        return elapsed.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    // MARK: - Helpers

    @MainActor
    private func signIn(_ app: XCUIApplication, _ remote: XCUIRemote) {
        let welcome = app.buttons["tv-welcome-sign-in"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 20))
        focus(welcome, remote)
        remote.press(.select)
        let address = app.textFields["tv-sign-in-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        type(library.url, into: address, app, remote)
        type("jordan", into: app.textFields["tv-sign-in-username"], app, remote)
        type("test-password-not-real", into: app.secureTextFields["tv-sign-in-password"], app, remote)
        let signIn = app.buttons["tv-sign-in-button"]
        focus(signIn, remote)
        remote.press(.select)
    }

    /// Polls (no sleeps) until the button's label is `label`.
    @MainActor
    private func wait(for element: XCUIElement, label: String, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
                                timeout: timeout) == .completed
    }

    /// Up to the tab bar, then sideways until `tab` has focus (a tvOS tab opens when focused).
    @MainActor
    private func selectTab(_ tab: XCUIElement, _ remote: XCUIRemote, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(tab.waitForExistence(timeout: 10), file: file, line: line)
        for _ in 0..<4 where !tab.hasFocus && !tabBarHasFocus(tab) { remote.press(.up) }
        for direction in [XCUIRemote.Button.left, .right] {
            for _ in 0..<7 where !tab.hasFocus { remote.press(direction) }
            if tab.hasFocus { break }
        }
        XCTAssertTrue(tab.hasFocus, "couldn't focus \(tab)", file: file, line: line)
        remote.press(.select)
    }

    @MainActor
    private func tabBarHasFocus(_ tab: XCUIElement) -> Bool {
        XCUIApplication().tabBars.buttons.allElementsBoundByIndex.contains { $0.hasFocus }
    }

    @MainActor
    private func focus(_ element: XCUIElement, _ remote: XCUIRemote, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), file: file, line: line)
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

/// A Navidrome stand-in on 127.0.0.1 for Now Playing: ping and `auth/login` as Navidrome; `stream` answers a silent
/// 30-second WAV (with byte ranges, as AVFoundation asks); everything else an empty "ok". Counts streams.
final class NowPlayingFakeLibrary: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "now-playing-fake-library")
    private let lock = NSLock()
    private var streamCount = 0
    private(set) var url = ""
    private let wav = NowPlayingFakeLibrary.silentWAV(seconds: 30)

    var streams: Int { lock.withLock { streamCount } }

    private init(listener: NWListener) { self.listener = listener }

    static func start() async throws -> NowPlayingFakeLibrary {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let library = NowPlayingFakeLibrary(listener: try NWListener(using: parameters))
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

    /// Round 33 N1: a made-up cover (a warm diagonal gradient with a ring), drawn here: no real artwork.
    static let cover: Data = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600))
        let image = renderer.image { context in
            let colours = [UIColor(red: 0.95, green: 0.45, blue: 0.25, alpha: 1).cgColor,
                           UIColor(red: 0.35, green: 0.15, blue: 0.55, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 600, y: 600), options: [])
            }
            UIColor(white: 1, alpha: 0.85).setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: 150, y: 150, width: 300, height: 300))
            ring.lineWidth = 24
            ring.stroke()
        }
        return image.pngData() ?? Data()
    }()

    /// 16-bit mono PCM at 8 kHz, all zeros.
    static func silentWAV(seconds: Int) -> Data {
        let rate = 8000, bytes = rate * 2 * seconds
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        d.append(Data(count: bytes))
        return d
    }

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
                let response = self.answer(request.method, request.path, range: request.range)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    private static func request(_ buffer: Data) -> (method: String, path: String, range: String?)? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        var length = 0
        var range: String?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch parts[0].lowercased() {
            case "content-length": length = Int(value) ?? 0
            case "range": range = value
            default: break
            }
        }
        guard buffer.count - end.upperBound >= length else { return nil }
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        let target = String(first[1])
        return (String(first[0]), URLComponents(string: target)?.path ?? target, range)
    }

    private func answer(_ method: String, _ path: String, range: String?) -> Data {
        if method == "POST", path.hasSuffix("/auth/login") {
            return Self.response(200, "application/json", Data(#"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}"#.utf8))
        }
        // Round 33 N1: a cover for the test songs, so the screenshots show the cover and its blurred colours.
        if path.hasSuffix("/rest/getCoverArt") || path.hasSuffix("/rest/getCoverArt.view") {
            return Self.response(200, "image/png", Self.cover)
        }
        if path.hasSuffix("/rest/stream") || path.hasSuffix("/rest/stream.view") {
            lock.withLock { streamCount += 1 }
            return stream(range: range)
        }
        if path.hasPrefix("/api/") { return Self.response(200, "application/json", Data("[]".utf8)) }
        return Self.response(200, "application/json", Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true}}"#.utf8))
    }

    /// The WAV, or the asked byte range of it ("bytes=a-b" or "bytes=a-").
    private func stream(range: String?) -> Data {
        let total = wav.count
        guard let range, range.hasPrefix("bytes=") else { return Self.response(200, "audio/wav", wav) }
        let bounds = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        let start = bounds.first.flatMap { Int($0) } ?? 0
        let end = min(bounds.count > 1 ? Int(bounds[1]) ?? (total - 1) : total - 1, total - 1)
        guard start >= 0, start <= end else { return Self.response(200, "audio/wav", wav) }
        let slice = wav.subdata(in: start..<(end + 1))
        return Self.response(206, "audio/wav", slice, extra: "Content-Range: bytes \(start)-\(end)/\(total)\r\nAccept-Ranges: bytes\r\n")
    }

    private static func response(_ status: Int, _ type: String, _ body: Data, extra: String = "") -> Data {
        let reason = status == 206 ? "Partial Content" : "OK"
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n\(extra)Connection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}
