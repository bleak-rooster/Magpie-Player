import XCTest

/// Round 34 I1 (owner, 2026-12-09: "the landscape view of the now playing looks terrible and has to be corrected"):
/// Now Playing in landscape on an iPad, from a real launch against the showcase fake library (a cover, a long title and
/// artist, synced lyrics; `IPadFakeLibrary`, 127.0.0.1 only, G0). The art and the right column sit side by side as one
/// group, centred in the page both ways, without overlapping, inside the page's safe area, at the default text size and
/// at the largest standard one, with the art or the lyrics showing.
/// With `MAGPIE_SHOTS_REQUESTS` (passed as `TEST_RUNNER_MAGPIE_SHOTS_REQUESTS`) the host is asked to take each state's
/// picture from the simulator, named `<device>-<text size>-<mode>`: the round's before and after shots. On an iPhone (a compact
/// width) the tests skip: the phone's layout is pinned by its own suites.
final class IPadNowPlayingLandscapeUITests: XCTestCase {
    private var library: IPadFakeLibrary!

    override func setUp() async throws {
        continueAfterFailure = true   // every shot is taken, and every defect reported, in one run
        // Round 35 I2: the covers test gets a wide and a tall cover too (set up here: an async test that waits hangs).
        library = try await IPadFakeLibrary.start(showcase: true,
                                                  oddCovers: name.contains("CoversOfAnyShape") || name.contains("Portrait"))
    }

