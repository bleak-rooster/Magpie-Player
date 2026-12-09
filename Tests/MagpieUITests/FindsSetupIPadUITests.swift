import UIKit
import XCTest

/// Round 34 L1 (owner, 2026-12-09): "I am unable to set up the new music folder for Lidarr in the iPad version". The
/// whole Finds set-up on an iPad, against the local dev stack (Navidrome + Lidarr on 127.0.0.1, roots /music/library and
/// /music/samples, libraries the same paths): Settings › Lidarr › Finds › "Use a Finds folder" on › /music/samples ›
/// "Use for Finds" › the Samples library. Setting it up writes nothing to Lidarr (G5). Guard G0: localhost only.
final class FindsSetupIPadUITests: XCTestCase {
    private struct DevStack {
        var url: String, user: String, password: String, lidarr: String, lidarrKey: String
    }

    private func devStack() throws -> DevStack {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1" else { throw XCTSkip("set MAGPIE_IT=1 (MAGPIE_IT=1 scripts/test-app.sh --ipad) to run") }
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

    @MainActor private func launch(reset: Bool = true, textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", reset ? "YES" : "NO", "-MagpieUITesting", "YES",
                               "-MagpieResetLayouts", "YES", "-MagpieNetwork", "wifi"]
            + (textSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
        app.launch()
        return app
    }

    /// iOS offers to save the password after a sign-in; a prompt left up swallows the next tap.
    @MainActor private func dismissSavePassword(_ app: XCUIApplication) {
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); _ = notNow.waitForNonExistence(timeout: 2) }
        }
    }

    /// Types the dev stack's sign-in on Connect and waits for the tabs. An iPad's tabs sit in the top bar (D453), so the
    /// Library tab is found as any button.
    @MainActor private func signIn(_ app: XCUIApplication, _ s: DevStack) {
        let address = app.textFields["connect-address-0"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap(); address.typeText(s.url)
        app.textFields["connect-username"].tap(); app.textFields["connect-username"].typeText(s.user)
        app.secureTextFields["connect-password"].tap(); app.secureTextFields["connect-password"].typeText(s.password)
        app.buttons["connect-continue"].tap()
        dismissSavePassword(app)
        XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 20), "did not reach the tabs")
    }

    /// A short drag on the page (negative: content moves up), for scrolling by less than a screen.
    @MainActor private func drag(_ app: XCUIApplication, by points: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)))
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            app.buttons["Library"].firstMatch.tap()
            _ = settings.waitForExistence(timeout: 5)
        }
        settings.tap()
    }

    /// Settings › Lidarr › Connect Lidarr with the dev Lidarr (reads only). A Lidarr an earlier test left connected (the
    /// UI-test reset doesn't always sign out first) is the same dev Lidarr: kept, as BrowseFlowTests does.
    @MainActor private func connectLidarr(_ app: XCUIApplication, _ s: DevStack) {
        let connect = app.buttons["settings-connect-lidarr"]
        guard connect.waitForExistence(timeout: 5) else { return }
        connect.tap()
        let lidarrAddress = app.textFields["lidarr-address"]
        XCTAssertTrue(lidarrAddress.waitForExistence(timeout: 10))
        lidarrAddress.tap(); lidarrAddress.typeText(s.lidarr)
        app.secureTextFields["lidarr-api-key"].tap(); app.secureTextFields["lidarr-api-key"].typeText(s.lidarrKey)
        app.buttons["lidarr-connect"].tap()
        let version = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Version")).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 20), "connected to the dev Lidarr")
        // The Connect sheet's Done, never Settings' own (in landscape both are in the tree, and Settings' closed it).
        app.buttons.matching(NSPredicate(format: "label == 'Done' AND identifier != 'settings-done'")).firstMatch.tap()
    }

    /// On Settings › Lidarr: New music goes to /music/library, then Finds: on, /music/samples, Use for Finds, Samples.
    @MainActor private func setUpFinds(_ app: XCUIApplication, _ tag: String) {
        let root = app.buttons["settings-root"]
        XCTAssertTrue(root.waitForExistence(timeout: 15), "the dev Lidarr has two roots: New music goes to is a choice")
        keep(app, "\(tag)-lidarr-page")
        root.tap()
        let mainRoot = app.buttons["/music/library"]
        XCTAssertTrue(mainRoot.waitForExistence(timeout: 5))
        mainRoot.tap()

        let finds = app.buttons["settings-finds"]
        XCTAssertTrue(finds.waitForExistence(timeout: 10))
        finds.tap()
        let toggle = app.switches["finds-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "the Finds page opens")
        keep(app, "\(tag)-finds-page")
        XCTAssertTrue(toggle.isEnabled, "Use a Finds folder can be switched on")
        if toggle.value as? String != "1" { toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap() }
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)],
                                     timeout: 5) == .completed, "Use a Finds folder is on")
        let samples = app.buttons["finds-root-/music/samples"]
        XCTAssertTrue(samples.waitForExistence(timeout: 10), "the Finds folder choices show")
        keep(app, "\(tag)-finds-roots")
        XCTAssertTrue(samples.isEnabled, "/music/samples can be the Finds folder")
        samples.tap()
        let confirm = app.buttons["Use for Finds"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the confirmation shows")
        keep(app, "\(tag)-finds-confirm")
        confirm.tap()
        let samplesLibrary = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'finds-library-' AND label CONTAINS '/music/samples'")).firstMatch
        XCTAssertTrue(samplesLibrary.waitForExistence(timeout: 15), "the library choices show once the folder is confirmed")
        samplesLibrary.tap()
        let status = app.descendants(matching: .any)["finds-status"]
        let done = NSPredicate(format: "label CONTAINS 'Finds are set up' OR label CONTAINS 'start using your Finds folder'")
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: done, object: status)], timeout: 10) == .completed,
                      "set-up finished: \(status.label)")
        keep(app, "\(tag)-finds-done")
    }

    /// Signed in and Lidarr connected by typing, on this iPad.
    @MainActor func testFindsSetUpCompletesOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad test") }
        let s = try devStack()
        continueAfterFailure = false
        let app = launch()
        signIn(app, s)
        openSettings(app)
        let lidarrRow = app.buttons["settings-lidarr-account"]
        XCTAssertTrue(lidarrRow.waitForExistence(timeout: 10))
        lidarrRow.tap()
        connectLidarr(app, s)
        setUpFinds(app, "typed")
    }

    /// The same in landscape (the owner's iPad is often held sideways): the confirmation is a popover there too.
    @MainActor func testFindsSetUpCompletesInLandscapeOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad test") }
        let s = try devStack()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        signIn(app, s)
        openSettings(app)
        let lidarrRow = app.buttons["settings-lidarr-account"]
        XCTAssertTrue(lidarrRow.waitForExistence(timeout: 10))
        lidarrRow.tap()
        connectLidarr(app, s)
        setUpFinds(app, "landscape")
    }

    /// The owner's path (K1, D440): another device shared its sign-ins, Lidarr included; this iPad signs in with "Use
    /// sign-ins from your iPhone", so Lidarr arrives through the Keychain, never typed, and its set-up is this iPad's own
    /// (D439). The first launch plays the iPhone (sign in, share, connect Lidarr); the second is the new iPad: the reset
    /// stops sharing here without declining (`stopSharingHere(declining: false)`), so the shared sign-ins stay and are
    /// offered. The simulator has no iCloud account: the shared items never leave it.
    @MainActor func testFindsSetUpCompletesWithSharedSignInsOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad test") }
        let s = try devStack()
        continueAfterFailure = false
        let phone = launch()
        signIn(phone, s)
        openSettings(phone)
        let account = phone.buttons["settings-account"]
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        let share = phone.switches["settings-share-sign-ins"]
        for _ in 0..<6 where !share.isHittable { phone.swipeUp() }
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        if share.value as? String != "1" { share.switches.firstMatch.exists ? share.switches.firstMatch.tap() : share.tap() }
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: share)],
                                     timeout: 10) == .completed, "sharing on")
        phone.navigationBars.buttons.firstMatch.tap()   // › Settings
        let lidarrRow = phone.buttons["settings-lidarr-account"]
        XCTAssertTrue(lidarrRow.waitForExistence(timeout: 10))
        lidarrRow.tap()
        connectLidarr(phone, s)
        XCTAssertTrue(phone.buttons["settings-lidarr"].waitForExistence(timeout: 15), "Lidarr connected and shared")
        phone.terminate()

        let pad = launch()
        let shared = pad.buttons["connect-use-shared-sign-ins"]
        XCTAssertTrue(shared.waitForExistence(timeout: 15), "Connect offers the shared sign-ins")
        keep(pad, "shared-offer")
        shared.tap()
        dismissSavePassword(pad)
        XCTAssertTrue(pad.buttons["Library"].firstMatch.waitForExistence(timeout: 20), "signed in with the shared sign-ins")
        openSettings(pad)
        let padLidarr = pad.buttons["settings-lidarr-account"]
        XCTAssertTrue(padLidarr.waitForExistence(timeout: 10))
        keep(pad, "shared-settings")
        padLidarr.tap()
        XCTAssertFalse(pad.buttons["settings-connect-lidarr"].exists, "the shared Lidarr came along")
        setUpFinds(pad, "shared")

        // D541, D542: Lidarr's set-up is this iPad's own (D439). The Finds page names both steps and reaches them: back on
        // the Lidarr page at "Allow Magpie to change your library"; the greyed set-up button says why beside it, and its
        // row goes to the switch. Fix round 1 (M2): at the largest accessibility text size, so the switch and the set-up
        // row can't both be on screen: the switch is off screen before the row is tapped, and on screen after.
        pad.terminate()
        let big = launch(reset: false, textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        openSettings(big)
        let bigLidarr = big.buttons["settings-lidarr-account"]
        XCTAssertTrue(bigLidarr.waitForExistence(timeout: 10))
        bigLidarr.tap()
        XCTAssertTrue(big.navigationBars["Lidarr"].waitForExistence(timeout: 10), "on the Lidarr page")
        let allow = big.switches["settings-allow-changes"]
        let finds = big.buttons["settings-finds"]
        XCTAssertTrue(finds.waitForExistence(timeout: 10))
        for _ in 0..<6 where !finds.isHittable { drag(big, by: 160) }
        // The Finds row sits above the switch, and an iPad shows both at the page's top even at this size, so coming
        // back from Finds can only be checked as "at the switch" (the set-up row's check below is the one that bites).
        finds.tap()
        let goSetUp = big.buttons["finds-go-set-up"]
        for _ in 0..<6 where !goSetUp.isHittable { big.swipeUp() }
        XCTAssertTrue(goSetUp.isHittable, "the Finds page reaches the set-up steps")
        keep(big, "shared-finds-set-up-here")
        goSetUp.tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: allow)],
                                     timeout: 5) == .completed, "back on the Lidarr page, at the switch")

        let needsAllow = big.buttons["settings-provision-needs-allow"]
        let window = big.windows.firstMatch.frame
        for _ in 0..<20 where allow.isHittable || !needsAllow.isHittable {
            // Small drags: up while the switch shows, then toward the row until it shows (the switch stays off screen).
            let below = allow.isHittable || !needsAllow.exists || needsAllow.frame.minY > window.midY
            drag(big, by: below ? -160 : 120)
        }
        XCTAssertFalse(allow.isHittable, "the switch is off screen before the row is tapped")
        XCTAssertTrue(needsAllow.isHittable, "beside the greyed set-up button: why, and a way to the switch")
        keep(big, "shared-provision-needs-allow")
        needsAllow.tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: allow)],
                                     timeout: 5) == .completed, "the row goes to the switch")

        // Clean up: Sign Out Everywhere takes the shared sign-ins out of the simulator's Keychain and clears this
        // account's set-up, so the next test's reset starts from nothing (a reset only stops sharing here).
        big.navigationBars.buttons.firstMatch.tap()   // › Settings
        let padAccount = big.buttons["settings-account"]
        XCTAssertTrue(padAccount.waitForExistence(timeout: 10))
        padAccount.tap()
        let signOut = big.buttons["settings-sign-out"]
        for _ in 0..<6 where !signOut.isHittable { big.swipeUp() }
        signOut.tap()
        let everywhere = big.buttons["settings-sign-out-everywhere"].firstMatch
        XCTAssertTrue(everywhere.waitForExistence(timeout: 5))
        everywhere.tap()
        XCTAssertTrue(big.textFields["connect-address-0"].waitForExistence(timeout: 15), "signed out")
    }
}
