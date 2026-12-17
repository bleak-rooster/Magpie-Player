import XCTest

/// Round 40 A3 (owner, 2026-12-15; D595–D599), the Release (TestFlight-equivalent) check of live trending playlists
/// against the dev stack and the localhost stub Aurral 2.13 (guard G0). `makeLive`: on Trending, pick Worldwide, Make a
/// live playlist (its sheet first), then the chart says Live with how it follows the chart, "Your live charts" lists it,
/// and Make a live playlist and Create flow… are gone. `migrationSheetOnce`: a chart playlist made before live charts
/// is offered once ("Keep your chart playlists up to date?"); "Not now" sends nothing and never asks again.
final class TrendingLiveUITests: XCTestCase {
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

    /// The stub's own control routes (never the app's): reset, seed an old chart flow, read what it holds and was asked.
    private func control(_ root: URL, _ path: String, method: String = "GET", body: [String: String]? = nil) -> [String: Any] {
        var request = URLRequest(url: root.appending(path: path))
        // G1 allowlist: stub control (the localhost stub's own control route, checked local by stack(); never the app's)
        request.httpMethod = method
        if let body {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        var answer: [String: Any] = [:]
        let done = expectation(description: "stub \(path)")
        URLSession.shared.dataTask(with: request) { data, _, _ in
            answer = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 10)
        return answer
    }

    private func sharedCounts(_ root: URL) -> [String: Int] {
        let list = control(root, "__stub/shared")["playlists"] as? [[String: Any]] ?? []
        return Dictionary(list.compactMap { p in (p["name"] as? String).map { ($0, p["trackCount"] as? Int ?? -1) } },
                          uniquingKeysWith: { a, _ in a })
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
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20), "did not reach the tabs")
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            app.tabBars.buttons["Library"].tap()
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
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to Settings
        let done = app.buttons["settings-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    @MainActor private func openTrending(_ app: XCUIApplication) {
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        library.tap()
        let row = app.buttons["library-trending"]
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Library › Trending")
        row.tap()
        XCTAssertTrue(app.buttons["trending-chart-picker"].waitForExistence(timeout: 20), "Trending's chart button")
    }

    @MainActor private func element(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20) -> XCUIElement {
        let e = app.descendants(matching: .any)[id]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !(e.exists && e.isHittable) {
            if e.exists { app.swipeUp() } else { _ = e.waitForExistence(timeout: 1) }
        }
        return e
    }

    @MainActor func testMakeLive() throws {
        let s = try stack()
        continueAfterFailure = false
        _ = control(s.aurral, "__stub/reset", method: "POST")
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi",
                               "-MagpieResetLayouts", "YES"]
        app.launch()
        signIn(app, s)
        openTrending(app)
        app.buttons["trending-chart-picker"].tap()
        let worldwide = app.buttons["chart-option-worldwide"]
        XCTAssertTrue(worldwide.waitForExistence(timeout: 10))
        worldwide.tap()
        XCTAssertTrue(app.descendants(matching: .any)["trending-song-0"].waitForExistence(timeout: 20))

        // Make a live playlist: its sheet says what it does first; one tap makes one playlist.
        let make = element(app, "live-chart-make")
        XCTAssertTrue(make.exists, "Make a live playlist")
        XCTAssertTrue(make.isHittable && make.frame.height >= 44, "a 44 pt target")
        make.tap()
        XCTAssertTrue(app.descendants(matching: .any)["live-chart-make-note-sheet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Songs you add or remove by hand follow the chart again."].exists)
        app.buttons["live-chart-make-confirm"].tap()

        // Live, with its words: text and a symbol, and the whole chart on the server.
        let badge = element(app, "live-chart-badge")
        XCTAssertTrue(badge.waitForExistence(timeout: 30), "the chart says Live")
        XCTAssertEqual(badge.label, "Live chart", "VoiceOver hears it as a live chart")
        XCTAssertTrue(app.staticTexts["Follows the chart every day while Magpie is open"].waitForExistence(timeout: 10))
        let counts = sharedCounts(s.aurral)
        XCTAssertGreaterThan(counts["Top Worldwide"] ?? 0, 10, "the whole chart, not a top 10: \(counts)")
        XCTAssertFalse(app.buttons["live-chart-make"].exists, "no second Make a live playlist")
        XCTAssertFalse(app.buttons["chart-flow-create-open"].exists, "Create flow… is gone for a live chart")
        XCTAssertFalse(app.descendants(matching: .any)["chart-flow-count-label"].exists, "no Songs: N on a live chart")
        let update = element(app, "live-chart-update")
        XCTAssertTrue(update.exists && update.frame.height >= 44, "Update now, a 44 pt target")
        XCTAssertTrue(app.descendants(matching: .any)["live-chart-delete"].exists, "Delete")

        // "Your live charts" lists it, on Trending's top.
        XCTAssertTrue(app.descendants(matching: .any)["live-charts-title"].waitForExistence(timeout: 20))
        XCTAssertEqual(counts.filter { $0.key == "Top Worldwide" }.count, 1, "one playlist for the chart")

        // Never the services' names on Trending.
        let labels = (app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex).map(\.label)
        for name in ["Aurral", "Lidarr", "Navidrome", "Deezer", "Soulseek"] {
            XCTAssertTrue(labels.allSatisfy { !$0.localizedCaseInsensitiveContains(name) }, "\(name) in \(labels)")
        }
    }

    @MainActor func testMigrationSheetOnce() throws {
        let s = try stack()
        continueAfterFailure = false
        _ = control(s.aurral, "__stub/reset", method: "POST")
        _ = control(s.aurral, "__stub/seed-chart-flow", method: "POST", body: ["name": "Top Worldwide"])
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi",
                               "-MagpieResetLayouts", "YES"]
        app.launch()
        signIn(app, s)
        openTrending(app)

        // The first visit finds the old chart playlist and asks.
        let title = app.descendants(matching: .any)["live-migration-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "Keep your chart playlists up to date?")
        XCTAssertEqual(title.label, "Keep your chart playlists up to date?")
        XCTAssertTrue(app.staticTexts["Top Worldwide"].exists, "it lists the playlist")
        let accept = app.buttons["live-migration-accept"], notNow = app.buttons["live-migration-not-now"]
        XCTAssertTrue(accept.exists && notNow.exists)
        XCTAssertTrue(accept.frame.height >= 44 && notNow.frame.height >= 44, "44 pt targets")
        notNow.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10), "Not now closes it")
        let log = (control(s.aurral, "__stub/log")["requests"] as? [String]) ?? []
        XCTAssertFalse(log.contains { $0.hasPrefix("DELETE") || $0.hasPrefix("PUT") || $0.contains("shared-playlists") && $0.hasPrefix("POST") },
                       "Not now sends nothing: \(log)")

        // Never asked again: not on this visit, not after a relaunch.
        app.terminate()
        let again = XCUIApplication()
        again.launchArguments = ["-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        again.launch()
        openTrending(again)
        XCTAssertTrue(again.descendants(matching: .any)["trending-song-0"].waitForExistence(timeout: 20))
        XCTAssertFalse(again.descendants(matching: .any)["live-migration-title"].waitForExistence(timeout: 6), "asked once")
        XCTAssertEqual(sharedCounts(s.aurral)["Top Worldwide"], 3, "the old playlist is as it was")
    }
}