    override func tearDown() async throws {
        library?.stop()
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor func testLandscapeAtTheDefaultTextSize() throws {
        try checkLandscape(textSize: "default", arguments: [])
    }

    @MainActor func testLandscapeAtTheLargestStandardTextSize() throws {
        try checkLandscape(textSize: "xxxl", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
    }

    /// Round 35 I2 (owner, 2026-12-11, on an 11-inch iPad: "the landscape now playing screen is completely
    /// inappropriately arranged. The album art is overlapping the content on the right"): with covers that aren't
    /// square (wide, then tall, then square), opened in portrait and turned to landscape while it shows. The cover is
    /// drawn only inside its square; nothing it draws touches the right column or any control; every control is inside
    /// the safe area and unclipped; the outer margins match and are generous, the gutter is clear, the top bar lines up
    /// with the pair and the pair is centred down the room. Shots: `<device>-portrait`, then `<device>-<cover>`.
    @MainActor func testLandscapeIsWellArrangedWithCoversOfAnyShape() throws {
        try checkCovers()
    }

    /// Round 35 I2 review M2: in portrait, on a phone (the sheet) or an iPad (the centred page), a wide and then a tall
    /// cover is drawn only inside its square slot, inside the window, clear of the title. Runs on an iPhone too.
    @MainActor func testPortraitCoverStaysInItsSlot() throws {
        let app = try launchPlaying(on: library, allowCompact: true)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing:")).firstMatch.tap()
        XCTAssertTrue(app.buttons["np-play-pause"].waitForExistence(timeout: 10), "Now Playing")
        let loaded = app.descendants(matching: .any)["np-art-loaded"]
        let slot = app.otherElements["np-art-frame"], drawn = app.otherElements["np-art-drawn"]
        let device = Self.device(app.windows.firstMatch.frame.size)
        for (cover, title) in [("wide", "Track One (North"), ("tall", "Track Two")] {
            XCTAssertTrue(waitFor { app.staticTexts["np-title"].label.hasPrefix(title) }, "\(cover): \(title)")
            XCTAssertTrue(waitFor { (loaded.value as? String) == "artwork-loaded" }, "the \(cover) cover loaded")
            XCTAssertTrue(slot.waitForExistence(timeout: 10), "the art's slot")
            try settle(app, [slot, drawn])
            shoot(app, "\(device)-portrait-\(cover)")
            expectInSlot(app, mode: "\(device) portrait \(cover) cover")
            if cover == "wide" { app.otherElements["now-playing"].buttons["Next"].tap() }
        }
    }

    /// Round 35 I2 review M2: the drawn cover sits inside its slot and the window, and clear of the title.
    @MainActor private func expectInSlot(_ app: XCUIApplication, mode: String) {
        let window = app.windows.firstMatch.frame
        let slot = app.otherElements["np-art-frame"].frame, drawn = app.otherElements["np-art-drawn"].frame
        let title = app.staticTexts["np-title"].frame
        let detail = "\(mode): window \(window), slot \(slot), drawn \(drawn), title \(title)"
        XCTAssertTrue(slot.insetBy(dx: -1, dy: -1).contains(drawn), "the cover is drawn inside its slot: \(detail)")
        XCTAssertTrue(window.insetBy(dx: -0.5, dy: -0.5).contains(drawn), "the cover is inside the window: \(detail)")
        XCTAssertFalse(drawn.insetBy(dx: 1, dy: 1).intersects(title), "the cover is clear of the title: \(detail)")
        XCTAssertLessThanOrEqual(abs(drawn.width - drawn.height), 1, "the cover is square: \(detail)")
    }

    @MainActor private func checkCovers() throws {
        let app = try launchPlaying(on: library)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing:")).firstMatch.tap()
        XCTAssertTrue(app.buttons["np-play-pause"].waitForExistence(timeout: 10), "Now Playing")
        let loaded = app.descendants(matching: .any)["np-art-loaded"]
        XCTAssertTrue(waitFor { (loaded.value as? String) == "artwork-loaded" }, "the cover loaded")
        let drawn = app.otherElements["np-art-drawn"]
        try settle(app, [drawn, app.staticTexts["np-title"]])
        shoot(app, "\(Self.device(app.windows.firstMatch.frame.size))-portrait")
        expectInSlot(app, mode: "\(Self.device(app.windows.firstMatch.frame.size)) portrait wide cover")   // review M2

        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = NSPredicate { _, _ in app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }
        wait(for: [expectation(for: wide, evaluatedWith: nil)], timeout: 10)
        let art = app.otherElements["np-art-frame"], column = app.otherElements["np-right-column"]
        XCTAssertTrue(art.waitForExistence(timeout: 10) && column.waitForExistence(timeout: 10), "two columns")
        let device = Self.device(app.windows.firstMatch.frame.size)
        for (cover, title) in [("wide", "Track One (North"), ("tall", "Track Two"), ("square", "Track Three")] {
            XCTAssertTrue(waitFor { app.staticTexts["np-title"].label.hasPrefix(title) }, "\(cover): \(title)")
            XCTAssertTrue(waitFor { (loaded.value as? String) == "artwork-loaded" }, "the \(cover) cover loaded")
            try settle(app, [art, column, drawn])
            shoot(app, "\(device)-\(cover)")
            expectArranged(app, mode: "\(device) \(cover) cover")
            if cover == "wide" {
                // Review M4: the lyrics beside a wide cover; the cover stays in its square, clear of every line.
                let page = app.otherElements["now-playing"]
                let lines = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Line "))
                // One tap: the Lyrics button sits within a wide cover's overflow beside the art; before the sleeve kept
                // its taps to its square, that invisible overflow took this tap and the lyrics never opened.
                let toggle = page.buttons["Lyrics"]
                toggle.tap()
                XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 10), "the lyrics: \(toggle.debugDescription)")
                try settle(app, [art, column, drawn])
                shoot(app, "\(device)-wide-lyrics")
                expectArranged(app, mode: "\(device) wide cover, lyrics")
                let drawnFrame = app.otherElements["np-art-drawn"].frame
                for line in lines.allElementsBoundByIndex.prefix(12) where line.exists && !line.frame.isEmpty {
                    XCTAssertFalse(drawnFrame.insetBy(dx: 1, dy: 1).intersects(line.frame),
                                   "the cover \(drawnFrame) overlaps the lyric \(line.frame)")
                }
                let upNext = page.buttons["np-up-next-list"]
                toggle.tap()
                XCTAssertTrue(upNext.waitForExistence(timeout: 10), "Up next is back")
            }
            if cover != "square" { app.otherElements["now-playing"].buttons["Next"].tap() }
        }
    }

