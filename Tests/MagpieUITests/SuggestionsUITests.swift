import XCTest

/// Round 41 A3 (owner, 2026-12-16; D608–D612): suggested songs under a playlist, on the dev stack with the localhost stub
/// AudioMuse-AI (`dev/audiomuse-stub`, started by `MAGPIE_IT=1 scripts/test-app.sh`). The test runner prepares what the
/// app then finds: a playlist of three library songs on the dev Navidrome (deleted afterwards) and the library's own song
/// ids for the stub to answer with. Guard G0: the dev stack and the stub on localhost only.
final class SuggestionsUITests: XCTestCase {
    private struct Stack {
        var url: String
        var user: String
        var password: String
        var muse: URL
    }

    private func stack() throws -> Stack {
        let env = ProcessInfo.processInfo.environment
        guard env["MAGPIE_IT"] == "1" else { throw XCTSkip("set MAGPIE_IT=1 (MAGPIE_IT=1 scripts/test-app.sh) to run") }
        guard let url = env["MAGPIE_IT_URL"], let user = env["MAGPIE_IT_USER"], let password = env["MAGPIE_IT_PASSWORD"],
              let museText = env["MAGPIE_AUDIOMUSE_STUB_URL"], let muse = URL(string: museText),
              !url.isEmpty, !user.isEmpty, !password.isEmpty else {
            XCTFail("MAGPIE_IT=1 but the dev stack or the stub AudioMuse-AI wasn't passed in")
            throw XCTSkip("missing dev-stack environment")
        }
        for address in [URLComponents(string: url)?.host, muse.host()] {
            guard let host = address, ["127.0.0.1", "localhost"].contains(host) else {
                XCTFail("Refusing to run against a non-local server; the UI test only talks to the dev stack")
                throw XCTSkip("non-local server")
            }
        }
        return Stack(url: url, user: user, password: password, muse: muse)
    }

    // MARK: - The runner's own reads and writes (dev stack and stub only)

    private func subsonic(_ s: Stack, _ method: String, _ extra: [URLQueryItem]) -> [String: Any]? {
        var c = URLComponents(string: s.url.hasSuffix("/") ? s.url + "rest/\(method)" : s.url + "/rest/\(method)")!
        let hex = s.password.utf8.map { String(format: "%02x", $0) }.joined()
        c.queryItems = [URLQueryItem(name: "u", value: s.user), URLQueryItem(name: "p", value: "enc:" + hex),
                        URLQueryItem(name: "v", value: "1.16.1"), URLQueryItem(name: "c", value: "magpie-uitest"),
                        URLQueryItem(name: "f", value: "json")] + extra
        let done = expectation(description: method)
        var body: Data?
        URLSession.shared.dataTask(with: c.url!) { data, _, _ in body = data; done.fulfill() }.resume()
        wait(for: [done], timeout: 20)
        guard let body, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return json["subsonic-response"] as? [String: Any]
    }

    private func libraryIds(_ s: Stack) -> [String] {
        let all = subsonic(s, "search3", [.init(name: "query", value: ""), .init(name: "songCount", value: "500"),
                                          .init(name: "artistCount", value: "0"), .init(name: "albumCount", value: "0")])
        let songs = (all?["searchResult3"] as? [String: Any])?["song"] as? [[String: Any]] ?? []
        return songs.compactMap { $0["id"] as? String }
    }

    private func playlistSongCount(_ s: Stack, name: String) -> Int? {
        let lists = (subsonic(s, "getPlaylists", [])?["playlists"] as? [String: Any])?["playlist"] as? [[String: Any]] ?? []
        return lists.first { $0["name"] as? String == name }?["songCount"] as? Int
    }

    private func deletePlaylists(named name: String, _ s: Stack) {
        let lists = (subsonic(s, "getPlaylists", [])?["playlists"] as? [String: Any])?["playlist"] as? [[String: Any]] ?? []
        for list in lists where list["name"] as? String == name {
            if let id = list["id"] as? String { _ = subsonic(s, "deletePlaylist", [.init(name: "id", value: id)]) }
        }
    }

    private func teach(_ muse: URL, ids: [String]) {
        var c = URLComponents(url: muse.appending(path: "__stub/songs"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "ids", value: ids.joined(separator: ","))]
        let done = expectation(description: "teach")
        URLSession.shared.dataTask(with: c.url!) { _, _, _ in done.fulfill() }.resume()
        wait(for: [done], timeout: 10)
    }

    // MARK: - The app

