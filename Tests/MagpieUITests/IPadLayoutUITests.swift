import Network
import UIKit
import XCTest

/// Round 32 I1 (owner, 2026-12-06: "identical to the ios version without the carplay features"; PD2–PD6): on an iPad
/// in a regular-width window, Now Playing opens full screen (two columns in landscape, the phone layout centred in
/// portrait), and a keyboard plays and pauses with Space, skips with ⌘→ and ⌘←, and goes to Search with ⌘F, while a
/// space typed into the search field stays a space. The library is a fake one served on 127.0.0.1 by this test runner
/// (`IPadFakeLibrary`: one album of six short silent songs), so no dev stack is needed and no real server is touched
/// (G0: loopback only). On an iPhone (a compact width) the tests skip: the phone's layout is pinned by its own suites.
final class IPadLayoutUITests: XCTestCase {
    private var library: IPadFakeLibrary!

    override func setUp() async throws {
        continueAfterFailure = false
        library = try await IPadFakeLibrary.start()
    }

    override func tearDown() async throws {
        library?.stop()
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    /// Signs in to the fake library, opens its album and plays the first song; returns once the mini player shows.
    /// Round 34 I1: the steps live in `launchPlaying(on:arguments:)`, shared with the landscape Now Playing tests.
    @MainActor private func launchPlaying() throws -> XCUIApplication {
        let app = try launchPlaying(on: library)
        attach(app, "mini-player")   // where iPadOS puts the mini player (the tab accessory, or the fallback)
        return app
    }

    @MainActor private func miniPlayer(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing:")).firstMatch
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testNowPlayingOpensFullScreenInRegularWidth() throws {
        let app = try launchPlaying()
        let mini = miniPlayer(app)
        mini.tap()
        let page = app.otherElements["now-playing"]
        XCTAssertTrue(app.buttons["np-play-pause"].waitForExistence(timeout: 10), "Now Playing")
        let window = app.windows.firstMatch.frame
        let title = app.staticTexts["np-title"]
        XCTAssertTrue(title.exists)
        // Portrait: the phone layout centred, at most 600 pt wide.
        XCTAssertGreaterThanOrEqual(title.frame.minX, (window.width - 600) / 2 - 1, "title \(title.frame)")
        XCTAssertLessThanOrEqual(title.frame.maxX, (window.width + 600) / 2 + 1, "title \(title.frame)")
        attach(app, "now-playing-portrait")

        // Landscape: two columns, the title in the right one. Only a page as wide as the window gets them (a sheet is
        // narrower than the 700 pt they need), so this is what shows it opened full screen.
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = NSPredicate { _, _ in app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }
        wait(for: [expectation(for: wide, evaluatedWith: nil)], timeout: 10)
        let landscape = app.windows.firstMatch.frame
        let moved = NSPredicate { _, _ in title.frame.minX > landscape.width * 0.4 }
        wait(for: [expectation(for: moved, evaluatedWith: nil)], timeout: 10)
        XCTAssertTrue(page.exists)
        XCTAssertGreaterThan(title.frame.minX, page.frame.minX + 520, "the art's column is left of the title")
        attach(app, "now-playing-landscape")

        app.buttons["Close Now Playing"].tap()
        XCTAssertTrue(app.buttons["np-play-pause"].waitForNonExistence(timeout: 10), "closed")
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
    }

    @MainActor func testKeyboardSpaceTogglesPlayback() throws {
        let app = try launchPlaying()
        let mini = miniPlayer(app)
        XCTAssertTrue(valueBecomes(mini, "Playing"), "playing before the key: \(String(describing: mini.value))")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(valueBecomes(mini, "Paused"), "Space pauses: \(String(describing: mini.value))")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(valueBecomes(mini, "Playing"), "Space plays again: \(String(describing: mini.value))")

        // ⌘→ and ⌘← skip.
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: .command)
        XCTAssertTrue(labelBecomes(mini, contains: "Track Two"), "⌘→: \(mini.label)")
        app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: .command)
        XCTAssertTrue(labelBecomes(mini, contains: "Track One"), "⌘←: \(mini.label)")

        // In Now Playing too.
        mini.tap()
        let playPause = app.buttons["np-play-pause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 10))
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(labelBecomes(playPause, equals: "Play"), "Space in Now Playing: \(playPause.label)")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(labelBecomes(playPause, equals: "Pause"), "Space in Now Playing: \(playPause.label)")
        app.buttons["Close Now Playing"].tap()
        XCTAssertTrue(playPause.waitForNonExistence(timeout: 10))

        // ⌘F goes to Search, where a space typed in the field is a space, not play/pause.
        app.typeKey("f", modifierFlags: .command)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "⌘F opens Search")
        field.tap()
        field.typeText("a b")
        XCTAssertEqual(field.value as? String, "a b")
        // Fix round 1 (M2): the hardware Space key itself (typeText may take another path) goes into the field too.
        field.typeKey(" ", modifierFlags: [])
        field.typeKey("c", modifierFlags: [])
        XCTAssertEqual(field.value as? String, "a b c", "the hardware Space typed a space")
        XCTAssertTrue(valueBecomes(mini, "Playing"), "typing a space kept playing: \(String(describing: mini.value))")

        // Round 32 I3 (iPad design critique M6, D498): ⌘← and ⌘→ while typing move the cursor, never the song.
        // Whichever song plays by now (the silent songs are a minute long; a slow run may have moved on by itself).
        let song = mini.label
        field.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: .command)
        field.typeKey("1", modifierFlags: [])   // a digit: a letter at the start would be capitalised
        XCTAssertEqual(field.value as? String, "1a b c", "⌘← moved the cursor to the start of the field")
        field.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: .command)
        field.typeKey("2", modifierFlags: [])
        XCTAssertEqual(field.value as? String, "1a b c2", "⌘→ moved the cursor to the end of the field")
        let skipped = NSPredicate { _, _ in mini.exists && mini.label != song }
        XCTAssertNotEqual(XCTWaiter().wait(for: [expectation(for: skipped, evaluatedWith: nil)], timeout: 2), .completed,
                          "⌘→ in the field skipped the song: \(song) → \(mini.label)")
    }

    /// Round 32 I3 (iPad design critique M3, D495): on a large iPad in landscape the three tabs stay in the top bar,
    /// side by side; there is no sidebar (nor its button) to open.
    @MainActor func testTabsStayInTheTopBarInLandscape() throws {
        let app = try launchPlaying()
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = NSPredicate { _, _ in app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }
        wait(for: [expectation(for: wide, evaluatedWith: nil)], timeout: 10)
        let home = app.buttons["Home"].firstMatch, library = app.buttons["Library"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 10) && library.exists, "the tabs")
        let level = NSPredicate { _, _ in abs(home.frame.midY - library.frame.midY) < 4 }
        wait(for: [expectation(for: level, evaluatedWith: nil)], timeout: 10)
        XCTAssertLessThan(home.frame.maxY, 160, "in the top bar: \(home.frame)")
        XCTAssertNotEqual(home.frame.minX, library.frame.minX, "side by side: \(home.frame) \(library.frame)")
        let sidebar = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "sidebar"))
        XCTAssertEqual(sidebar.count, 0, "no sidebar button: \(sidebar.allElementsBoundByIndex.map(\.label))")
        attach(app, "tabs-landscape")
    }

    /// Round 32 I3 (iPad design critique M5, D497): Now Playing shown full screen closes with a downward swipe on its
    /// top bar or on the cover, as the phone's sheet does.
    @MainActor func testSwipeDownClosesFullScreenNowPlaying() throws {
        let app = try launchPlaying()
        let mini = miniPlayer(app)
        let playPause = app.buttons["np-play-pause"]
        for place in ["top bar", "cover"] {
            mini.tap()
            XCTAssertTrue(playPause.waitForExistence(timeout: 10), "Now Playing")
            let close = app.buttons["Close Now Playing"]
            let title = app.staticTexts["np-title"]
            XCTAssertTrue(close.exists && title.exists)
            let window = app.windows.firstMatch
            // The top bar is the close button's row; the cover sits between it and the title (portrait).
            let y = place == "top bar" ? close.frame.midY : (close.frame.maxY + title.frame.minY) / 2
            let start = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.frame.midX, dy: y))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 360)))
            XCTAssertTrue(playPause.waitForNonExistence(timeout: 10), "a swipe down on the \(place) closed it")
            XCTAssertTrue(mini.waitForExistence(timeout: 5))
        }
    }

    @MainActor private func valueBecomes(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate { _, _ in (element.value as? String) == value }
        return XCTWaiter().wait(for: [expectation(for: predicate, evaluatedWith: nil)], timeout: timeout) == .completed
    }

    @MainActor private func labelBecomes(_ element: XCUIElement, contains text: String? = nil, equals exact: String? = nil,
                                         timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate { _, _ in
            guard element.exists else { return false }
            if let exact { return element.label == exact }
            return text.map { element.label.contains($0) } ?? false
        }
        return XCTWaiter().wait(for: [expectation(for: predicate, evaluatedWith: nil)], timeout: timeout) == .completed
    }
}