    /// Round 35 I2: nothing overlaps, nothing is clipped or outside the safe area, and the gaps are balanced.
    @MainActor private func expectArranged(_ app: XCUIApplication, mode: String) {
        let window = app.windows.firstMatch.frame
        let safe = CGRect(x: window.minX, y: window.minY + 24, width: window.width, height: window.height - 44)
        let art = app.otherElements["np-art-frame"].frame, drawn = app.otherElements["np-art-drawn"].frame
        let column = app.otherElements["np-right-column"].frame
        let close = app.buttons["Close Now Playing"].frame, more = app.buttons["np-more"].frame
        let detail = "\(mode): window \(window), art \(art), drawn \(drawn), column \(column)"
        XCTAssertTrue(art.insetBy(dx: -1, dy: -1).contains(drawn), "the cover is drawn inside its square: \(detail)")
        XCTAssertFalse(drawn.insetBy(dx: 1, dy: 1).intersects(column), "the cover doesn't reach the column: \(detail)")
        XCTAssertTrue(safe.insetBy(dx: -0.5, dy: -0.5).contains(drawn), "the cover is inside the safe area: \(detail)")
        // Only Now Playing's own controls (the mini player under the cover has its own Previous and Next).
        let page = app.otherElements["now-playing"]
        let controls: [(String, XCUIElement)] = [
            ("close", page.buttons["Close Now Playing"]), ("more", page.buttons["np-more"]),
            ("album", page.buttons["np-album-link"]), ("title", page.staticTexts["np-title"]),
            ("artist", page.buttons["np-artist-link"]), ("star", page.buttons["Star"]),
            ("position", page.sliders["Playback position"]), ("previous", page.buttons["Previous"]),
            ("play", page.buttons["np-play-pause"]), ("next", page.buttons["Next"]), ("lyrics", page.buttons["Lyrics"]),
            ("up next", page.buttons["np-up-next-list"]), ("queue", page.buttons["Queue"]),
        ]
        for (name, element) in controls where element.exists {
            let frame = element.frame
            XCTAssertFalse(drawn.insetBy(dx: 1, dy: 1).intersects(frame), "the cover overlaps the \(name) \(frame): \(detail)")
            XCTAssertTrue(safe.insetBy(dx: -0.5, dy: -0.5).contains(frame), "the \(name) \(frame) is inside the safe area: \(detail)")
            if !["close", "more", "album"].contains(name) {
                XCTAssertTrue(column.insetBy(dx: -1, dy: -1).contains(frame), "the \(name) \(frame) is whole in the column: \(detail)")
            }
        }
        // Across: matching outer margins, generous ones, and a clear gutter; the top bar spans the pair.
        let left = art.minX - window.minX, right = window.maxX - column.maxX, gutter = column.minX - art.maxX
        XCTAssertLessThanOrEqual(abs(left - right), 2, "the outer margins match (\(left), \(right)): \(detail)")
        XCTAssertGreaterThanOrEqual(min(left, right), 44, "the outer margins are generous (\(left), \(right)): \(detail)")
        XCTAssertGreaterThanOrEqual(gutter, 32, "a clear gutter (\(gutter)): \(detail)")
        XCTAssertLessThanOrEqual(abs(close.minX - art.minX), 2, "the close button lines up with the art: \(close), \(detail)")
        XCTAssertLessThanOrEqual(abs(more.maxX - column.maxX), 2, "the menu lines up with the column: \(more), \(detail)")
        // Down: as much room above the pair (below the top bar) as below it, within one spacing step.
        let above = min(art.minY, column.minY) - close.maxY, below = safe.maxY - max(art.maxY, column.maxY)
        XCTAssertGreaterThanOrEqual(above, 0, "the pair sits below the top bar: \(detail)")
        XCTAssertLessThanOrEqual(abs(above - below), 24, "the pair is centred down the room (\(above), \(below)): \(detail)")
        XCTAssertLessThanOrEqual(abs(art.width - art.height), 1, "the art is square: \(detail)")
    }