    @MainActor private func signInAndConnect(_ app: XCUIApplication, _ s: Stack) {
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
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 20), "did not reach the tabs")
        let settings = app.buttons["open-settings"]
        for _ in 0..<3 where !settings.exists {
            app.tabBars.buttons["Library"].tap()
            _ = settings.waitForExistence(timeout: 5)
        }
        settings.tap()
        let row = app.buttons["settings-audiomuse"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let museAddress = app.textFields["audiomuse-address"]
        XCTAssertTrue(museAddress.waitForExistence(timeout: 10))
        museAddress.tap(); museAddress.typeText(s.muse.absoluteString)
        app.textFields["audiomuse-username"].tap(); app.textFields["audiomuse-username"].typeText("jordan")
        app.secureTextFields["audiomuse-password"].tap(); app.secureTextFields["audiomuse-password"].typeText("stub-muse-password")
        app.buttons["audiomuse-connect"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["audiomuse-state"].waitForExistence(timeout: 30), "connected to the stub")
        // The length is in the page now, with the connection.
        XCTAssertTrue(app.descendants(matching: .any)["smart-playlist-length"].waitForExistence(timeout: 5), "the smart playlist length")
        app.navigationBars.buttons.element(boundBy: 0).tap()   // back to Settings
        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 5) { done.tap() }
    }

    @MainActor private func openPlaylist(_ app: XCUIApplication, named name: String) {
        app.tabBars.buttons["Library"].tap()
        let playlists = app.buttons["library-playlists"]
        XCTAssertTrue(playlists.waitForExistence(timeout: 10))
        playlists.tap()
        let title = app.staticTexts[name].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "the playlist is listed")
        title.tap()
    }

    @MainActor private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 where !element.exists || !element.isHittable { app.swipeUp() }
    }

    @MainActor private func firstRowLabel(_ app: XCUIApplication) -> String {
        app.buttons["suggest-row-0"].label
    }

    /// New songs makes at least three new sets, the fourth press is back at the first, and + asks before adding.
    @MainActor func testRefreshCyclesAndAddAsks() throws {
        let s = try stack()
        continueAfterFailure = false
        let name = "A3 UI \(UUID().uuidString.prefix(8))"
        addTeardownBlock { [s] in self.deletePlaylists(named: name, s) }
        let ids = libraryIds(s)
        XCTAssertGreaterThanOrEqual(ids.count, 40, "the dev library has the fixture songs")
        let seeds = Array(ids.prefix(3))
        _ = subsonic(s, "createPlaylist", [.init(name: "name", value: name)] + seeds.map { .init(name: "songId", value: $0) })
        XCTAssertEqual(playlistSongCount(s, name: name), 3)
        teach(s.muse, ids: ids)

        let app = XCUIApplication()
        app.launchArguments = ["-MagpieResetState", "YES", "-MagpieUITesting", "YES", "-MagpieNetwork", "wifi"]
        app.launch()
        signInAndConnect(app, s)
        openPlaylist(app, named: name)

        // Nothing is asked until the section scrolls into view; then there are eight songs.
        let heading = app.staticTexts["suggest-heading"]
        scrollTo(heading, in: app)
        XCTAssertTrue(heading.waitForExistence(timeout: 20), "Songs that would fit")
        XCTAssertTrue(app.buttons["suggest-row-0"].waitForExistence(timeout: 30), "the suggestions came")
        scrollTo(app.buttons["suggest-row-7"], in: app)
        XCTAssertTrue(app.buttons["suggest-row-7"].exists, "eight songs")
        XCTAssertFalse(app.buttons["suggest-row-8"].exists)
        let first = firstRowLabel(app)

        // At least three new sets, then back to the original.
        let newSongs = app.buttons["suggest-new-songs"]
        XCTAssertTrue(newSongs.exists, "the refresh button beside the heading")
        XCTAssertEqual(newSongs.label, "Show new songs")
        var seen = [first]
        for _ in 0..<3 {
            scrollTo(newSongs, in: app)
            newSongs.tap()
            let changed = NSPredicate(format: "label != %@", seen.last!)
            expectation(for: changed, evaluatedWith: app.buttons["suggest-row-0"])
            waitForExpectations(timeout: 30)
            seen.append(firstRowLabel(app))
        }
        XCTAssertEqual(Set(seen).count, 4, "three new sets: \(seen)")
        scrollTo(newSongs, in: app)
        newSongs.tap()
        expectation(for: NSPredicate(format: "label == %@", first), evaluatedWith: app.buttons["suggest-row-0"])
        waitForExpectations(timeout: 30)

        // + asks first: Cancel adds nothing; Add adds once.
        let plus = app.buttons["suggest-add-0"]
        scrollTo(plus, in: app)
        XCTAssertTrue(plus.exists)
        plus.tap()
        let add = app.buttons["suggest-add-confirm"].firstMatch   // a popover-style dialog lists it twice
        XCTAssertTrue(add.waitForExistence(timeout: 5), "a confirmation before anything is added")
        // Cancel: its button where the dialog has one; a popover-style dialog (iOS 26 anchors it to the +) has none and
        // closes when the page behind it is tapped.
        let cancel = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Cancel")).firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.12)).tap()
        }
        XCTAssertTrue(add.waitForNonExistence(timeout: 5))
        XCTAssertEqual(playlistSongCount(s, name: name), 3, "cancelled: nothing was added")
        plus.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let added = NSPredicate { _, _ in self.playlistSongCount(s, name: name) == 4 }
        expectation(for: added, evaluatedWith: nil)
        waitForExpectations(timeout: 30)
        // The song left its set, and the next one took its place.
        expectation(for: NSPredicate(format: "label != %@", first), evaluatedWith: app.buttons["suggest-row-0"])
        waitForExpectations(timeout: 30)
        XCTAssertTrue(app.buttons["suggest-row-7"].exists, "still eight")
        XCTAssertEqual(playlistSongCount(s, name: name), 4, "added once")
    }
}
