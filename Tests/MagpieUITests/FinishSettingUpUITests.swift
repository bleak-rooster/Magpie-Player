import UIKit
import XCTest

/// Round 36 F1 (owner, 2026-12-12: "Ensure that everything can be completed easily from the review settings option and
/// that it updates accordingly"). Home's "Finish setting up" › Review opens the checklist, and every step is done there,
/// against the local dev stack (Navidrome + Lidarr on 127.0.0.1, roots /music/library and /music/samples, libraries the
/// same paths): Allow changes, Set Up Magpie in Lidarr (only while the dev Lidarr lacks some of Magpie's profiles or
/// tags; otherwise it is found, by reads, D561), New music goes to, and the optional Finds folder and library on the Finds
/// page. Each row turns Done; "All set" and Done close Settings; Home's card has gone, without a relaunch. iPad and iPhone.
/// Guard G0: localhost only. Review L3: it writes only to the dev Lidarr, through the gate, and only what's missing there:
/// on a fresh dev Lidarr (after `dev/reset.sh`, then `dev/bootstrap.sh`; bootstrap alone keeps what is there) that is
/// Magpie's four profiles and two tags; once they exist, nothing.
final class FinishSettingUpUITests: XCTestCase {
    private struct DevStack {
        var url: String, user: String, password: String, lidarr: String, lidarrKey: String
    }