    /// Opens Now Playing in landscape, checks (and shoots) the art, then the lyrics.
    @MainActor private func checkLandscape(textSize: String, arguments: [String]) throws {
        let app = try launchPlaying(on: library, arguments: arguments)
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = NSPredicate { _, _ in app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }
        wait(for: [expectation(for: wide, evaluatedWith: nil)], timeout: 10)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing:")).firstMatch.tap()
        XCTAssertTrue(app.buttons["np-play-pause"].waitForExistence(timeout: 10), "Now Playing")
        let art = app.otherElements["np-art-frame"], column = app.otherElements["np-right-column"]
        XCTAssertTrue(art.waitForExistence(timeout: 10) && column.waitForExistence(timeout: 10), "two columns")
        let loaded = app.descendants(matching: .any)["np-art-loaded"]
        XCTAssertTrue(waitFor { (loaded.value as? String) == "artwork-loaded" }, "the cover loaded")
        XCTAssertTrue(waitFor { app.staticTexts["np-title"].label.hasPrefix("Track One (North") }, "the long title")
        try settle(app, [art, column])
        let device = Self.device(app.windows.firstMatch.frame.size)
        shoot(app, "\(device)-\(textSize)-art")
        expectBalanced(app, art: art, column: column, mode: "\(device) \(textSize) art")

        app.buttons["Lyrics"].tap()
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Line ")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10), "the lyrics")
        try settle(app, [art, column])
        shoot(app, "\(device)-\(textSize)-lyrics")
        expectBalanced(app, art: art, column: column, mode: "\(device) \(textSize) lyrics", lyrics: true)
    }