/// A fake library on 127.0.0.1, served by the test runner: the Subsonic ping, Navidrome's `auth/login`, one album
/// ("Atlas of Small Hours", six songs) for every album list, the album itself, and each song as a minute of silence
/// (a WAV, with byte ranges, as AVFoundation asks). Anything else is an empty "ok" (or `[]` for the native API).
/// Round 34 I1 (owner, 2026-12-09): `showcase` also serves a cover for the album, a long first title and artist, and
/// synced lyrics (with `songLyrics` advertised), so the landscape Now Playing shots show what the owner sees.
final class IPadFakeLibrary: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "ipad-fake-library")
    private(set) var url = ""
    private let showcase: Bool
    /// Round 35 I2 (owner, 2026-12-11): the first two songs have covers that aren't square (wide, then tall).
    private let oddCovers: Bool

    static let titles = ["Track One", "Track Two", "Track Three", "Track Four", "Track Five", "Track Six"]
    /// One minute of 8 kHz, 16-bit mono silence.
    static let wav: Data = {
        let rate: UInt32 = 8000, seconds: UInt32 = 60
        let dataSize = rate * 2 * seconds
        var d = Data()
        func le32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le32(36 + dataSize); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); le32(16); le16(1); le16(1); le32(rate); le32(rate * 2); le16(2); le16(16)
        d.append(contentsOf: Array("data".utf8)); le32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }()

    /// Round 34 I1: the showcase's first song and artist, long enough to wrap in the right column.
    static let showcaseTitle = "Track One (North by Northwest, Under the Lighthouse at the End of the Long Pier)"
    static let showcaseArtist = "The Midnight Cartographers and the Harbour Lights Orchestra"
    /// Round 34 I1: the showcase's cover, a 600 pt square of colour bands (any picture will do; this one reads as art).
    static let cover: Data = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).pngData { context in
        let colours: [UIColor] = [.systemIndigo, .systemPurple, .systemPink, .systemOrange, .systemYellow]
        for (i, colour) in colours.enumerated() {
            colour.setFill()
            context.fill(CGRect(x: 0, y: CGFloat(i) * 120, width: 600, height: 120))
        }
        UIColor.white.withAlphaComponent(0.85).setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 180, y: 180, width: 240, height: 240))
    }
    /// Round 35 I2 (owner, 2026-12-11: "The album art is overlapping the content on the right"): covers that aren't
    /// square, as real albums often have (a scan, a wide digital booklet). Bands of colour with a centred circle, as above.
    static func cover(width: CGFloat, height: CGFloat) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).pngData { context in
            let colours: [UIColor] = [.systemTeal, .systemBlue, .systemIndigo, .systemPurple, .systemPink]
            for (i, colour) in colours.enumerated() {
                colour.setFill()
                context.fill(CGRect(x: CGFloat(i) * width / 5, y: 0, width: width / 5, height: height))
            }
            UIColor.white.withAlphaComponent(0.85).setFill()
            let r = min(width, height) * 0.2
            context.cgContext.fillEllipse(in: CGRect(x: width / 2 - r, y: height / 2 - r, width: 2 * r, height: 2 * r))
        }
    }
    static let wideCover = cover(width: 1200, height: 675)
    static let tallCover = cover(width: 600, height: 900)

    /// Round 34 I1: synced lyrics, more lines than any column shows at once.
    static let lyrics: String = (0..<40).map { i in
        #"{"start":\#(i * 4000),"value":"Line \#(i + 1) of the long way home, under the harbour lights"}"#
    }.joined(separator: ",")

    private init(listener: NWListener, showcase: Bool, oddCovers: Bool) {
        self.listener = listener; self.showcase = showcase; self.oddCovers = oddCovers
    }

    /// `oddCovers` (round 35 I2) implies `showcase`: the first song's cover is wide, the second's tall, the rest square.
    static func start(showcase: Bool = false, oddCovers: Bool = false) async throws -> IPadFakeLibrary {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let library = IPadFakeLibrary(listener: try NWListener(using: parameters), showcase: showcase || oddCovers,
                                      oddCovers: oddCovers)
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            let once = IPadOnce()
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
                let (status, headers, body) = self.answer(request.method, request.target, range: request.range)
                let reason = status == 200 ? "OK" : status == 206 ? "Partial Content" : "Not Found"
                var head = "HTTP/1.1 \(status) \(reason)\r\n"
                for (name, value) in headers { head += "\(name): \(value)\r\n" }
                head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                let reply = Data(head.utf8) + body
                connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    /// The request line and any `Range: bytes=a-b`, once the headers and any body are in.
    private static func request(_ buffer: Data) -> (method: String, target: String, range: ClosedRange<Int>?)? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        var length = 0
        var range: ClosedRange<Int>?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch parts[0].lowercased() {
            case "content-length": length = min(max(Int(value) ?? 0, 0), 1 << 20)
            case "range":
                let bounds = value.replacingOccurrences(of: "bytes=", with: "").split(separator: "-", omittingEmptySubsequences: false)
                if bounds.count == 2, let lower = Int(bounds[0]), lower >= 0 {
                    let upper = Int(bounds[1]) ?? (wav.count - 1)
                    let top = min(upper, wav.count - 1)
                    if lower <= top { range = lower...top }
                }
            default: break
            }
        }
        guard buffer.count - end.upperBound >= length else { return nil }
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        return (String(first[0]), String(first[1]), range)
    }

    private static func ok(_ body: String = "") -> Data {
        Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true\#(body.isEmpty ? "" : "," + body)}}"#.utf8)
    }

    private var album: String {
        #"{"id":"al0","name":"Atlas of Small Hours","artist":"Corin Hale","artistId":"ar1","songCount":6,"duration":360\#(coverField)}"#
    }

    /// Round 34 I1: the showcase's cover id on the album and its songs.
    private var coverField: String { showcase ? #","coverArt":"al0""# : "" }

    private func song(_ i: Int) -> String {
        let title = showcase && i == 0 ? Self.showcaseTitle : Self.titles[i]
        let artist = showcase && i == 0 ? Self.showcaseArtist : "Corin Hale"
        let cover = oddCovers && i < 2 ? #","coverArt":"\#(i == 0 ? "wide" : "tall")""# : coverField
        return #"{"id":"t\#(i)","parent":"al0","isDir":false,"title":"\#(title)","album":"Atlas of Small Hours","artist":"\#(artist)","albumId":"al0","artistId":"ar1","track":\#(i + 1),"duration":60,"suffix":"wav","contentType":"audio/wav","bitRate":128,"type":"music","size":\#(Self.wav.count)\#(cover)}"#
    }

    private func answer(_ method: String, _ target: String, range: ClosedRange<Int>?) -> (Int, [(String, String)], Data) {
        let json = [("Content-Type", "application/json")]
        let parts = URLComponents(string: target)
        let path = parts?.path ?? target
        if method == "POST", path.hasSuffix("/auth/login") {
            return (200, json, Data(#"{"id":"u1","isAdmin":true,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}"#.utf8))
        }
        if path.hasPrefix("/api/") { return (200, json + [("X-Total-Count", "0")], Data("[]".utf8)) }
        if path.hasSuffix("/getCoverArt") || path.hasSuffix("/getCoverArt.view") {
            guard showcase else { return (404, [], Data()) }
            let id = parts?.queryItems?.first { $0.name == "id" }?.value
            let image = id == "wide" ? Self.wideCover : id == "tall" ? Self.tallCover : Self.cover
            return (200, [("Content-Type", "image/png")], image)
        }
        if showcase, path.hasSuffix("/getOpenSubsonicExtensions") || path.hasSuffix("/getOpenSubsonicExtensions.view") {
            return (200, json, Self.ok(#""openSubsonicExtensions":[{"name":"songLyrics","versions":[1]}]"#))
        }
        if showcase, path.hasSuffix("/getLyricsBySongId") || path.hasSuffix("/getLyricsBySongId.view") {
            return (200, json, Self.ok(#""lyricsList":{"structuredLyrics":[{"lang":"eng","offset":0,"synced":true,"line":[\#(Self.lyrics)]}]}"#))
        }
        if path.hasSuffix("/stream") || path.hasSuffix("/stream.view") || path.hasSuffix("/download")
            || path.hasSuffix("/download.view") {
            let audio = [("Content-Type", "audio/wav"), ("Accept-Ranges", "bytes")]
            if let range {
                return (206, audio + [("Content-Range", "bytes \(range.lowerBound)-\(range.upperBound)/\(Self.wav.count)")],
                        Self.wav.subdata(in: range.lowerBound..<(range.upperBound + 1)))
            }
            return (200, audio, Self.wav)
        }
        if path.hasSuffix("/getAlbumList2") || path.hasSuffix("/getAlbumList2.view") {
            let offset = Int(parts?.queryItems?.first { $0.name == "offset" }?.value ?? "") ?? 0
            return (200, json, Self.ok(#""albumList2":{"album":[\#(offset == 0 ? album : "")]}"#))
        }
        if path.hasSuffix("/getAlbum") || path.hasSuffix("/getAlbum.view") {
            let songs = Self.titles.indices.map(song).joined(separator: ",")
            let body = album.dropLast() + #","song":[\#(songs)]}"#
            return (200, json, Self.ok(#""album":\#(body)"#))
        }
        return (200, json, Self.ok())
    }
}

/// Runs its closure the first time only (the listener's state can change more than once).
private final class IPadOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in defer { done = true }; return !done }
        if first { body() }
    }
}
