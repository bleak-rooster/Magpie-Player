import XCTest

/// Round 37 A (owner, 2026-12-13): "Aurral playlists/flows should be able to be deleted with the swipe options" (D574–
/// D577). On the iPhone and the 11-inch iPad: the user's own flow "Discover Weekly" (the localhost stub Aurral's, its
/// playlist made here on the dev Navidrome and deleted afterwards) is on Home's Your flows and in Library › Discover; a
/// swipe offers Delete flow, the confirmation names it, and once confirmed it is gone from Discover and from Home.
/// The stub runs the delete (`DELETE /api/playlists/flows/flow-dw`) and is reset before and after. Guard G0: the dev
/// stack and the stub on localhost only; no sleeps (waits with deadlines).
final class R37ASwipeDeleteUITests: XCTestCase {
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

    /// One Subsonic call to the dev Navidrome as the test user; the answer's `subsonic-response`.
    private func call(_ s: Stack, _ method: String, _ extra: [URLQueryItem]) -> [String: Any]? {
        var c = URLComponents(string: s.url.hasSuffix("/") ? s.url + "rest/\(method)" : s.url + "/rest/\(method)")!
        let hex = s.password.utf8.map { String(format: "%02x", $0) }.joined()
        c.queryItems = [URLQueryItem(name: "u", value: s.user), URLQueryItem(name: "p", value: "enc:" + hex),
                        URLQueryItem(name: "v", value: "1.16.1"), URLQueryItem(name: "c", value: "magpie-uitest"),
                        URLQueryItem(name: "f", value: "json")] + extra
        return send(URLRequest(url: c.url!)).flatMap { $0["subsonic-response"] as? [String: Any] }
    }

    private func send(_ request: URLRequest) -> [String: Any]? {
        let done = expectation(description: request.url?.path ?? "request")
        var body: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in body = data; done.fulfill() }.resume()
        wait(for: [done], timeout: 15)
        return body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// The stub's control route (never sent by the app, a read for the audit): the flows deleted come back.
    private func resetStub(_ s: Stack) {
        _ = send(URLRequest(url: s.aurral.appending(path: "__stub/restore-flows")))
    }

    @MainActor private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[name]
        return inBar.exists ? inBar : app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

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
        XCTAssertTrue(tab(app, "Library").waitForExistence(timeout: 20), "did not reach the tabs")
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            tab(app, "Library").tap()
            _ = settings.waitForExistence(timeout: 5)
        }
        settings.tap()
        let row = app.buttons["settings-aurral"]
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
        let done = app.buttons["settings-done"]
        for _ in 0..<3 where !done.isHittable { app.navigationBars.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    /// Home's tiles and Discover's rows named "Discover Weekly".
    @MainActor private func flowOnScreen(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Discover Weekly"))
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testSwipeDeletesAFlowFromDiscoverAndHome() throws {
        let s = try stack()
        continueAfterFailure = false
        resetStub(s)
        addTeardownBlock { [s] in self.resetStub(s) }
        // The flow's playlist on the dev Navidrome, named as Aurral names it, empty as Aurral first publishes it (the dev
        // library's own songs would prove it the owner's own, D182, and keep it out of Discover).
        let made = call(s, "createPlaylist", [URLQueryItem(name: "name", value: "Discover Weekly")])
        let playlistId = try XCTUnwrap((made?["playlist"] as? [String: Any])?["id"] as? String, "made the playlist")
        addTeardownBlock { [s] in _ = self.call(s, "deletePlaylist", [URLQueryItem(name: "id", value: playlistId)]) }

        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi",
                               "-MagpieResetLayouts", "YES"]
        app.launch()
        signIn(app, s)

        // Home's Your flows lists it.
        tab(app, "Home").tap()
        let onHome = flowOnScreen(app).firstMatch
        // Your flows sits near the top: wait there first, then look a little lower.
        if !onHome.waitForExistence(timeout: 25) {
            for _ in 0..<2 where !onHome.waitForExistence(timeout: 5) { app.swipeUp(velocity: .slow) }
        }
        shot(app, "home-before")
        XCTAssertTrue(onHome.exists, "Discover Weekly is on Home first")

        // Library › Discover: swipe the row, Delete flow, confirm.
        tab(app, "Library").tap()
        let discover = app.buttons["library-discover"]
        for _ in 0..<4 where !discover.isHittable { app.swipeUp() }
        XCTAssertTrue(discover.waitForExistence(timeout: 15), "Library › Discover")
        discover.tap()
        let row = app.descendants(matching: .any)["discover-row-\(playlistId)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the flow's row in Library › Discover")
        row.swipeLeft()
        let delete = app.buttons["Delete flow"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the swipe offers Delete flow")
        shot(app, "discover-swipe")
        delete.tap()
        // The stub's flow is a recipe flow (Your flows' row): round 16's confirmation, the same one send (D574); any other
        // of the user's own flows and playlists gets D212's ("Delete “…”?", `discover-delete-confirm`).
        let d212 = app.buttons["discover-delete-confirm"].firstMatch
        let recipe = app.sheets.buttons["Delete flow"].firstMatch
        let asked = NSPredicate { _, _ in d212.exists || recipe.exists }
        expectation(for: asked, evaluatedWith: NSObject())
        waitForExpectations(timeout: 5)
        shot(app, "discover-confirm")
        (d212.exists ? d212 : recipe).tap()

        // Gone from Discover at once, and from Home.
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "gone from Library › Discover")
        shot(app, "discover-after")
        tab(app, "Home").tap()
        let gone = NSPredicate(format: "count == 0")
        expectation(for: gone, evaluatedWith: flowOnScreen(app))
        waitForExpectations(timeout: 20)
        for _ in 0..<3 { app.swipeUp(velocity: .slow); XCTAssertEqual(flowOnScreen(app).count, 0, "nowhere on Home") }
        shot(app, "home-after")    }
}
