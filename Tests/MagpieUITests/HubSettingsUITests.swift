import XCTest

/// Round 43 I3 (owner, 2026-12-18; plan §5 I3, §6; D668–D674): Settings in Magpie server mode. Needs a local Magpie server
/// (`dev/hub/start.sh`, `MAGPIE_IT=1`, `MAGPIE_HUB_URL` on 127.0.0.1, `MAGPIE_HUB_USER` / `MAGPIE_HUB_PASSWORD`); skipped
/// without one. Guard G0: local only.
final class HubSettingsUITests: XCTestCase {
    @MainActor private func signedInApp() throws -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1", let url = env["MAGPIE_HUB_URL"], let user = env["MAGPIE_HUB_USER"],
              let password = env["MAGPIE_HUB_PASSWORD"] else {
            throw XCTSkip("set MAGPIE_IT=1 with a local Magpie server (dev/hub/start.sh)")
        }
        guard let host = URLComponents(string: url)?.host, ["127.0.0.1", "localhost"].contains(host) else {
            XCTFail("Refusing to run against a non-local Magpie server")
            throw XCTSkip("non-local server")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        app.launch()
        XCTAssertTrue(app.buttons["first-run-hub"].waitForExistence(timeout: 10))
        app.buttons["first-run-hub"].tap()
        let address = app.textFields["hub-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap(); address.typeText(url)
        app.textFields["hub-username"].tap(); app.textFields["hub-username"].typeText(user)
        app.secureTextFields["hub-password"].tap(); app.secureTextFields["hub-password"].typeText(password)
        app.buttons["hub-sign-in"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20), "did not reach the tabs")
        return app
    }

    /// Settings › Magpie server: the row first, who is signed in, and Sign out asking first, then back at the sign-in.
    @MainActor func testSignOutOfMagpieServer() throws {
        continueAfterFailure = false
        let app = try signedInApp()
        app.tabBars.buttons["Library"].tap()
        let settings = app.buttons["open-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings isn't reachable from Library")
        settings.tap()
        let row = app.buttons["settings-magpie-server"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Magpie server is the first row")
        row.tap()
        XCTAssertTrue(app.staticTexts["hub-signed-in-as"].waitForExistence(timeout: 5))
        app.buttons["settings-hub-sign-out"].tap()
        XCTAssertTrue(app.buttons["settings-hub-sign-out-confirm"].waitForExistence(timeout: 5), "sign-out asks first")
        app.buttons["settings-hub-sign-out-confirm"].tap()
        XCTAssertTrue(app.buttons["first-run-hub"].waitForExistence(timeout: 15), "back at Where's your music?")
    }
}
