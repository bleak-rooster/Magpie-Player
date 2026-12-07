import XCTest

/// Round 33 P1 (owner, 2026-12-08; R2, R3, D504–D507): "The tvOS version should immediately go to Now playing when
/// anything is selected to play" and "should allow for Play or Shuffle as separate buttons for Artists, Playlists and
/// Albums". With the remote only: focus moves to Shuffle (or Play) on its own, Select starts the music, Now Playing is
/// on screen full screen at once, and Menu goes back to the page with focus where it was. The library is
/// `TVBrowseLibrary` (BrowseUITests.swift), on 127.0.0.1 only.
final class StartPlayingUITests: XCTestCase {
    private var library: TVBrowseLibrary!

    override func setUp() async throws {
        continueAfterFailure = false
        library = try await TVBrowseLibrary.start()
    }

    override func tearDown() async throws {
        library?.stop()
    }

    /// An album page: Shuffle is its own button; Select on it opens Now Playing full screen with shuffle on.
    @MainActor
    func testAlbumShuffleOpensNowPlayingWithShuffleOn() throws {
        let (app, remote) = signedIn()
        openPlaylist(app, remote)
        goFromFirstRow(to: "Go to Album", app, remote)
        XCTAssertTrue(app.staticTexts["North"].waitForExistence(timeout: 15), "the album's page")

        let shuffle = app.buttons["tv-page-shuffle"]
        focusPageButton(shuffle, app, remote)
        XCTAssertFalse(app.buttons["tv-page-play"].hasFocus, "Play and Shuffle focus on their own")
        screenshot(app, "P1-album-shuffle-focused")
        remote.press(.select)

        assertNowPlayingFullScreen(app, shuffle: "On")
        screenshot(app, "P1-album-now-playing")
        remote.press(.menu)
        assertBackOnPage(shuffle, app, remote)
        XCTAssertTrue(app.staticTexts["North"].exists, "back on the album's page")
    }

    /// A playlist page: Play is its own button; Select opens Now Playing full screen from the first song, shuffle off.
    @MainActor
    func testPlaylistPlayOpensNowPlaying() throws {
        let (app, remote) = signedIn()
        openPlaylist(app, remote)
        let play = app.buttons["tv-page-play"]
        focusPageButton(play, app, remote)
        XCTAssertFalse(app.buttons["tv-page-shuffle"].hasFocus)
        remote.press(.select)

        assertNowPlayingFullScreen(app, shuffle: "Off")
        XCTAssertTrue(app.staticTexts["tv-now-playing"].label.hasPrefix("One"), "from the first song")
        remote.press(.menu)
        assertBackOnPage(play, app, remote)
        XCTAssertTrue(app.buttons["tv-song-s1"].exists && app.staticTexts["Weekly Flow"].exists, "back on the playlist's page")
        XCTAssertTrue(app.tabBars.buttons["Now Playing"].exists, "the Now Playing tab is the way back")
        screenshot(app, "P1-playlist-back-on-page")
    }

