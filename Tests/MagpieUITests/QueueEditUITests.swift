import XCTest

/// Round 30 A (owner item 12, 2026-11-30; D400): "When you go into the Queue and proceed to edit it, the songs will
/// sometimes start to flicker with the minus icon coming in and out … When you then say Yes/tick after editing, the up
/// next songs maintain the minus button." Edit shows one delete control per removable row, steadily; Done takes every
/// one of them away, in Up Next too. Runs only with `MAGPIE_IT=1` (the dev stack; G0: localhost only).
final class QueueEditUITests: XCTestCase {
    @MainActor private func launchSignedIn() throws -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1" else { throw XCTSkip("set MAGPIE_IT=1 (MAGPIE_IT=1 scripts/test-app.sh) to run") }
        guard let url = env["MAGPIE_IT_URL"], let user = env["MAGPIE_IT_USER"], let password = env["MAGPIE_IT_PASSWORD"],
              !url.isEmpty, !user.isEmpty, !password.isEmpty else {
            XCTFail("MAGPIE_IT=1 but the dev-stack URL/credentials were not passed in")
            throw XCTSkip("missing dev-stack environment")
        }
        guard let host = URLComponents(string: url)?.host, ["127.0.0.1", "localhost"].contains(host) else {
            XCTFail("Refusing to run against a non-local server (\(url))")
            throw XCTSkip("non-local server")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        app.launch()
        let address = app.textFields["connect-address-0"]
        if address.waitForExistence(timeout: 10) {
            address.tap()
            address.typeText(url)
            let userField = app.textFields["connect-username"]
            userField.tap()
            userField.typeText(user)
            let passwordField = app.secureTextFields["connect-password"]
            passwordField.tap()
            passwordField.typeText(password)
            app.buttons["connect-continue"].tap()
        }
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists {
                notNow.tap()
                _ = notNow.waitForNonExistence(timeout: 2)
            }
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20))
        return app
    }

    /// Plays the first album's first song, puts three of its songs in Up Next (Play next) and opens the queue.
    @MainActor private func openQueueWithUpNext(_ app: XCUIApplication) {
        let library = app.tabBars.buttons["Library"]
        let albums = app.buttons["library-albums"]
        for _ in 0..<3 where !albums.exists {
            library.tap()
            _ = albums.waitForExistence(timeout: 5)
        }
        albums.tap()
        let firstAlbum = app.buttons["album-0"]
        XCTAssertTrue(firstAlbum.waitForExistence(timeout: 15))
        firstAlbum.tap()
        let firstTrack = app.buttons["track-0"]
        XCTAssertTrue(firstTrack.waitForExistence(timeout: 15))
        firstTrack.tap()
        let mini = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Now playing:")).firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        for i in 1...3 {
            let track = app.buttons["track-\(i)"]
            guard track.waitForExistence(timeout: 5) else { break }
            track.press(forDuration: 1.2)
            let playNext = app.buttons["Play next"]
            XCTAssertTrue(playNext.waitForExistence(timeout: 5), "Play next on track \(i)")
            playNext.tap()
            _ = playNext.waitForNonExistence(timeout: 5)
        }
        for _ in 0..<3 where !app.buttons["np-play-pause"].exists {
            mini.tap()
            _ = app.buttons["np-play-pause"].waitForExistence(timeout: 5)
        }
        app.otherElements["now-playing"].buttons["Queue"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 10))
    }

    /// The rows' delete controls: the red minus (`minus.circle.fill`, read as "remove") the list draws on each row while
    /// editing. A row drawn twice over shows two.
    @MainActor private func deleteControls(_ app: XCUIApplication) -> XCUIElementQuery {
        app.images.matching(identifier: "minus.circle.fill")
    }

    /// One per row that can move: its reorder handle ("Reorder <song>").
    @MainActor private func reorderHandles(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder '"))
    }

    /// Once editing has settled, each row shows one delete control (during the edit transition the list briefly holds
    /// two for a row, in build 31 and now alike, so this is read after the controls have appeared and the screenshot).
    @MainActor private func expectOneDeleteControlPerRow(_ app: XCUIApplication, _ moment: String) {
        let rows = reorderHandles(app).count, controls = deleteControls(app).count
        XCTAssertGreaterThan(rows, 0, "\(moment): rows to edit")
        XCTAssertEqual(controls, rows, "\(moment): one delete control per row (\(controls) for \(rows) rows)")
    }

    @MainActor private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testEditThenDoneLeavesNoDeleteControls() throws {
        let app = try launchSignedIn()
        openQueueWithUpNext(app)
        let edit = app.navigationBars["Queue"].buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let some = NSPredicate { _, _ in self.deleteControls(app).count > 0 }
        let shown = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: some, object: nil)], timeout: 5)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "queue-editing-tree"
        tree.lifetime = .keepAlways
        add(tree)
        XCTAssertEqual(shown, .completed, "Edit shows the delete controls")
        attachScreenshot(app, "queue-editing")
        expectOneDeleteControlPerRow(app, "editing")
        let done = app.navigationBars["Queue"].buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        let none = NSPredicate { _, _ in self.deleteControls(app).count == 0 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: none, object: nil)], timeout: 5), .completed,
                       "after Done no row keeps its delete control (\(deleteControls(app).count) left)")
        attachScreenshot(app, "queue-after-done")
        XCTAssertTrue(app.navigationBars["Queue"].buttons["Edit"].exists, "Edit is back")
    }

    @MainActor func testEditDoesNotFlicker() throws {
        let app = try launchSignedIn()
        openQueueWithUpNext(app)
        let edit = app.navigationBars["Queue"].buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let some = NSPredicate { _, _ in self.deleteControls(app).count > 0 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: some, object: nil)], timeout: 5), .completed)
        // Settled: the count the rows show once the edit transition is done.
        expectOneDeleteControlPerRow(app, "settled")
        let settled = deleteControls(app).count
        // Over the next 3 s (a song playing, its ticks arriving) the count never changes: any change ends the wait.
        var seen: [Int] = []
        let changed = NSPredicate { _, _ in
            let n = self.deleteControls(app).count
            seen.append(n)
            return n != settled
        }
        let expectation = XCTNSPredicateExpectation(predicate: changed, object: nil)
        expectation.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed,
                       "the delete controls came and went while editing: \(seen), settled at \(settled)")
        app.navigationBars["Queue"].buttons["Done"].tap()
    }
}
