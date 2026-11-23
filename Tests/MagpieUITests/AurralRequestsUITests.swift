import XCTest

/// Round 29 E4 fix round 1 (task I4; D394): Get this album in Aurral only, at an accessibility text size, against the
/// localhost stub Aurral run as Aurral 3 (`AURRAL_STUB_VERSION=3 dev/aurral-stub/start.sh`: an empty library on `/rest`,
/// Search's outside albums, the album request and its status). VoiceOver hears one "Get this album" button, at least
/// 44 pt; one tap sends one request and the page then says where the album stands. Nothing is read from MusicBrainz
/// (`-MagpieUITestNoMusicBrainz`). Guard G0: the stub on localhost only.
final class AurralRequestsUITests: XCTestCase {
    @MainActor func testGetThisAlbum_voiceOverAndDynamicType() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1", let url = env["MAGPIE_AURRAL3_STUB_URL"], let root = URL(string: url) else {
            throw XCTSkip("set MAGPIE_IT=1 with the Aurral 3 stub (MAGPIE_AURRAL3_STUB_URL, AURRAL_STUB_VERSION=3)")
        }
        guard let host = root.host(), ["127.0.0.1", "localhost"].contains(host) else {
            XCTFail("Refusing to run against a non-local Aurral")
            throw XCTSkip("non-local server")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi",
                               "-MagpieUITestNoMusicBrainz", "YES",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        XCTAssertTrue(app.buttons["first-run-aurral"].waitForExistence(timeout: 10))
        app.buttons["first-run-aurral"].tap()
        let address = app.textFields["first-run-aurral-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap(); address.typeText(url)
        app.textFields["first-run-aurral-username"].tap(); app.textFields["first-run-aurral-username"].typeText("magpie")
        app.secureTextFields["first-run-aurral-password"].tap()
        app.secureTextFields["first-run-aurral-password"].typeText("stub-aurral-password")
        app.buttons["first-run-aurral-continue"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20), "did not reach the tabs")

        // Library › Requests is Aurral's: nothing asked for yet.
        app.tabBars.buttons["Library"].tap()
        let requests = app.buttons["library-requests"]
        XCTAssertTrue(requests.waitForExistence(timeout: 10))
        requests.tap()
        XCTAssertTrue(app.descendants(matching: .any)["aurral-requests-empty"].waitForExistence(timeout: 10))

        // Search's outside album, then its page.
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText("Wide")
        // The stub's outside albums ("Wide album 1", …; "Wide album 0" is in the library), wherever Search lists them.
        let album = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'search-' AND label CONTAINS 'Wide album 1'")).firstMatch
        let albumsScope = app.segmentedControls["search-scope"].buttons["Albums"]
        if albumsScope.waitForExistence(timeout: 10) { albumsScope.tap() }
        for _ in 0..<6 where !album.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(album.exists, "no outside album from the stub")
        album.tap()
        let get = app.buttons["aurral-get-album"]
        XCTAssertTrue(get.waitForExistence(timeout: 15))
        XCTAssertEqual(get.label, "Get this album", "VoiceOver hears Get this album")
        XCTAssertEqual(app.buttons.matching(identifier: "aurral-get-album").count, 1, "one button, one action")
        XCTAssertGreaterThanOrEqual(get.frame.height, 44, "a 44 pt target")
        XCTAssertFalse(app.buttons["outside-album-try"].exists, "never Try in Aurral only")
        keep(app, "get-this-album-ax-xl")
        let before = try stubLog(root).filter { $0 == "POST /api/library/albums/request" }.count
        get.tap()
        XCTAssertTrue(app.descendants(matching: .any)["aurral-album-state"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["aurral-get-album"].exists, "asked once: the button goes")
        keep(app, "get-this-album-asked")
        let after = try stubLog(root).filter { $0 == "POST /api/library/albums/request" }.count
        XCTAssertEqual(after - before, 1, "one request for one tap")
    }

    /// The stub's request log ("METHOD /path"), read by the test runner (never by the app).
    private func stubLog(_ root: URL) throws -> [String] {
        let data = try Data(contentsOf: root.appending(path: "__stub/log"))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return object?["requests"] as? [String] ?? []
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
