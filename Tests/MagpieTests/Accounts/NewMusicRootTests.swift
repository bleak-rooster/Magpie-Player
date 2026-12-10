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

    /// RED before the fix: the row fell through to "None yet" (no way to choose the one root left) and the library step
    /// threw `.mainRootFirst`. Fix round 1 (controller ruling): the root is offered, never adopted; one tap chooses it.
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
        #expect(model.lidarrSetup?.rootFolderPath == nil, "nothing adopted from the Finds choice")
        #expect(model.newMusicRootRow == .use("/music/library"), "the one root left is offered")
        #expect(NewMusicRootCopy.use("/music/library") == "Use /music/library")
        model.chooseRoot("/music/library")   // the one tap
        #expect(model.newMusicRootRow == .chosen("/music/library"))
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(try #require(libraries.first { $0.id == 2 }), among: libraries, mapping: nil)
        #expect(model.findsSetup?.isComplete == true)
        #expect(lidarrWrites(pad).isEmpty, "nothing was created or changed in Lidarr")
    }

    // MARK: - Fix round 1: always correctable, never guessed

    /// I2: the Finds folder confirmed on the wrong root. Choosing the main root for Finds is refused as it was, but the
    /// owner can swap on purpose: new music stops going there and the other root is offered. Never the same folder.
    @Test func aWrongFindsFolderCanBeSwappedWithTheMainRoot() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot)
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/library")   // the wrong one
        model.chooseRoot("/music/samples")
        #expect(model.newMusicRootRow == .chosen("/music/samples"))
        model.chooseRoot("/music/library")
        #expect(model.lidarrSetup?.rootFolderPath == "/music/samples", "the Finds folder is never also new music's")
        #expect(throws: FindsProblem.isMainRoot) { try model.confirmFindsRoot("/music/samples") }
        #expect(model.findsRootCanReplaceMainRoot("/music/samples"), "the Finds page offers the swap")
        try model.confirmFindsRoot("/music/samples", replacingMainRoot: true)
        #expect(model.findsSetup?.findsRoot == "/music/samples")
        #expect(model.lidarrSetup?.rootFolderPath == nil)
        #expect(model.newMusicRootRow == .use("/music/library"))
        model.chooseRoot("/music/library")
        #expect(model.lidarrSetup?.rootFolderPath == "/music/library")
        #expect(!FindsCopy.confirmReplacesMain.isEmpty)
        #expect(lidarrWrites(pad).isEmpty)
    }

    /// I1: a Finds folder confirmed for Lidarr A never shapes what's offered for Lidarr B (same paths, another key).
    @Test func anotherLidarrsFindsFolderShapesNothing() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot)
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        #expect(model.isFindsRoot("/music/samples"))
        _ = try await model.connectLidarr(base: Self.lidarrBase, apiKey: "test-key-other-lidarr")
        #expect(model.lidarrSetup?.rootFolderPath == nil, "nothing adopted for B")
        #expect(!model.isFindsRoot("/music/samples"), "A's Finds folder isn't B's")
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/samples"], chosen: nil))
    }

    /// Review N1: the I1 guard itself. Lidarr B (another key) has one root, at the path that is A's Finds folder.
    /// `connectLidarr` reloads the Finds set-up, so A's is put back in memory by hand (the state a reload that hasn't
    /// happened yet leaves): it must not count for B, and B's one root is still adopted as any single root is.
    /// Fails with the `lidarrScope` guard in `isFindsRoot` removed (shown in the report).
    @Test func anotherLidarrsFindsFolderNeverBlocksItsOnlyRoot() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot) { request in
            let isB = request.value(forHTTPHeaderField: "X-Api-Key") == "test-key-lidarr-b"
            return .init(status: 200, body: Data((isB ? #"[{"id":5,"path":"/music/samples"}]"# : NewMusicRootTests.twoRoots).utf8))
        }
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        let scopeA = try #require(model.lidarrScope)
        let setUpForA = try #require(model.findsSetup)
        _ = try await model.connectLidarr(base: Self.lidarrBase, apiKey: "test-key-lidarr-b")
        #expect(model.lidarrScope != scopeA)
        #expect(model.lidarrSetup?.rootFolderPath == "/music/samples", "B's only root is where new music goes")
        // A's set-up back in memory, B's main root not chosen yet.
        model.findsSetup = setUpForA
        model.lidarrSetup?.rootFolderPath = nil
        #expect(model.findsSetup?.lidarrScope == scopeA)
        #expect(!model.isFindsRoot("/music/samples"), "A's Finds folder doesn't count for B")
        #expect(model.newMusicRootRow == .use("/music/samples"), "offered as B's, not hidden as A's Finds folder")
        model.adoptOnlyRoot(try #require(model.lidarrStatus))
        #expect(model.lidarrSetup?.rootFolderPath == "/music/samples", "and adopted as B's only root")
    }

    // MARK: - Review N2: a Finds folder is chosen only from folders read whole

    @Test func aFindsFolderIsNotConfirmedFromAPartlyReadList() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let partial = #"[{"id":"x","path":"/music/odd"},{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"}]"#
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data(partial.utf8)) }
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        #expect(model.findsRootProblem("/music/samples") == .foldersNotRead)
        #expect(throws: FindsProblem.foldersNotRead) { try model.confirmFindsRoot("/music/samples") }
        #expect(model.findsSetup?.findsRoot == nil)
        #expect(FindsProblem.foldersNotRead.message
            == "Not all of Lidarr\u{2019}s folders could be read, so the Finds folder can\u{2019}t be chosen yet. Try again at the top of this page.")
        #expect(LidarrReachCopy.action(model.lidarrReach ?? .read) == "Try Again", "Try Again is there")
    }

    @Test func theSwapIsNotTakenFromAPartlyReadList() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let partial = #"[{"id":"x","path":"/music/odd"},{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"}]"#
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data(partial.utf8)) }
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        model.chooseRoot("/music/library")
        #expect(!model.findsRootCanReplaceMainRoot("/music/library"))
        #expect(throws: FindsProblem.foldersNotRead) { try model.confirmFindsRoot("/music/library", replacingMainRoot: true) }
        #expect(model.lidarrSetup?.rootFolderPath == "/music/library", "the main root is kept")
        #expect(model.findsSetup?.findsRoot == nil)
    }

    /// M5: relaunched with the Finds folder confirmed and no main root: the offer shows, nothing is adopted.
    @Test func afterARelaunchTheOfferShowsAndNothingIsAdopted() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let (pad, model) = try await pad(cloud, snapshot)
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        let relaunched = pad.makeModel()
        relaunched.resumeSavedSession()
        #expect(await eventually { relaunched.lidarrReach == .read })
        #expect(relaunched.findsSetup?.findsRoot == "/music/samples")
        #expect(relaunched.lidarrSetup?.rootFolderPath == nil)
        #expect(relaunched.newMusicRootRow == .use("/music/library"))
    }

    /// M5: a root added in Lidarr since the last read changes nothing chosen; it joins the choices.
    @Test func aRootAddedSinceTheLastReadJoinsTheChoices() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let third = ServerSwitch()
        third.isUp = false
        let three = #"[{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"},{"id":3,"path":"/music/vinyl"}]"#
        let (pad, model) = try await pad(cloud, snapshot) { _ in
            .init(status: 200, body: Data((third.isUp ? three : NewMusicRootTests.twoRoots).utf8))
        }
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        #expect(model.newMusicRootRow == .use("/music/library"))
        third.isUp = true
        _ = await model.lidarrAudit()
        #expect(model.lidarrSetup?.rootFolderPath == nil, "still nothing adopted")
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/vinyl"], chosen: nil))
        model.chooseRoot("/music/library")
        #expect(model.newMusicRootRow == .choose(["/music/library", "/music/vinyl"], chosen: "/music/library"), "changeable")
    }

    /// M1: a list some of whose items couldn't be read is not "read": nothing adopted, and it says so.
    @Test func aPartlyReadListAdoptsNothing() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let partial = #"[{"id":"x","path":"/music/odd"},{"id":1,"path":"/music/library"}]"#
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data(partial.utf8)) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrStatus?.rootsFailure == .partial(read: 1, listed: 2))
        #expect(model.lidarrSetup?.rootFolderPath == nil, "one root read of two: not adopted")
        #expect(model.lidarrReach == .foldersUnread(.partial(read: 1, listed: 2)))
        #expect(LidarrReachCopy.line(.foldersUnread(.partial(read: 1, listed: 2))).contains("only 1 of 2 could be read"))
        #expect(model.newMusicRootRow == .use("/music/library"), "what was read can still be chosen")
    }

    /// M2: a root Lidarr can't reach is never adopted; it is offered, marked.
    @Test func anUnreachableRootIsMarkedNotAdopted() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let one = #"[{"id":1,"path":"/music/library","accessible":false}]"#
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data(one.utf8)) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrReach == .read)
        #expect(model.lidarrSetup?.rootFolderPath == nil)
        #expect(model.newMusicRootRow == .use("/music/library"))
        #expect(model.newMusicRootLabel("/music/library") == "/music/library (Lidarr can\u{2019}t reach it)")
        #expect(NewMusicRootCopy.use(model.newMusicRootLabel("/music/library")).hasPrefix("Use /music/library"))
    }

    /// The one-root-in-all rule stays: a single readable, reachable root is where new music goes.
    @Test func oneReadableRootInAllIsStillAdopted() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let one = #"[{"id":1,"path":"/music/library","accessible":true}]"#
        let (pad, model) = try await pad(cloud, snapshot) { _ in .init(status: 200, body: Data(one.utf8)) }
        defer { phone.clean(); pad.clean() }
        #expect(model.lidarrSetup?.rootFolderPath == "/music/library")
        #expect(model.newMusicRootRow == .chosen("/music/library"))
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