    private func devStack() throws -> DevStack {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1" else { throw XCTSkip("set MAGPIE_IT=1 (MAGPIE_IT=1 scripts/test-app.sh) to run") }
        guard let url = env["MAGPIE_IT_URL"], let user = env["MAGPIE_IT_USER"], let password = env["MAGPIE_IT_PASSWORD"],
              let lidarr = env["MAGPIE_IT_LIDARR_URL"], let key = env["MAGPIE_IT_LIDARR_KEY"],
              !url.isEmpty, !user.isEmpty, !password.isEmpty, !lidarr.isEmpty, !key.isEmpty else {
            XCTFail("MAGPIE_IT=1 but the dev stack or its Lidarr wasn't passed in")
            throw XCTSkip("missing dev-stack environment")
        }
        for address in [url, lidarr] {
            guard let host = URLComponents(string: address)?.host, ["127.0.0.1", "localhost"].contains(host) else {
                XCTFail("Refusing a non-local server; this test only talks to the dev stack")
                throw XCTSkip("non-local server")
            }
        }
        return DevStack(url: url, user: user, password: password, lidarr: lidarr, lidarrKey: key)
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor private func wait(_ element: XCUIElement, _ format: String, timeout: TimeInterval = 10) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)],
                       timeout: timeout) == .completed
    }

    /// The tab or top-bar button of that name (an iPad's tabs sit in the top bar, D453).
    @MainActor private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    @MainActor private func signIn(_ app: XCUIApplication, _ s: DevStack) {
        let address = app.textFields["connect-address-0"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap(); address.typeText(s.url)
        app.textFields["connect-username"].tap(); app.textFields["connect-username"].typeText(s.user)
        app.secureTextFields["connect-password"].tap(); app.secureTextFields["connect-password"].typeText(s.password)
        app.buttons["connect-continue"].tap()
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
        XCTAssertTrue(tab(app, "Library").waitForExistence(timeout: 20), "did not reach the tabs")
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            tab(app, "Library").tap()
            _ = settings.waitForExistence(timeout: 5)
        }
        settings.tap()
    }

    /// The Connect sheet's own Done, never Settings' (both can be in the tree).
    @MainActor private func closeConnectSheet(_ app: XCUIApplication) {
        app.buttons.matching(NSPredicate(format: "label == 'Done' AND identifier != 'settings-done'")).firstMatch.tap()
    }

    /// Settings › Lidarr, with the dev Lidarr connected afresh: a Lidarr an earlier test left is disconnected first, so this
    /// one starts as a newly connected Lidarr does (Allow changes off, nothing set up here: security M3, D439).
    @MainActor private func connectLidarrAfresh(_ app: XCUIApplication, _ s: DevStack) {
        let row = app.buttons["settings-lidarr-account"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let existing = app.buttons["settings-lidarr"]
        if existing.waitForExistence(timeout: 3) {
            existing.tap()
            let disconnect = app.buttons["Disconnect Lidarr"]
            for _ in 0..<6 where !disconnect.isHittable { app.swipeUp() }
            disconnect.tap()
            closeConnectSheet(app)
        }
        let connect = app.buttons["settings-connect-lidarr"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        connect.tap()
        let lidarrAddress = app.textFields["lidarr-address"]
        XCTAssertTrue(lidarrAddress.waitForExistence(timeout: 10))
        lidarrAddress.tap(); lidarrAddress.typeText(s.lidarr)
        app.secureTextFields["lidarr-api-key"].tap(); app.secureTextFields["lidarr-api-key"].typeText(s.lidarrKey)
        app.buttons["lidarr-connect"].tap()
        let version = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Version")).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 20), "connected to the dev Lidarr")
        closeConnectSheet(app)
    }

    /// A step row's state word (its accessibility value): Done, To do or Didn't work.
    @MainActor private func step(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)["setup-step-\(name)"].firstMatch
    }

    @MainActor private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
    }

    @MainActor private func reviewCompletesEveryStep(tag: String) throws {
        let s = try devStack()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieResetLayouts", "YES",
                               "-MagpieNetwork", "wifi"]
        app.launch()
        signIn(app, s)
        openSettings(app)
        connectLidarrAfresh(app, s)
        // Settings is still up on its Lidarr page: back to its list, whose Done closes it.
        let back = app.navigationBars["Lidarr"].buttons["Settings"]
        if back.waitForExistence(timeout: 5) { back.tap() }
        let settingsDone = app.buttons["settings-done"].firstMatch
        XCTAssertTrue(settingsDone.waitForExistence(timeout: 5), "Settings' list")
        settingsDone.tap()
        XCTAssertTrue(settingsDone.waitForNonExistence(timeout: 5), "Settings closed")

        // Home: the card, and Review.
        tab(app, "Home").tap()
        let card = app.buttons["finish-setting-up"]
        XCTAssertTrue(card.waitForExistence(timeout: 15), "Home shows Finish setting up")
        keep(app, "\(tag)-1-home-card")
        card.tap()
        let intro = app.staticTexts["setup-intro"]
        XCTAssertTrue(intro.waitForExistence(timeout: 10), "Review opens the checklist")
        XCTAssertTrue(app.navigationBars["Finish setting up"].exists)
        XCTAssertEqual(step(app, "root").value as? String, "To do", "the dev Lidarr has two roots: a choice")
        keep(app, "\(tag)-2-checklist")

        // 1. Allow changes, in place.
        let allow = app.switches["setup-allow-changes"]
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        XCTAssertEqual(allow.value as? String, "0")
        allow.switches.firstMatch.exists ? allow.switches.firstMatch.tap() : allow.tap()
        XCTAssertTrue(wait(allow, "value == '1'"), "Allow changes is on")

        // 2. Set up Magpie in Lidarr: found by reads when the dev Lidarr has everything, else made here (its tags).
        let setUp = step(app, "setup")
        scrollTo(app, setUp)
        if setUp.value as? String != "Done" {
            let run = app.buttons["setup-run-setup"]
            XCTAssertTrue(run.waitForExistence(timeout: 5))
            XCTAssertTrue(wait(run, "enabled == true"), "Set Up is enabled once changes are allowed")
            run.tap()
        }
        XCTAssertTrue(wait(setUp, "value == 'Done'", timeout: 20), "set up: \(setUp.label)")
        keep(app, "\(tag)-3-changes-and-set-up")

        // 3. New music goes to, in place (the same control as the Lidarr page's).
        let root = app.buttons["setup-root"]
        scrollTo(app, root)
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        root.tap()
        let library = app.buttons.matching(NSPredicate(format: "label == '/music/library'")).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 5), "the picker's choices")
        keep(app, "\(tag)-3b-root-choices")
        library.tap()
        keep(app, "\(tag)-3c-root-chosen")
        XCTAssertTrue(wait(step(app, "root"), "value == 'Done'"), "new music goes to /music/library")
        XCTAssertTrue(app.descendants(matching: .any)["setup-all-set"].waitForExistence(timeout: 5),
                      "nothing left with Finds off: All set")
        keep(app, "\(tag)-4-all-set-finds-off")

        // 4. Optional: the Finds folder, on the Finds page opened from the checklist. Its steps join the list.
        let findsLink = app.buttons["setup-finds-optional"]
        scrollTo(app, findsLink)
        findsLink.tap()
        let toggle = app.switches["finds-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "the Finds page opens")
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertTrue(wait(toggle, "value == '1'"), "Use a Finds folder is on")
        let samples = app.buttons["finds-root-/music/samples"]
        XCTAssertTrue(samples.waitForExistence(timeout: 10))
        samples.tap()
        let confirm = app.buttons["Use for Finds"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let samplesLibrary = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'finds-library-' AND label CONTAINS '/music/samples'")).firstMatch
        XCTAssertTrue(samplesLibrary.waitForExistence(timeout: 15), "the libraries show once the folder is confirmed")
        samplesLibrary.tap()
        let status = app.descendants(matching: .any)["finds-status"]
        XCTAssertTrue(wait(status, "label CONTAINS 'Finds are set up'"), "Finds set up: \(status.label)")
        app.navigationBars.buttons.firstMatch.tap()   // back to the checklist

        // Every step Done, All set, and Done closes Settings.
        XCTAssertTrue(wait(step(app, "finds-folder"), "value == 'Done'"), "the Finds folder step is done")
        XCTAssertTrue(wait(step(app, "finds-library"), "value == 'Done'"), "the Finds library step is done")
        let allSet = app.descendants(matching: .any)["setup-all-set"]
        XCTAssertTrue(allSet.waitForExistence(timeout: 5), "All set")
        app.swipeDown()   // the top of the page, where All set is
        keep(app, "\(tag)-5-all-set")
        let done = app.buttons["setup-done"]
        scrollTo(app, done)
        done.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "Home's card has gone, without a relaunch")
        keep(app, "\(tag)-6-home-no-card")
    }

    @MainActor func testReviewCompletesEveryStepOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad test") }
        try reviewCompletesEveryStep(tag: "ipad")
    }

    @MainActor func testReviewCompletesEveryStepOnIPhone() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("an iPhone test") }
        try reviewCompletesEveryStep(tag: "iphone")
    }
}
