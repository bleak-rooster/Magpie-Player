import Foundation
import MagpieCore
import MagpieTestSupport
import MagpieTransfer
import NavidromeKit
import Testing
@testable import Magpie

/// Round 35 L2 (owner, 2026-12-11: "after having loaded the settings from the iphone, it says that there is no root
/// folder in Lidarr for where New music goes to, which is preventing the setup from being completed").
///
/// The owner's sequence, model-level, fakes only: the iPhone set up Lidarr and Finds (a main root and a Finds root), shared
/// its sign-ins (K1) and published its settings (C1); the fresh iPad takes both and opens Finds set-up, where the first
/// thing to choose is the Finds folder. R34L1's tests always chose "New music goes to" first, so they passed. Chosen the
/// other way round, the only other root was hidden from "New music goes to" (it left out the Finds folder, then showed a
/// picker only for two or more), which then said there was none, and the library step refused "Choose where new music
/// goes first". And a read of the folders that failed looked like a Lidarr with no folders at all (D555–D557).
@MainActor
@Suite(.serialized) struct NewMusicRootTests {
    static let lidarrBase = URL(string: "http://192.168.1.2:8686")!
    nonisolated static let twoRoots = #"[{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"}]"#

    /// The dev stack's shape (Lidarr 3.2): status, the root folders as `rootfolder` answers, two libraries.
    private func stubServers(_ device: SharingDevice,
                             rootfolder: @escaping @Sendable (URLRequest) throws -> MockTransport.Response
                                 = { _ in .init(status: 200, body: Data(NewMusicRootTests.twoRoots.utf8)) }) {
        let t = device.transport
        t.stub(pathSuffix: "/api/v1/system/status", body: Data(#"{"version":"3.2.0.5144","instanceName":"Lidarr","authentication":"forms"}"#.utf8))
        t.stub(pathSuffix: "/api/v1/rootfolder", handler: rootfolder)
        t.stub(pathSuffix: "/api/library", body: Data(#"[{"id":1,"name":"Music","path":"/music/library"},{"id":2,"name":"Samples","path":"/music/samples"}]"#.utf8))
        t.stub(pathSuffix: "/api/v1/config/mediamanagement", body: Data(#"{"recycleBin":"/recycle"}"#.utf8))
        t.stub(pathSuffix: "/api/v1/tag", body: Data(#"[{"id":7,"label":"magpie"},{"id":8,"label":"magpie-find"}]"#.utf8))
        let folders = #"{"subsonic-response":{"status":"ok","version":"1.16.1","musicFolders":{"musicFolder":[{"id":1,"name":"Music"},{"id":2,"name":"Samples"}]}}}"#
        t.stub(pathSuffix: "/rest/getMusicFolders", body: Data(folders.utf8))
    }

    /// The iPhone, set up as the owner's is (main root first, then Finds), sharing on, its snapshot taken.
    private func phone(_ cloud: InMemoryKeychain.Cloud) async throws -> (SharingDevice, SettingsSnapshot) {
        let phone = SharingDevice(cloud: cloud, sharing: true)
        stubServers(phone)
        let model = phone.makeModel()
        try await model.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        _ = try await model.connectLidarr(base: Self.lidarrBase, apiKey: "test-key-lidarr")
        model.chooseRoot("/music/library")
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(try #require(libraries.first { $0.id == 2 }), among: libraries, mapping: nil)
        #expect(model.findsSetup?.isComplete == true)
        let scope = try #require(model.navidromeScope)
        return (phone, model.settingsSnapshot(accountKey: SnapshotAccountKey(accountScope: scope)))
    }

    /// The fresh iPad: shared sign-ins, then the iPhone's settings.
    private func pad(_ cloud: InMemoryKeychain.Cloud, _ snapshot: SettingsSnapshot,
                     rootfolder: (@Sendable (URLRequest) throws -> MockTransport.Response)? = nil) async throws
        -> (SharingDevice, AppModel) {
        let pad = SharingDevice(cloud: cloud)
        if let rootfolder { stubServers(pad, rootfolder: rootfolder) } else { stubServers(pad) }
        let model = pad.makeModel()
        try await model.useSharedSignIns()
        #expect(model.lidarr != nil, "the shared Lidarr came along (its key through iCloud Keychain)")
        await model.applySettings(snapshot, includingCarPlay: false)
        #expect(await eventually { model.lidarrStatus != nil }, "the shared Lidarr was read")
        return (pad, model)
    }

    /// What the iPad sent Lidarr other than reads (nothing, ever, in Finds set-up).
    private func lidarrWrites(_ device: SharingDevice) -> [URLRequest] {
        device.transport.requests.filter { $0.url?.path.contains("/api/v1/") == true && ($0.httpMethod ?? "GET") != "GET" }
    }

    // MARK: - The owner's failure (D555)

    /// RED before the fix: `rootFolderPath` stayed nil and the library step threw `.mainRootFirst`.
    @Test func findsFolderChosenFirstOnTheIPadCompletesSetUp() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot)
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrReach == .read)
        #expect(model.lidarrSetup?.rootFolderPath == nil, "two roots and nothing chosen here yet: never guessed")
        // The Finds page first: the folder the iPhone made is offered, and chosen.
        model.setUseFindsFolder(true)
        #expect(model.findsRootProblem("/music/samples") == nil)
        try model.confirmFindsRoot("/music/samples")
        #expect(model.lidarrSetup?.rootFolderPath == "/music/library", "the one other root is where new music goes")
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(try #require(libraries.first { $0.id == 2 }), among: libraries, mapping: nil)
        #expect(model.findsSetup?.isComplete == true)
        #expect(model.newMusicRootRow == .chosen("/music/library"))
        #expect(lidarrWrites(pad).isEmpty, "nothing was created or changed in Lidarr")
    }

    /// Before the Finds folder is chosen, two roots: the picker, nothing guessed.
    @Test func twoRootsBeforeFindsOffersBoth() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot)
        defer { phone.clean(); pad.clean() }
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/samples"], chosen: nil))
        model.chooseRoot("/music/library")
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/samples"], chosen: "/music/library"))
    }

    /// Three roots, Finds chosen first: two left, so the owner picks (never guessed), and the row offers both.
    @Test func threeRootsFindsFirstOffersTheOtherTwo() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let three = #"[{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"},{"id":3,"path":"/music/vinyl"}]"#
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data(three.utf8)) }
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        #expect(model.lidarrSetup?.rootFolderPath == nil)
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/vinyl"], chosen: nil))
        model.chooseRoot("/music/vinyl")
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/vinyl"], chosen: "/music/vinyl"))
    }

    /// One root in all, chosen here as the Finds folder: the row says so, and what to do (not "none").
    @Test func onlyTheFindsFolderSaysSo() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data(#"[{"id":2,"path":"/music/samples"}]"#.utf8)) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrSetup?.rootFolderPath == "/music/samples", "one root in all, no Finds folder yet: adopted (as before)")
        model.lidarrSetup?.rootFolderPath = nil   // as on a device that confirmed the Finds folder first
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        #expect(model.lidarrSetup?.rootFolderPath == nil, "the Finds folder is never also where new music goes")
        #expect(model.newMusicRootRow == .onlyFinds)
        #expect(LidarrPageCopy.onlyFinds == "Only your Finds folder: add another in Lidarr")
    }

    /// Lidarr answered an empty list: it really has none, and says what to do (D540).
    @Test func anEmptyListIsNone() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data("[]".utf8)) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrReach == .read)
        #expect(model.newMusicRootRow == .noRoot)
    }

    // MARK: - A failed read is never "no root folder" (D556)

    @Test(arguments: [500, 502, 404])
    func aFolderReadErrorIsNotNoRootFolder(status: Int) async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: status, body: Data(#"{"message":"x"}"#.utf8)) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrStatus?.reachable == true)
        #expect(model.lidarrReach != .read, "Lidarr's folders weren't read: not \"read, and none\"")
        #expect(model.lidarrReach == .foldersUnread(.http(status: status)))
        #expect(model.newMusicRootRow == .unread(.foldersUnread(.http(status: status))))
        #expect(model.lidarrSetup?.rootFolderPath == nil, "nothing adopted from folders that weren't read")
        #expect(LidarrReachCopy.line(.foldersUnread(.http(status: status)))
            == "Lidarr answered \(DeviceCopy.thisIPhone), but its folders couldn\u{2019}t be read (it answered with error \(status)). Try again in a moment.")
        #expect(SettingsSummaries.requests(model)
            == SettingsSummary("Folders couldn\u{2019}t be read", symbol: "exclamationmark.triangle"), "never \"Connected\"")
        #expect(LidarrReachCopy.action(.foldersUnread(.http(status: status))) == "Try Again")
    }

    @Test func aFolderAnswerThatCantBeReadIsNotNoRootFolder() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data("<html>Sign in</html>".utf8)) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrReach != .read)
        #expect(model.lidarrReach == .foldersUnread(.unreadable))
        #expect(LidarrReachCopy.line(.foldersUnread(.unreadable)).contains("its answer wasn\u{2019}t a list of folders"))
    }

    @Test func aFolderReadThatTimesOutIsNotNoRootFolder() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot) { _ in throw URLError(.timedOut) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrReach != .read)
        #expect(model.lidarrReach == .foldersUnread(.notAnswering))
        #expect(LidarrReachCopy.line(.foldersUnread(.notAnswering)).contains("it stopped answering"))
    }

    /// Try Again reads the folders again; once they're read, the row offers them.
    @Test func tryAgainReadsTheFoldersAgain() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let up = ServerSwitch()
        up.isUp = false
        let (pad, model) = try await pad(cloud, snapshot) { _ in
            up.isUp ? .init(status: 200, body: Data(NewMusicRootTests.twoRoots.utf8)) : .init(status: 503)
        }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrReach == .foldersUnread(.http(status: 503)))
        up.isUp = true
        model.retryLidarrRead()
        #expect(await eventually { model.lidarrReach == .read })
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/samples"], chosen: nil))
    }

    /// A key refused on the folders (a proxy that lets the status through) is the key, and says so.
    @Test func aFolderReadRefusedIsTheKey() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 401) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrReach == .keyRejected)
    }
}
