import XCTest

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 1, §6; D658): "Where's your music?" offers a third row, Magpie server,
/// whose form asks for the address, username and password. Without a server the form and its words are checked, and an
/// address that doesn't answer says so with today's Connect line (nothing else is sent). With a local Magpie server
/// (`dev/hub/start.sh`, `MAGPIE_IT=1` and `MAGPIE_HUB_URL` on 127.0.0.1), signing in reaches the tabs. Guard G0: local
/// only.
final class HubSignInUITests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        app.launch()
        return app
    }

    @MainActor private func openForm(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Where\u{2019}s your music?"].waitForExistence(timeout: 10))
        let hub = app.buttons["first-run-hub"]
        XCTAssertTrue(hub.exists)
        hub.tap()
        XCTAssertTrue(app.textFields["hub-address"].waitForExistence(timeout: 5))
        XCTAssertTrue(hub.isSelected)
    }

    /// No server needed: the row, its line, the form and its words; Sign in stays off until all three are filled.
    @MainActor func testMagpieServerFormAsksForAddressUsernameAndPassword() throws {
        continueAfterFailure = false
        let app = launch()
        openForm(app)
        XCTAssertTrue(app.staticTexts["Sign in once and your music is ready."].exists)
        XCTAssertTrue(app.staticTexts["Sign in to your Magpie server"].exists)
        XCTAssertTrue(app.staticTexts["Your Magpie server keeps the sign-ins for your music, so you don't enter them here."].exists)
        XCTAssertFalse(app.textFields["connect-address-0"].exists, "Navidrome's form steps aside")
        XCTAssertFalse(app.buttons["hub-sign-in"].isEnabled)
        // A public plain-http address says so before anything is sent.
        let address = app.textFields["hub-address"]
        address.tap(); address.typeText("http://music.example")
        XCTAssertTrue(app.staticTexts["This address isn't encrypted."].waitForExistence(timeout: 5))
    }

    /// An address where nothing answers: today's "Couldn't reach" line, and no password sent anywhere.
    @MainActor func testAnAddressThatDoesNotAnswerSaysSo() throws {
        continueAfterFailure = false
        let app = launch()
        openForm(app)
        let address = app.textFields["hub-address"]
        address.tap(); address.typeText("http://127.0.0.1:9")
        app.textFields["hub-username"].tap(); app.textFields["hub-username"].typeText("jordan")
        app.secureTextFields["hub-password"].tap(); app.secureTextFields["hub-password"].typeText("not-a-real-password")
        app.buttons["hub-sign-in"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) { notNow.tap() }
        let error = app.staticTexts.matching(identifier: "hub-error").firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 20))
        XCTAssertTrue(error.label.contains("Couldn't reach 127.0.0.1:9"), error.label)
    }

    /// With a local Magpie server: signing in reaches the tabs, through the server only.
    @MainActor func testSignsInAgainstStubHub() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1", let url = env["MAGPIE_HUB_URL"], let user = env["MAGPIE_HUB_USER"],
              let password = env["MAGPIE_HUB_PASSWORD"] else {
            throw XCTSkip("set MAGPIE_IT=1 with a local Magpie server (dev/hub/start.sh: MAGPIE_HUB_URL, MAGPIE_HUB_USER/PASSWORD)")
        }
        guard let host = URLComponents(string: url)?.host, ["127.0.0.1", "localhost"].contains(host) else {
            XCTFail("Refusing to run against a non-local Magpie server")
            throw XCTSkip("non-local server")
        }
        continueAfterFailure = false
        let app = launch()
        openForm(app)
        let address = app.textFields["hub-address"]
        address.tap(); address.typeText(url)
        app.textFields["hub-username"].tap(); app.textFields["hub-username"].typeText(user)
        app.secureTextFields["hub-password"].tap(); app.secureTextFields["hub-password"].typeText(password)
        app.buttons["hub-sign-in"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20), "did not reach the tabs")
    }
}
