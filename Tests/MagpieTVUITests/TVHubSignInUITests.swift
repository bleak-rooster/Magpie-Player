import Network
import XCTest

/// Round 43 I4 (owner, 2026-12-18; plan §5 I4; D676): the TV's Magpie server sign-in, end to end with the remote. The
/// Magpie server is a stand-in in this runner on 127.0.0.1 (`TVFakeHubServer`, D426's approach, as `TVFakeLibrary`):
/// loopback only, so no consent is asked and nothing leaves the Mac. The TV app links no test support (PD10), so the
/// stand-in answers §4's shapes itself.
final class TVHubSignInUITests: XCTestCase {
    private var hub: TVFakeHubServer!

    override func setUp() async throws {
        continueAfterFailure = false
        hub = try await TVFakeHubServer.start()
    }

    override func tearDown() async throws {
        hub?.stop()
    }

    @MainActor
    func testSignsInAgainstStubHub() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest"]
        app.launch()
        let remote = XCUIRemote.shared

        let welcome = app.buttons["tv-welcome-sign-in"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 20))
        focus(welcome, remote)
        remote.press(.select)

        // The source picker's third choice: Magpie server.
        let picker = app.descendants(matching: .any).matching(identifier: "tv-sign-in-source").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        let magpie = app.buttons["Magpie server"].firstMatch
        XCTAssertTrue(magpie.waitForExistence(timeout: 10), "the source picker doesn't offer Magpie server")
        for _ in 0..<6 where !magpie.hasFocus { remote.press(.up) }
        for _ in 0..<4 where !magpie.hasFocus { remote.press(.right) }
        XCTAssertTrue(magpie.hasFocus, "couldn't focus Magpie server")
        remote.press(.select)

        let address = app.textFields["tv-hub-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Sign in to your Magpie server"].exists)
        XCTAssertTrue(app.staticTexts["Sign in once and your music is ready."].exists)
        type(hub.url, into: address, app, remote)
        type("jordan", into: app.textFields["tv-hub-username"], app, remote)
        type("test-password-not-real", into: app.secureTextFields["tv-hub-password"], app, remote)
        let signIn = app.buttons["tv-hub-sign-in"]
        focus(signIn, remote)
        remote.press(.select)

        // Signed in through the server: Home, the library read through it with the device's bearer.
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "tv-home").firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(Array(hub.calls.prefix(2)), ["GET /hub/api/info", "POST /hub/api/devices"])
        XCTAssertTrue(hub.calls.contains { $0.hasPrefix("GET /hub/navidrome/rest/") })
        XCTAssertTrue(hub.bearerOnLibraryCalls, "a library call went without the device's bearer")

        // Settings: Magpie server first, signed in as jordan.
        let settingsTab = app.tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10))
        remote.press(.up)
        for _ in 0..<8 where !settingsTab.hasFocus { remote.press(.right) }
        XCTAssertTrue(settingsTab.hasFocus, "couldn't focus the Settings tab")
        remote.press(.select)
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Signed in as jordan")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Settings doesn't name the Magpie server account")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Magpie server")).firstMatch.exists)
        XCTAssertFalse(app.buttons["tv-settings-move-to-hub"].exists, "Move is offered only when signed in directly")
    }

    @MainActor
    private func focus(_ element: XCUIElement, _ remote: XCUIRemote, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), file: file, line: line)
        for direction in [XCUIRemote.Button.down, .up] {
            for _ in 0..<12 where !element.hasFocus { remote.press(direction) }
            if element.hasFocus { return }
        }
        XCTAssertTrue(element.hasFocus, "couldn't focus \(element)", file: file, line: line)
    }

    @MainActor
    private func type(_ text: String, into field: XCUIElement, _ app: XCUIApplication, _ remote: XCUIRemote) {
        focus(field, remote)
        remote.press(.select)
        app.typeText(text)
        remote.press(.menu)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
    }
}

