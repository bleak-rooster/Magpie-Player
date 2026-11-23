import XCTest

/// Round 29 E1 (owner, 2026-11-23, Q3; D376, D379): Settings › Aurral › Your library: switching to Aurral only shows the
/// warning (Cancel keeps Navidrome), Delete and Switch (or Switch) moves the library, and switching back warns again.
/// Needs the dev stack's Navidrome and the Aurral 3 dev container (`MAGPIE_IT=1`, `MAGPIE_IT_URL`, `MAGPIE_IT_USER`,
/// `MAGPIE_IT_PASSWORD`, `MAGPIE_AURRAL3_URL`, `AURRAL3_ADMIN_USER`, `AURRAL3_ADMIN_PASSWORD`), all on 127.0.0.1.
final class LibrarySourceUITests: XCTestCase {
    @MainActor func testLibrarySourceSwitchWithWarningAndBack() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1", let url = env["MAGPIE_IT_URL"], let user = env["MAGPIE_IT_USER"],
              let password = env["MAGPIE_IT_PASSWORD"], let aurral = env["MAGPIE_AURRAL3_URL"],
              let aurralUser = env["AURRAL3_ADMIN_USER"], let aurralPassword = env["AURRAL3_ADMIN_PASSWORD"] else {
            throw XCTSkip("set MAGPIE_IT=1 with the dev stack and the Aurral 3 dev container")
        }
        for address in [url, aurral] {
            guard let host = URLComponents(string: address)?.host, ["127.0.0.1", "localhost"].contains(host) else {
                XCTFail("Refusing to run against a non-local server")
                throw XCTSkip("non-local server")
            }
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        app.launch()
        let address = app.textFields["connect-address-0"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap(); address.typeText(url)
        app.textFields["connect-username"].tap(); app.textFields["connect-username"].typeText(user)
        app.secureTextFields["connect-password"].tap(); app.secureTextFields["connect-password"].typeText(password)
        app.buttons["connect-continue"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20))
        // Settings › Aurral: sign in to Aurral 3.
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            app.tabBars.buttons["Library"].tap()
            _ = settings.waitForExistence(timeout: 5)
        }
        settings.tap()
        XCTAssertTrue(app.buttons["settings-aurral"].waitForExistence(timeout: 10))
        app.buttons["settings-aurral"].tap()
        let aurralAddress = app.textFields["aurral-address"]
        XCTAssertTrue(aurralAddress.waitForExistence(timeout: 5))
        aurralAddress.tap(); aurralAddress.typeText(aurral)
        app.textFields["aurral-username"].tap(); app.textFields["aurral-username"].typeText(aurralUser)
        app.secureTextFields["aurral-password"].tap(); app.secureTextFields["aurral-password"].typeText(aurralPassword)
        app.buttons["aurral-sign-in"].tap()
        if notNow.waitForExistence(timeout: 4) { notNow.tap() }
        let aurralOnly = app.buttons["library-source-aurralOnly"]
        XCTAssertTrue(aurralOnly.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["library-source-navidrome"].isSelected)
        // The warning, then Cancel: nothing changes.
        aurralOnly.tap()
        XCTAssertTrue(app.staticTexts["Play your library from Aurral only?"].waitForExistence(timeout: 5))
        let cancel = app.buttons["library-switch-cancel"]
        if cancel.exists { cancel.tap() } else { app.otherElements["PopoverDismissRegion"].firstMatch.tap() }   // iPhone may show no Cancel
        XCTAssertTrue(app.staticTexts["Play your library from Aurral only?"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["library-source-navidrome"].isSelected)
        // Again, and switch.
        aurralOnly.tap()
        XCTAssertTrue(app.buttons["library-switch-confirm"].waitForExistence(timeout: 5))
        app.buttons["library-switch-confirm"].firstMatch.tap()
        // The old library closes ("Finishing the switch…" in place of Home) and the new one opens: Settings again.
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20))
        openAurralSettings(app)
        XCTAssertTrue(app.buttons["library-source-aurralOnly"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["library-source-aurralOnly"].isSelected)
        XCTAssertTrue(app.staticTexts["Your library, playlists and flows play from Aurral."].exists)
        // And back, with the warning.
        app.buttons["library-source-navidrome"].tap()
        XCTAssertTrue(app.staticTexts["Play your library from Navidrome?"].waitForExistence(timeout: 5))
        app.buttons["library-switch-confirm"].firstMatch.tap()
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20))
        openAurralSettings(app)
        XCTAssertTrue(app.buttons["library-source-navidrome"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["library-source-navidrome"].isSelected)
    }

    @MainActor private func openAurralSettings(_ app: XCUIApplication) {
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            app.tabBars.buttons["Library"].tap()
            _ = settings.waitForExistence(timeout: 5)
        }
        settings.tap()
        XCTAssertTrue(app.buttons["settings-aurral"].waitForExistence(timeout: 10))
        app.buttons["settings-aurral"].tap()
    }
}