    /// The art and the right column: side by side and apart, the pair centred across the window and down the room below
    /// the top bar, all inside the safe area (a landscape iPad's: 24 pt status bar, 20 pt home indicator), the art a
    /// deliberate size.
    @MainActor private func expectBalanced(_ app: XCUIApplication, art: XCUIElement, column: XCUIElement, mode: String,
                                           lyrics: Bool = false) {
        let window = app.windows.firstMatch.frame
        let safe = CGRect(x: window.minX, y: window.minY + 24, width: window.width, height: window.height - 44)
        let a = art.frame, c = column.frame
        let close = app.buttons["Close Now Playing"].frame
        let detail = "\(mode): window \(window), art \(a), column \(c), close \(close)"
        XCTAssertGreaterThanOrEqual(c.minX - a.maxX, 32, "the art and the column don't overlap and stand apart: \(detail)")
        for (name, frame) in [("art", a), ("column", c), ("top bar", close)] {
            XCTAssertTrue(safe.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(name) inside the safe area: \(detail)")
        }
        // Centred across: the margins left of the art and right of the column match.
        XCTAssertLessThanOrEqual(abs((a.minX - window.minX) - (window.maxX - c.maxX)), 2, "the pair is centred across: \(detail)")
        // Down: the art and the column share a centre line, centred in the room between the top bar and the page's foot.
        XCTAssertLessThanOrEqual(abs(a.midY - c.midY), 2, "the art and the column share a centre: \(detail)")
        XCTAssertGreaterThanOrEqual(min(a.minY, c.minY), close.maxY, "the pair sits below the top bar: \(detail)")
        let roomTop = close.maxY, roomBottom = safe.maxY - 16
        XCTAssertLessThanOrEqual(abs(a.midY - (roomTop + roomBottom) / 2), 24, "centred in the room below the top bar: \(detail)")
        // The art takes most of the room's height and is the bigger part of the window's width.
        XCTAssertGreaterThanOrEqual(a.height, 0.7 * (roomBottom - roomTop), "the art fills the height: \(detail)")
        XCTAssertGreaterThanOrEqual(a.width, 0.4 * (window.width - 48), "the art is the big half: \(detail)")
        guard !lyrics else { return }
        // Beside the art the column is one block as tall as the art (Up next fills the rows between): its title starts
        // at the art's top and its bottom row ends at the art's bottom, rather than running from the top bar to the
        // page's foot with the art floating halfway.
        let title = app.staticTexts["np-title"].frame, queue = app.buttons["Queue"].frame
        // R34I1 review M1: never shorter than the art; exactly as tall while Up next fills it.
        XCTAssertGreaterThanOrEqual(c.height, a.height - 2, "the column is at least as tall as the art: \(detail)")
        if app.buttons["np-up-next-list"].exists {
            XCTAssertLessThanOrEqual(abs(c.height - a.height), 2, "the column is as tall as the art: \(detail)")
        }
        XCTAssertLessThanOrEqual(abs(title.minY - c.minY), 4, "the title starts the column: \(detail), title \(title)")
        XCTAssertLessThanOrEqual(abs(queue.midY - (c.maxY - 22)), 4, "the bottom row (44 pt) ends the column: \(detail), queue \(queue)")
    }

    /// Polls until the frames stop moving (the page lays out once its parts have measured).
    @MainActor private func settle(_ app: XCUIApplication, _ elements: [XCUIElement]) throws {
        var last: [CGRect] = []
        var steady = 0
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, steady < 3 {
            let now = elements.map(\.frame)
            steady = now == last ? steady + 1 : 0
            last = now
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertGreaterThanOrEqual(steady, 3, "Now Playing kept moving: \(last)")
    }

    @MainActor private func waitFor(_ timeout: TimeInterval = 15, _ condition: @escaping () -> Bool) -> Bool {
        let predicate = NSPredicate { _, _ in condition() }
        return XCTWaiter().wait(for: [expectation(for: predicate, evaluatedWith: nil)], timeout: timeout) == .completed
    }

    /// An attachment always. With `MAGPIE_SHOTS_REQUESTS` (a folder the host watches), the host takes the picture from
    /// the simulator itself: XCTest's own screenshot of a landscape iPad comes out cropped. The test writes
    /// `<name>.want` and waits (with a deadline) for the host to write `<name>.done` once it has the picture.
    @MainActor private func shoot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        guard let dir = ProcessInfo.processInfo.environment["MAGPIE_SHOTS_REQUESTS"], !dir.isEmpty else { return }
        let folder = URL(fileURLWithPath: dir)
        let done = folder.appendingPathComponent("\(name).done")
        XCTAssertNoThrow(try Data().write(to: folder.appendingPathComponent("\(name).want")))
        XCTAssertTrue(waitFor(30) { FileManager.default.fileExists(atPath: done.path) }, "the host took \(name)")
    }

    /// The review devices by their landscape window: 13-inch, 11-inch and mini; anything else by its size.
    private static func device(_ size: CGSize) -> String {
        switch (Int(size.width), Int(size.height)) {
        case (1376, 1032): "13in"
        case (1210, 834): "11in"
        case (1133, 744): "mini"
        case (1180, 820): "11in-air"
        default: "\(Int(size.width))x\(Int(size.height))"
        }
    }
}

extension XCTestCase {
    /// Round 32 I1 (moved here in round 34 I1, to be shared): signs in to the fake library, opens its album and plays the
    /// first song; returns once the mini player shows. Skips on a compact window (an iPhone).
    /// Round 35 I2 review M2: `allowCompact` signs in on an iPhone too, for the portrait cover check.
    @MainActor func launchPlaying(on library: IPadFakeLibrary, arguments extra: [String] = [],
                                  allowCompact: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieResetLayouts", "YES",
                               "-MagpieNetwork", "wifi"] + extra
        app.launch()
        guard allowCompact || app.windows.firstMatch.frame.width >= 700 else {
            throw XCTSkip("an iPad layout test: this window is compact (\(app.windows.firstMatch.frame.width) pt)")
        }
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
        // iPadOS 26's tabs sit at the top (PD2); they are buttons whichever bar shows them.
        let tab = app.buttons["Library"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "did not reach the tabs")
        let albums = app.buttons["library-albums"]
        for _ in 0..<3 where !albums.exists {
            tab.tap()
            _ = albums.waitForExistence(timeout: 5)
        }
        albums.tap()
        let album = app.buttons["album-0"]
        XCTAssertTrue(album.waitForExistence(timeout: 15), "the album")
        album.tap()
        let track = app.buttons["track-0"]
        XCTAssertTrue(track.waitForExistence(timeout: 15), "the album's first song")
        track.tap()
        let mini = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing:")).firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "the mini player")
        return app
    }
}