/// A Magpie server stand-in on 127.0.0.1: `info`, the device sign-in, `me` and the sign-out as §4.3 shapes them;
/// Navidrome's emulated sign-in, and every `/hub/navidrome/rest/*` an empty "ok" (`[]` for the native API). Records each
/// call and whether the library calls carried the device's bearer. Never anything but loopback.
final class TVFakeHubServer: @unchecked Sendable {
    static let token = "mgpd_" + String(repeating: "T", count: 43)
    static let key = "mgpl_" + String(repeating: "K", count: 43)

    private let listener: NWListener
    private let queue = DispatchQueue(label: "tv-fake-hub")
    private let lock = NSLock()
    private var seen: [(call: String, bearer: Bool)] = []
    private(set) var url = ""

    var calls: [String] { lock.withLock { seen.map(\.call) } }
    var bearerOnLibraryCalls: Bool { lock.withLock { seen.filter { $0.call.contains("/hub/navidrome/") }.allSatisfy(\.bearer) } }

    private init(listener: NWListener) { self.listener = listener }

    static func start() async throws -> TVFakeHubServer {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let hub = TVFakeHubServer(listener: try NWListener(using: parameters))
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            let once = TVOnce()
            hub.listener.stateUpdateHandler = { [listener = hub.listener] state in
                switch state {
                case .ready: once.run { done.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): once.run { done.resume(throwing: error) }
                default: break
                }
            }
            hub.listener.newConnectionHandler = { [weak hub] connection in hub?.serve(connection) }
            hub.listener.start(queue: hub.queue)
        }
        hub.url = "http://127.0.0.1:\(port)"
        return hub
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.request(buffer) {
                let (status, body) = self.answer(request)
                let head = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    private struct Request { var method: String; var path: String; var bearer: String? }

    private static func request(_ buffer: Data) -> Request? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        var length = 0, bearer: String?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch parts[0].lowercased() {
            case "content-length": length = Int(value) ?? 0
            case "authorization": bearer = value
            default: break
            }
        }
        guard buffer.count - end.upperBound >= length else { return nil }
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        let target = String(first[1])
        return Request(method: String(first[0]), path: URLComponents(string: target)?.path ?? target, bearer: bearer)
    }

    private func answer(_ request: Request) -> (Int, Data) {
        let bearer = request.bearer == "Bearer \(Self.token)"
        lock.withLock { seen.append(("\(request.method) \(request.path)", bearer)) }
        let account = #"{"user":{"id":"u_5d1c0e9a2b7f4c38","username":"jordan","isAdmin":false,"mustChangePassword":false},"services":{"navidrome":{"state":"ready","instance":"9f2c41d07a6be583","username":"jordan"},"aurral":{"state":"not_set_up"},"audiomuse":{"state":"not_set_up"},"lidarr":{"state":"not_set_up"},"slskd":{"state":"not_set_up"},"listenbrainz":{"state":"not_set_up"}},"device":{"id":"d_0f3a9c1e7b2d4a60","name":"Apple TV","kind":"tv"}}"#
        switch (request.method, request.path) {
        case ("GET", "/hub/api/info"):
            return (200, Data(#"{"magpie":"hub","api":1,"state":"ready","directSignIn":true}"#.utf8))
        case ("POST", "/hub/api/devices"):
            return (201, Data(#"{"deviceId":"d_0f3a9c1e7b2d4a60","deviceToken":"\#(Self.token)","libraryKey":"\#(Self.key)","me":\#(account)}"#.utf8))
        default: break
        }
        guard bearer else { return (401, Data(#"{"magpieHubError":"signed_out"}"#.utf8)) }
        if request.path == "/hub/api/me" { return (200, Data(account.utf8)) }
        if request.method == "POST", request.path == "/hub/navidrome/auth/login" {
            return (200, Data(#"{"id":"nd-7","isAdmin":false,"name":"Jordan","username":"jordan","token":"magpie.hub.session","subsonicToken":"0123456789abcdef0123456789abcdef","subsonicSalt":"abcdefghijkl"}"#.utf8))
        }
        if request.path.hasPrefix("/hub/navidrome/api/") { return (200, Data("[]".utf8)) }
        return (200, Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true}}"#.utf8))
    }
}
