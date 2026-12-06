import Network
import XCTest

/// Round 32 T1 (owner, 2026-12-06): the TV's typed sign-in, end to end with the remote (D458). The library is a fake
/// in this runner on 127.0.0.1 (`TVFakeLibrary`, D426's approach): loopback only, so no consent is asked and nothing
/// leaves the Mac.
final class TVSetupUITests: XCTestCase {
    private var library: TVFakeLibrary!

    override func setUp() async throws {
        continueAfterFailure = false
        library = try await TVFakeLibrary.start()
    }

    override func tearDown() async throws {
        library?.stop()
    }

    @MainActor
    func testTypedSignInAgainstStub() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MagpieTVUITest"]
        app.launch()
        let remote = XCUIRemote.shared

        let welcome = app.buttons["tv-welcome-sign-in"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Welcome to Magpie"].exists)
        XCTAssertFalse(app.buttons["Copy sign-in from your iPhone"].exists, "Q4 is deferred: typed sign-in only")
        focus(welcome, remote)
        remote.press(.select)

        let address = app.textFields["tv-sign-in-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        type(library.url, into: address, app, remote)
        type("jordan", into: app.textFields["tv-sign-in-username"], app, remote)
        type("test-password-not-real", into: app.secureTextFields["tv-sign-in-password"], app, remote)

        let signIn = app.buttons["tv-sign-in-button"]
        focus(signIn, remote)
        remote.press(.select)

        // Signed in: the tabs, Home first; Settings names the account (R32T01 fix round 1, M4: asserted, not claimed).
        // Any element type: the screen's identifier sits on whatever SwiftUI makes of it.
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "tv-home").firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(library.logins, 1)
        XCTAssertGreaterThanOrEqual(library.pings, 1)

        let settingsTab = app.tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10))
        remote.press(.up)
        for _ in 0..<8 where !settingsTab.hasFocus { remote.press(.right) }
        XCTAssertTrue(settingsTab.hasFocus, "couldn't focus the Settings tab")
        remote.press(.select)
        let account = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Signed in as jordan · ")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), "Settings doesn't name the account")
    }

    /// Moves focus down (then up) until `element` has it.
    @MainActor
    private func focus(_ element: XCUIElement, _ remote: XCUIRemote, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), file: file, line: line)
        for direction in [XCUIRemote.Button.down, .up] {
            for _ in 0..<10 where !element.hasFocus { remote.press(direction) }
            if element.hasFocus { return }
        }
        XCTAssertTrue(element.hasFocus, "couldn't focus \(element)", file: file, line: line)
    }

    /// Focuses a field, opens the TV keyboard, types, and comes back.
    @MainActor
    private func type(_ text: String, into field: XCUIElement, _ app: XCUIApplication, _ remote: XCUIRemote) {
        focus(field, remote)
        remote.press(.select)
        app.typeText(text)
        remote.press(.menu)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
    }
}

/// Runs its block once, from any thread.
final class TVOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ block: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        done = true
        block()
    }
}

/// A Navidrome stand-in on 127.0.0.1: ping and `auth/login` answer as Navidrome does, everything else is an empty "ok"
/// (or `[]` for the native API). Counts pings and logins. Never anything but loopback.
final class TVFakeLibrary: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "tv-fake-library")
    private let lock = NSLock()
    private var counts = (pings: 0, logins: 0)
    private(set) var url = ""

    var pings: Int { lock.withLock { counts.pings } }
    var logins: Int { lock.withLock { counts.logins } }

    private init(listener: NWListener) { self.listener = listener }

    static func start() async throws -> TVFakeLibrary {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let library = TVFakeLibrary(listener: try NWListener(using: parameters))
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            let once = TVOnce()
            library.listener.stateUpdateHandler = { [listener = library.listener] state in
                switch state {
                case .ready: once.run { done.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): once.run { done.resume(throwing: error) }
                default: break
                }
            }
            library.listener.newConnectionHandler = { [weak library] connection in library?.serve(connection) }
            library.listener.start(queue: library.queue)
        }
        library.url = "http://127.0.0.1:\(port)"
        return library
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
                let (status, body) = self.answer(request.method, request.path)
                let head = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    private static func request(_ buffer: Data) -> (method: String, path: String)? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let length = lines.dropFirst().compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }.first ?? 0
        guard buffer.count - end.upperBound >= length else { return nil }
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        let target = String(first[1])
        return (String(first[0]), URLComponents(string: target)?.path ?? target)
    }

    private func answer(_ method: String, _ path: String) -> (Int, Data) {
        if method == "POST", path.hasSuffix("/auth/login") {
            lock.withLock { counts.logins += 1 }
            return (200, Data(#"{"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}"#.utf8))
        }
        if path.hasSuffix("/rest/ping") || path.hasSuffix("/rest/ping.view") { lock.withLock { counts.pings += 1 } }
        if path.hasPrefix("/api/") { return (200, Data("[]".utf8)) }
        return (200, Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true}}"#.utf8))
    }
}
