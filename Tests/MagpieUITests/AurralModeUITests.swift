import XCTest

/// Round 29 E2 (owner, 2026-11-23, item 1; Q2; D384, D386, D387): Aurral only from the first run against the Aurral 3
/// dev container (D375, `MAGPIE_IT=1` and `MAGPIE_AURRAL3_URL` on 127.0.0.1): the Library has no Finds row, and Songs
/// lists the library's songs (in Aurral's order) with no letter index. Screenshots are kept with the result.
/// Guard G0: the dev stack on localhost only.
final class AurralModeUITests: XCTestCase {
    @MainActor func testAurralOnlyLibraryHidesFindsAndListsSongs() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1", let url = env["MAGPIE_AURRAL3_URL"], let user = env["AURRAL3_ADMIN_USER"],
              let password = env["AURRAL3_ADMIN_PASSWORD"] else {
            throw XCTSkip("set MAGPIE_IT=1 with the Aurral 3 dev container (MAGPIE_AURRAL3_URL, AURRAL3_ADMIN_USER/PASSWORD)")
        }
        guard let host = URLComponents(string: url)?.host, ["127.0.0.1", "localhost"].contains(host) else {
            XCTFail("Refusing to run against a non-local Aurral")
            throw XCTSkip("non-local server")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        app.launch()
        XCTAssertTrue(app.buttons["first-run-aurral"].waitForExistence(timeout: 10))
        app.buttons["first-run-aurral"].tap()
        let address = app.textFields["first-run-aurral-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap(); address.typeText(url)
        app.textFields["first-run-aurral-username"].tap(); app.textFields["first-run-aurral-username"].typeText(user)
        app.secureTextFields["first-run-aurral-password"].tap(); app.secureTextFields["first-run-aurral-password"].typeText(password)
        app.buttons["first-run-aurral-continue"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20), "did not reach the tabs")
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.buttons["library-songs"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["library-finds"].exists, "no Finds in Aurral only (Q2)")
        keep(app, "aurral-only-library")
        app.buttons["library-songs"].tap()
        XCTAssertTrue(app.navigationBars["Songs"].waitForExistence(timeout: 10))
        // Fix round 1 (M3): the list has loaded (its first song row), so the bar would be there by now if it showed.
        XCTAssertTrue(app.descendants(matching: .any)["song-0"].waitForExistence(timeout: 15), "Songs lists through Aurral")
        XCTAssertFalse(app.descendants(matching: .any)["letter-index"].exists, "no letter index in Aurral only")
        XCTAssertFalse(app.staticTexts["Couldn't load this"].exists)
        keep(app, "aurral-only-songs")
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
