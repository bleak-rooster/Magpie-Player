import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import TVCore

/// Round 32 T4 (owner, 2026-12-06): Settings on the TV (plan §5.10; D480–D482). Against a `MockTransport`; nothing
/// leaves the process.

private func freshDefaults() -> UserDefaults {
    let name = "tv-settings-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private let scope = TVAccountScope.scope(base: URL(string: "https://music.example")!, username: "jordan", source: .navidrome)

private let foldersBody = Data("""
    {"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2",\
    "musicFolders":{"musicFolder":[{"id":1,"name":"Music"},{"id":7,"name":"Finds"}]}}}
    """.utf8)

private let pingBody = Data("""
    {"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2","openSubsonic":true}}
    """.utf8)
private let loginBody = Data("""
    {"id":"u1","isAdmin":false,"name":"Jordan","subsonicSalt":"fakesalt","subsonicToken":"00000000000000000000000000000000",\
    "token":"eyJfake.eyJfake.fake-signature","username":"jordan"}
    """.utf8)

private func client(_ transport: MockTransport) -> NavidromeClient {
    NavidromeClient(endpoint: ServerEndpoint(bases: [URL(string: "https://music.example")!]),
                    credentials: NavidromeCredentials(username: "jordan", password: "test-password-not-real"),
                    transport: transport)
}

@Suite struct TVSettingsTests {
    /// Libraries (plan §5.10): the server's libraries are read once (a read anyone may make); choosing Main or Finds
    /// is kept on this TV only and sends nothing. One Finds library at a time; "Not shown" is deferred (fix round 1, I1).
    @MainActor @Test func librariesChoiceIsLocalAndWritesNothing() async throws {
        let transport = MockTransport()
        transport.stub(pathSuffix: "/rest/ping", body: pingBody)
        transport.stub(method: "POST", pathSuffix: "/auth/login", body: loginBody)
        transport.stub(pathSuffix: "/rest/getMusicFolders", body: foldersBody)
        let defaults = freshDefaults()
        let libraries = TVLibraries(defaults: defaults, accountScope: scope)
        try await libraries.load(from: client(transport))
        #expect(libraries.list.map(\.name) == ["Music", "Finds"])
        #expect(libraries.roles.libraryCount == 2)
        let readsBefore = transport.requests
        // The session's own sign-in aside, only reads.
        #expect(readsBefore.contains { $0.url?.path.hasSuffix("/rest/getMusicFolders") == true })
        #expect(readsBefore.allSatisfy { ($0.httpMethod ?? "GET") == "GET" || $0.url?.path.hasSuffix("/auth/login") == true })

        libraries.choose(.finds, for: 7)
        libraries.choose(.main, for: 1)
        #expect(TVLibraryRole.allCases == [.main, .finds])
        libraries.choose(.finds, for: 1)   // the other becomes Main: one Finds library
        libraries.choose(.finds, for: 7)
        #expect(transport.requests.count == readsBefore.count)
        let roles = TVLibraryRoles(defaults: defaults, accountScope: scope)
        #expect(roles.findsLibrary == 7)
        #expect(roles.role(of: 1) == .main)
        #expect(roles.libraryCount == 2)
        // Per account: another account on this TV starts with nothing chosen.
        let other = TVAccountScope.scope(base: URL(string: "https://music.example")!, username: "sam", source: .navidrome)
        #expect(TVLibraryRoles(defaults: defaults, accountScope: other).findsLibrary == nil)
        #expect(TVCopy.librariesFooter == "Finds show under Library › Finds and are never counted as plays.")
    }

    /// Count plays (plan §5.10): with several libraries and the Finds library unknown, the switch shows off and can't be
    /// changed, and the line says why with a symbol beside it. Known (or one library): the switch works, no line.
    @Test func countPlaysLineWhenUnknown() {
        let unknown = TVCountPlaysRow(rule: TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: nil, findsSongIds: nil))
        #expect(unknown.isOn == false)
        #expect(unknown.isEnabled == false)
        #expect(unknown.line == "Plays on this TV aren’t counted until you choose your Finds library above, or copy settings from your iPhone.")
        #expect(unknown.symbol == "exclamationmark.circle")

        let known = TVCountPlaysRow(rule: TVPlaysRule(countPlays: true, libraryCount: 2, findsLibrary: 7, findsSongIds: []))
        #expect(known.isOn && known.isEnabled && known.line == nil && known.symbol == nil)
        let one = TVCountPlaysRow(rule: TVPlaysRule(countPlays: false, libraryCount: 1, findsLibrary: nil, findsSongIds: nil))
        #expect(!one.isOn && one.isEnabled && one.line == nil)
        #expect(TVCountPlaysRow(rule: TVPlaysRule(countPlays: true, libraryCount: 1, findsLibrary: nil, findsSongIds: nil)).value == "On")
        #expect(unknown.value == "Off")
    }

    /// Your settings (plan §5.10): without a snapshot the row says why and offers nothing to press; with one it copies
    /// from the device that made it; one from a newer Magpie says so.
    @Test func copySettingsWithoutSnapshotSaysWhy() {
        let none = TVCopySettingsRow(lookup: .none)
        #expect(none.title == "Copy settings from your iPhone")
        #expect(none.canCopy == false)
        #expect(none.line == "No settings from your iPhone yet. Open Magpie on your iPhone signed in to iCloud, then try again.")

        let newer = TVCopySettingsRow(lookup: .newer(device: "iPad"))
        #expect(newer.canCopy == false)
        #expect(newer.line == "These settings come from a newer Magpie. Update Magpie here first.")

        let offer = TVSnapshotOffer(device: "iPad", at: Date(timeIntervalSince1970: 1_800_000_000), values: TVSnapshotValues())
        let ready = TVCopySettingsRow(lookup: .offer(offer))
        #expect(ready.canCopy)
        #expect(ready.title == "Copy settings from your iPad")
        #expect(ready.line == nil)
        #expect(TVCopy.offerTitle(device: "iPhone") == "Use settings from your iPhone?")
        #expect(TVCopy.offerMessage(device: "iPhone")
            == "Your Home and Library layout, genre groups and streaming quality will match your iPhone. Your sign-in here stays as it is.")
    }

    /// Fix round 1 (M2): while the libraries haven't been read, Count plays isn't shown as On and says why.
    @Test func countPlaysLineWhileLibrariesUnread() {
        let row = TVCountPlaysRow(rule: TVPlaysRule(countPlays: true, libraryCount: nil, findsLibrary: nil, findsSongIds: nil))
        #expect(row.isOn == false)
        #expect(row.value == "Off")
        #expect(row.isEnabled == false)
        #expect(row.line == "Plays on this TV are counted once your music server has listed its libraries.")
        #expect(row.symbol == "clock")
    }

    /// Fix round 1 (M5): should two libraries ever be saved as Finds, the lowest id is the Finds library, every time.
    @Test func findsLibraryIsTheLowestIdWhenSeveralAreSaved() throws {
        let defaults = freshDefaults()
        let stored = #"{"roles":{"9":"finds","3":"finds","5":"notShown"}}"#
        defaults.set(Data(stored.utf8), forKey: TVSettingsKeys.libraryRoles(scope))
        let roles = TVLibraryRoles(defaults: defaults, accountScope: scope)
        #expect(roles.findsLibrary == 3)
        #expect(roles.role(of: 5) == .main)   // an older "Not shown" reads as Main
    }

    /// The sign-out question (plan §5.10).
    @Test func signOutWords() {
        #expect(TVCopy.signOutTitle == "Sign out of this TV?")
        #expect(TVCopy.signOutMessage == "Your music stays on your server and your other devices.")
    }
}