    /// An artist page: Shuffle and Play are their own buttons; Play gathers the releases and opens Now Playing.
    @MainActor
    func testArtistPlayAndShuffleAreSeparate() throws {
        let (app, remote) = signedIn()
        openPlaylist(app, remote)
        goFromFirstRow(to: "Go to Artist", app, remote)
        // Round 33 A1 fix round 1 (P1 review M2): the page itself, by its identifier only (a "Sam" text is on the
        // playlist's rows too).
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "tv-artist-page").firstMatch
                          .waitForExistence(timeout: 15), "the artist's page")

        let shuffle = app.buttons["tv-page-shuffle"]
        focusPageButton(shuffle, app, remote)
        XCTAssertFalse(app.buttons["tv-page-play"].hasFocus)
        screenshot(app, "P1-artist-shuffle-focused")

        let play = app.buttons["tv-page-play"]
        for _ in 0..<3 where !play.hasFocus { remote.press(.left) }
        XCTAssertTrue(play.hasFocus, "Play is to the left of Shuffle")
        remote.press(.select)

        assertNowPlayingFullScreen(app, shuffle: "Off")
        XCTAssertGreaterThanOrEqual(library.albumReads, 1, "Play read the artist's album")
        remote.press(.menu)
        assertBackOnPage(play, app, remote)
    }

    /// Queue and Lyrics (Round 33 N1) open over the full-screen Now Playing, and Menu steps back one at a time: to Now
    /// Playing, then to the page.
    @MainActor
    func testQueueAndLyricsOpenFromTheFullScreenNowPlaying() throws {
        let (app, remote) = signedIn()
        openPlaylist(app, remote)
        let play = app.buttons["tv-page-play"]
        focusPageButton(play, app, remote)
        remote.press(.select)
        assertNowPlayingFullScreen(app, shuffle: "Off")
        let cover = app.otherElements["tv-now-playing-full-screen"]
        let playPause = app.buttons["tv-now-playing-play-pause"]

        focusSideways(app.buttons["tv-now-playing-queue"], remote)
        remote.press(.select)
        XCTAssertTrue(app.buttons["tv-queue-row-s1"].waitForExistence(timeout: 10), "the queue opened")
        XCTAssertTrue(app.buttons["tv-queue-row-s2"].exists)
        remote.press(.menu)
        XCTAssertTrue(waitGone(app.buttons["tv-queue-row-s1"]), "Menu closed the queue")
        XCTAssertTrue(cover.exists && playPause.waitForExistence(timeout: 10), "back on Now Playing, still full screen")

        focusSideways(app.buttons["tv-now-playing-lyrics"], remote)
        remote.press(.select)
        let lyrics = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "tv-lyrics-")).firstMatch
        XCTAssertTrue(lyrics.waitForExistence(timeout: 10), "the lyrics opened")
        remote.press(.menu)
        XCTAssertTrue(waitGone(lyrics), "Menu closed the lyrics")
        XCTAssertTrue(cover.exists && playPause.waitForExistence(timeout: 10), "back on Now Playing, still full screen")

        remote.press(.menu)
        assertBackOnPage(play, app, remote)
    }

    // MARK: - Checks

    @MainActor
    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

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

    /// Now Playing covers the screen (the presented screen, not the tab) with shuffle in words.
    @MainActor
    private func assertNowPlayingFullScreen(_ app: XCUIApplication, shuffle: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        let cover = app.otherElements["tv-now-playing-full-screen"]
        XCTAssertTrue(cover.waitForExistence(timeout: 15), "Now Playing opened full screen at once", file: file, line: line)
        XCTAssertTrue(cover.staticTexts["tv-now-playing"].waitForExistence(timeout: 10), file: file, line: line)
        let state = cover.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "Shuffle", shuffle)).firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 10), "shuffle \(shuffle)", file: file, line: line)
        XCTAssertFalse(app.tabBars.firstMatch.isHittable, "full screen: the tab bar is behind it", file: file, line: line)
    }

    /// Menu closed Now Playing; the page is back with focus on the button that started the music.
    @MainActor
    private func assertBackOnPage(_ button: XCUIElement, _ app: XCUIApplication, _ remote: XCUIRemote,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.otherElements["tv-now-playing-full-screen"])
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "Menu closed Now Playing",
                       file: file, line: line)
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: button)
        let result = XCTWaiter().wait(for: [focused], timeout: 10)
        let now = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertEqual(result, .completed, "focus is back on \(button) (focus is on: \(now.exists ? now.debugDescription : "none"))",
                       file: file, line: line)
    }

    // MARK: - Getting there

    @MainActor
    private func openPlaylist(_ app: XCUIApplication, _ remote: XCUIRemote) {
        focusTab(app.tabBars.buttons["Playlists"], remote)
        let tile = app.buttons["tv-playlist-p1"]
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        for direction in [XCUIRemote.Button.down, .down, .left] where !tile.hasFocus { remote.press(direction) }
        XCTAssertTrue(tile.hasFocus, "the playlist tile has focus")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Weekly Flow"].waitForExistence(timeout: 15), "the playlist's page")
        XCTAssertTrue(app.buttons["tv-song-s1"].waitForExistence(timeout: 15))
    }

    /// A long-press on the page's first song, then `title` in its menu.
    @MainActor
    private func goFromFirstRow(to title: String, _ app: XCUIApplication, _ remote: XCUIRemote) {
        let row = app.buttons["tv-song-s1"]
        let rowCell = app.cells.containing(.button, identifier: "tv-song-s1").firstMatch
        let rowFocused = { row.hasFocus || (rowCell.exists && rowCell.hasFocus) }
        for _ in 0..<6 where !rowFocused() { remote.press(.down) }
        XCTAssertTrue(rowFocused(), "the first song row has focus")
        remote.press(.select, forDuration: 1.5)
        let item = app.cells.containing(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(title) in the row's menu")
        for _ in 0..<6 where !item.hasFocus { remote.press(.down) }
        XCTAssertTrue(item.hasFocus)
        remote.press(.select)
    }

    /// Up to the page's header, then sideways onto `button`, which must take focus by itself.
    @MainActor
    private func focusPageButton(_ button: XCUIElement, _ app: XCUIApplication, _ remote: XCUIRemote,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 15), file: file, line: line)
        let play = app.buttons["tv-page-play"], shuffle = app.buttons["tv-page-shuffle"]
        for _ in 0..<8 where !play.hasFocus && !shuffle.hasFocus { remote.press(.up) }
        XCTAssertTrue(play.hasFocus || shuffle.hasFocus, "the page's header has focus", file: file, line: line)
        for direction in [XCUIRemote.Button.right, .left] {
            for _ in 0..<3 where !button.hasFocus { remote.press(direction) }
        }
        XCTAssertTrue(button.hasFocus, "\(button) has focus on its own", file: file, line: line)
    }

    /// Launches signed out, signs in to the fake by typing, and waits for Home.
    @MainActor
    private func signedIn() -> (XCUIApplication, XCUIRemote) {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest"]
        app.launch()
        let remote = XCUIRemote.shared
        focus(app.buttons["tv-welcome-sign-in"], remote)
        remote.press(.select)
        type(library.url, into: app.textFields["tv-sign-in-address"], app, remote)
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
        let bar = { XCUIApplication().tabBars.buttons.allElementsBoundByIndex.contains(where: \.hasFocus) }
        for _ in 0..<8 where !tab.hasFocus && !bar() { remote.press(.up) }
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

    /// A screenshot kept with the test's results (`xcresulttool export attachments` takes it out for a report).
    @MainActor
    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
