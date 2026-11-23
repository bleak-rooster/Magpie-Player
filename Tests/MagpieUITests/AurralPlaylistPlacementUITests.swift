import XCTest

/// Round 29 C (owner, 2026-11-23, item 2; D365): Settings › Aurral › Aurral playlists. The three choices are rows with
/// their names (VoiceOver reads each, the chosen one marked selected), In Discover chosen by default, the footer follows a
/// switch, and at the largest accessibility text sizes every row still shows and can be chosen. Dev stack plus the
/// localhost stub Aurral (`dev/aurral-stub`). Guard G0: localhost only.
final class AurralPlaylistPlacementUITests: XCTestCase {
    private struct Stack {
        var url: String
        var user: String
        var password: String
        var aurral: URL
    }

    private func stack() throws -> Stack {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1" else { throw XCTSkip("set MAGPIE_IT=1 (MAGPIE_IT=1 scripts/test-app.sh) to run") }
        guard let url = env["MAGPIE_IT_URL"], let user = env["MAGPIE_IT_USER"], let password = env["MAGPIE_IT_PASSWORD"],
              let aurralText = env["MAGPIE_IT_AURRAL_URL"], let aurral = URL(string: aurralText),
              !url.isEmpty, !user.isEmpty, !password.isEmpty else {
            XCTFail("MAGPIE_IT=1 but the dev stack or the stub Aurral wasn't passed in")
            throw XCTSkip("missing dev-stack environment")
        }
        for address in [URLComponents(string: url)?.host, aurral.host()] {
            guard let host = address, ["127.0.0.1", "localhost"].contains(host) else {
                XCTFail("Refusing to run against a non-local server; the UI test only talks to the dev stack")
                throw XCTSkip("non-local server")
            }
        }
        return Stack(url: url, user: user, password: password, aurral: aurral)
    }

    /// Signs in to the dev stack and the stub Aurral, and stays on Settings › Aurral.
    @MainActor private func signIn(_ app: XCUIApplication, _ s: Stack) {
        let address = app.textFields["connect-address-0"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(s.url)
        app.textFields["connect-username"].tap()
        app.textFields["connect-username"].typeText(s.user)
        app.secureTextFields["connect-password"].tap()
        app.secureTextFields["connect-password"].typeText(s.password)
        app.buttons["connect-continue"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20), "did not reach the tabs")
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            app.tabBars.buttons["Library"].tap()
            _ = settings.waitForExistence(timeout: 5)
        }
        settings.tap()
        let row = app.buttons["settings-aurral"]
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let aurralAddress = app.textFields["aurral-address"]
        XCTAssertTrue(aurralAddress.waitForExistence(timeout: 10))
        aurralAddress.tap()
        aurralAddress.typeText(s.aurral.appending(path: "s/default").absoluteString)
        app.textFields["aurral-username"].tap()
        app.textFields["aurral-username"].typeText("magpie")
        app.secureTextFields["aurral-password"].tap()
        app.secureTextFields["aurral-password"].typeText("stub-aurral-password")
        app.buttons["aurral-sign-in"].tap()
        if notNow.waitForExistence(timeout: 4) { notNow.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["aurral-user"].waitForExistence(timeout: 20), "signed in to the stub")
    }

    @MainActor private func checkPicker(_ extra: [String]) throws {
        let s = try stack()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"] + extra
        app.launch()
        signIn(app, s)
        // Fix round 1 (design M2): each row reads as what it is about.
        let names = ["Aurral playlists in Discover", "Aurral playlists in Playlists", "Aurral playlists in Discover and Playlists"]
        let rows = names.map { app.buttons[$0].firstMatch }
        for _ in 0..<8 where !rows[2].isHittable { app.swipeUp() }
        for (name, row) in zip(names, rows) {
            XCTAssertTrue(row.waitForExistence(timeout: 10), "\(name) is a row VoiceOver reads by its name")
            XCTAssertGreaterThanOrEqual(row.frame.height, 44, "\(name): a 44 pt target")
        }
        XCTAssertTrue(rows[0].isSelected, "In Discover is chosen by default")
        let footer = app.staticTexts["Flows and Aurral playlists live in Discover."]
        XCTAssertTrue(footer.exists, "the footer says what In Discover does")
        rows[1].tap()
        let moved = app.staticTexts[
            "Flows stay in Discover. Your Aurral playlists move to Library \u{203A} Playlists, Home\u{2019}s Playlists shelf and the car\u{2019}s Playlists. They can\u{2019}t be changed there."]
        XCTAssertTrue(moved.waitForExistence(timeout: 5), "the footer follows the choice")
        XCTAssertTrue(rows[1].isSelected && !rows[0].isSelected, "the chosen row is marked (text plus a checkmark)")
        rows[0].tap()
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
    }

    @MainActor func testPlacementPickerVoiceOverAndDynamicType() throws {
        try checkPicker([])
    }

    @MainActor func testPlacementPickerAtTheLargestTextSize() throws {
        try checkPicker(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }
}
