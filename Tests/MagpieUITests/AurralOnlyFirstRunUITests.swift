import XCTest

/// Round 29 E1 (owner, 2026-11-23, Q1; D377): the first screen asks "Where's your music?". Navidrome is chosen by
/// default (its form shows, as before); Aurral shows Aurral's own form. With the Aurral 3 dev container (D375,
/// `MAGPIE_IT=1` and `MAGPIE_AURRAL3_URL` on 127.0.0.1), signing in with Aurral alone reaches the tabs, no Navidrome.
/// Guard G0: the dev stack on localhost only.
final class AurralOnlyFirstRunUITests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {   // R29X2: main-actor-isolated, as the tests that call it
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        app.launch()
        return app
    }

    /// No server needed: the two choices, each with its line, and each form in turn.
    @MainActor func testFirstRunAsksWhereYourMusicIs() throws {
        continueAfterFailure = false
        let app = launch()
        XCTAssertTrue(app.staticTexts["Where\u{2019}s your music?"].waitForExistence(timeout: 10))
        let navidrome = app.buttons["first-run-navidrome"], aurral = app.buttons["first-run-aurral"]
        XCTAssertTrue(navidrome.exists && aurral.exists)
        XCTAssertTrue(navidrome.isSelected, "Navidrome is chosen by default")
        XCTAssertTrue(app.textFields["connect-address-0"].exists && app.buttons["connect-continue"].exists)
        aurral.tap()
        XCTAssertTrue(app.textFields["first-run-aurral-address"].waitForExistence(timeout: 5))
        XCTAssertTrue(aurral.isSelected)
        XCTAssertFalse(app.textFields["connect-address-0"].exists, "Navidrome's form steps aside")
        XCTAssertTrue(app.staticTexts["Sign in to Aurral 3 or later. Navidrome isn\u{2019}t needed."].exists)
        XCTAssertFalse(app.buttons["first-run-aurral-continue"].isEnabled, "nothing to send yet")
        navidrome.tap()
        XCTAssertTrue(app.textFields["connect-address-0"].waitForExistence(timeout: 5))
    }

    /// With the Aurral 3 dev container: Aurral only from the first run, no Navidrome account.
    @MainActor func testFirstRunAurralOnly() throws {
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
        let app = launch()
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
    }
}
