import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":true,"name":"Admin","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"admin"}
"""#.utf8)
private let home = URL(string: "http://192.168.1.2:4533")!
private let homeLidarr = URL(string: "http://192.168.1.2:8686")!
private let awayLidarr = URL(string: "http://music.example:8686")!

/// Round 34 L1 (owner, 2026-12-09: "I am unable to set up the new music folder for Lidarr in the iPad version where the
/// settings were transfered"; controller ruling): two dead ends a device whose Lidarr arrived by sharing (K1, D439) can
/// meet, on an iPhone as on an iPad.
/// 1. Lidarr hasn't been read on this device (its address not allowed here, Local Network off, not answering, the key
///    refused, still reading, offline): the Finds page and the Lidarr page say why, and point to the fix (D540).
/// 2. Its Lidarr set-up is this device's own: until "Allow Magpie to change your library" is on here and "Set up Magpie
///    in Lidarr" has run here, Finds isn't in use, and the Finds page names both steps (D541, D542).
@MainActor
@Suite(.serialized) struct LidarrReachTests {
    let transport = HostSwitchTransport()
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let lidarrStore = MemoryLidarrStore()
    let gateSuite = "magpie-tests-gate-\(UUID().uuidString)"
    let suite = "magpie-tests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: suite)!
        let t = transport.inner
        t.stub(pathSuffix: "/rest/ping", body: ok)
        t.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        t.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
        t.stub(pathSuffix: "/api/v1/rootfolder", body: Data(#"[{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"}]"#.utf8))
        t.stub(pathSuffix: "/api/library", body: Data(#"[{"id":1,"name":"Music","path":"/music/library"},{"id":2,"name":"Samples","path":"/music/samples"}]"#.utf8))
        t.stub(pathSuffix: "/api/v1/config/mediamanagement", body: Data(#"{"recycleBin":"/recycle"}"#.utf8))
        // The phone set Magpie up in Lidarr: its `magpie-find` tag is there to be found by name (a read).
        t.stub(pathSuffix: "/api/v1/tag", body: Data(#"[{"id":7,"label":"magpie"},{"id":8,"label":"magpie-find"}]"#.utf8))
    }

    func makeModel() -> AppModel {
        AppModel(store: store, lidarrStore: lidarrStore, tokenStore: MemoryTokenStore(), matchIndexDirectory: nil,
                 dataDirectory: nil, gateDefaultsSuite: gateSuite, transport: transport, probeTransport: transport,
                 engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false)
    }

    func statusAnswers(_ status: Int) {
        transport.inner.stub(pathSuffix: "/api/v1/system/status", status: status,
                             body: status == 200 ? Data(#"{"version":"3.2.0","instanceName":"Lidarr","authentication":"forms"}"#.utf8) : Data())
    }

    /// Signed in, with a Lidarr that arrived the way shared sign-ins bring it (read from the Keychain, never typed).
    func sharedLidarr(_ base: URL, music: URL = home) async throws -> AppModel {
        try lidarrStore.save(LidarrConnection(base: base, apiKey: "test-key-lidarr"))
        let model = makeModel()
        try await model.signIn(urls: [music], username: "admin", password: "pw")
        model.adoptSharedSignIns()
        #expect(model.lidarr != nil)
        return model
    }

    func cleanUp(_ model: AppModel) {
        model.signOut()
        UserDefaults(suiteName: gateSuite)?.removePersistentDomain(forName: gateSuite)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    // MARK: - 1. Why Lidarr hasn't been read here (D540)

    @Test func addressNotAllowedHereSaysSoAndPointsToAllow() async throws {
        statusAnswers(200)
        let model = try await sharedLidarr(awayLidarr)
        #expect(model.lidarrStatus == nil, "nothing is sent before this device allows the address")
        #expect(model.lidarrReach == .needsAllow)
        let copy = LidarrReachCopy.line(.needsAllow)
        #expect(copy == "Lidarr hasn\u{2019}t been reached from \(DeviceCopy.thisIPhone) yet. Allow this address in Settings \u{203A} Lidarr.")
        #expect(LidarrReachCopy.symbol(.needsAllow) == "lock.open")
        #expect(!LidarrReachCopy.short(.needsAllow).isEmpty)
        model.allowLidarrAddress()
        #expect(await eventually { model.lidarrReach == .read }, "allowed: Lidarr is read")
        cleanUp(model)
    }

    @Test func notAnsweringSaysSo() async throws {
        statusAnswers(503)
        let model = try await sharedLidarr(homeLidarr)
        #expect(await eventually { model.lidarrStatus != nil })
        #expect(model.lidarrReach == .notAnswering)
        #expect(LidarrReachCopy.line(.notAnswering).contains(DeviceCopy.thisIPhone))
        // RED before the fix: the Settings row said "Connected · Finds off" for a Lidarr never reached here.
        let row = SettingsSummaries.requests(model)
        #expect(row == SettingsSummary("Not answering", symbol: "wifi.exclamationmark"))
        cleanUp(model)
    }

    @Test func refusedKeySaysSo() async throws {
        statusAnswers(401)
        let model = try await sharedLidarr(homeLidarr)
        #expect(await eventually { model.lidarrStatus != nil })
        #expect(model.lidarrReach == .keyRejected)
        cleanUp(model)
    }

    @Test func localNetworkOffSaysSo() async throws {
        statusAnswers(503)
        defaults.set(LocalNetworkState.denied.rawValue, forKey: LocalNetworkAccess.stateKey)
        // The music server over Tailscale (its answers don't prove Local Network is on); Lidarr at a home address.
        let model = try await sharedLidarr(homeLidarr, music: URL(string: "http://100.64.0.2:4533")!)
        #expect(await eventually { model.lidarrStatus != nil })
        #expect(model.lidarrReach == .localNetworkOff, "a home address held back by Local Network")
        #expect(LidarrReachCopy.line(.localNetworkOff).contains("Settings \u{203A} Navidrome"))
        cleanUp(model)
    }

    @Test func readingAndReadAndNoLidarr() async throws {
        statusAnswers(200)
        let signedIn = makeModel()
        try await signedIn.signIn(urls: [home], username: "admin", password: "pw")
        #expect(signedIn.lidarrReach == nil, "no Lidarr: nothing to explain")
        cleanUp(signedIn)
        let model = try await sharedLidarr(homeLidarr)
        #expect(await eventually { model.lidarrReach == .read })
        model.lidarrStatus = nil
        #expect(model.lidarrReach == .reading)
        cleanUp(model)
    }

    /// "No root folder in Lidarr" is only ever said with what to do, and only when Lidarr was read.
    @Test func noRootFolderLineSaysWhatToDo() {
        #expect(FindsCopy.noRootFolder.contains("Lidarr"))
        #expect(FindsCopy.noRootFolder != "No root folder in Lidarr")
        #expect(FindsCopy.noRootFolder.contains("Media Management"))
    }

    // MARK: - 2. This device's own set-up (D541, D542)

    @Test func sharedLidarrNotSetUpHereIsNotInUseAndNamesBothSteps() async throws {
        statusAnswers(200)
        let model = try await sharedLidarr(homeLidarr)
        #expect(await eventually { model.lidarrReach == .read })
        #expect(model.lidarrSetup?.findTagId == 8, "the tag is found by name (a read)")
        #expect(model.lidarrSetup?.isProvisioned == false, "set-up ran on the other device only")
        model.chooseRoot("/music/library")
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(libraries[1], among: libraries, mapping: nil)
        #expect(model.findsSetup?.isComplete == true)
        #expect(!model.triesGoIntoFinds, "not set up here: nothing goes into Finds yet")
        #expect(model.findsStatus == .needsSetUpAgain, "so Finds doesn't say it's set up")
        #expect(model.findsSetUpSteps == [.allowChanges, .setUp])
        #expect(model.findsFooter == FindsCopy.setUpHere(changesAllowed: false))
        #expect(FindsCopy.setUpHere(changesAllowed: false)
            == "To start using your Finds folder on \(DeviceCopy.thisIPhone), turn on \u{201C}Allow Magpie to change your library\u{201D}, then tap \u{201C}Set up Magpie in Lidarr\u{201D}. Both are in Settings \u{203A} Lidarr.")
        await model.setChangesAllowed(true)
        #expect(model.findsSetUpSteps == [.setUp])
        #expect(model.findsFooter == FindsCopy.setUpHere(changesAllowed: true))
        #expect(FindsCopy.setUpHere(changesAllowed: true)
            == "To start using your Finds folder on \(DeviceCopy.thisIPhone), tap \u{201C}Set up Magpie in Lidarr\u{201D} in Settings \u{203A} Lidarr.")
        cleanUp(model)
    }

    @Test func provisionedHereFindsIsOn() async throws {
        statusAnswers(200)
        let model = try await sharedLidarr(homeLidarr)
        #expect(await eventually { model.lidarrReach == .read })
        model.chooseRoot("/music/library")
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(libraries[1], among: libraries, mapping: nil)
        await model.setChangesAllowed(true)
        model.lidarrSetup?.fastStartProfileId = 1
        model.lidarrSetup?.findsMetadataProfileId = 2
        model.lidarrSetup?.magpieTagId = 7
        #expect(model.findsSetUpSteps.isEmpty)
        #expect(model.findsStatus == .on && model.triesGoIntoFinds)
        #expect(model.findsFooter == FindsCopy.done)
        cleanUp(model)
    }

    /// Fix round 1 (M5): Try Again reads Lidarr once at a time. While its read runs the button reads "Reading Lidarr…"
    /// and is disabled; a second tap starts nothing.
    @Test func tryAgainReadsOnceAtATime() async throws {
        statusAnswers(503)
        let model = try await sharedLidarr(homeLidarr)
        #expect(await eventually { model.lidarrReach == .notAnswering })
        let latch = Latch()
        transport.setHook { request in
            if request.url?.path.hasSuffix("/system/status") == true { await latch.wait() }
        }
        let statusReads = { transport.inner.requests.filter { $0.url?.path.hasSuffix("/system/status") == true }.count }
        let before = statusReads()
        model.retryLidarrRead()
        #expect(model.isRetryingLidarr)
        #expect(await eventually { await latch.arrivals == 1 }, "the read went out (held at the latch)")
        model.retryLidarrRead()   // a second tap while it runs
        #expect(model.isRetryingLidarr)
        await latch.open()
        #expect(await eventually { !model.isRetryingLidarr })
        #expect(statusReads() == before + 1, "no overlapping read")
        #expect(model.lidarrReach == .notAnswering)
        #expect(LidarrReachCopy.retrying == "Reading Lidarr\u{2026}")
        transport.setHook(nil)
        cleanUp(model)
    }

    /// Fix round 1 (M6): a set-up made before this update (all three ids and the find tag saved, changes allowed) stays
    /// on: nothing new is asked of a device that set Lidarr up itself.
    @Test func setUpMadeBeforeThisUpdateStaysOn() async throws {
        statusAnswers(200)
        let first = makeModel()
        try await first.signIn(urls: [home], username: "admin", password: "pw")
        _ = try await first.connectLidarr(base: homeLidarr, apiKey: "test-key-lidarr")
        await first.setChangesAllowed(true)
        first.chooseRoot("/music/library")
        first.setUseFindsFolder(true)
        try first.confirmFindsRoot("/music/samples")
        let libraries = try await first.navidromeLibraries()
        try first.chooseFindsLibrary(libraries[1], among: libraries, mapping: nil)
        // The set-up as an older build saved it, straight into the app's defaults.
        var saved = try #require(first.lidarrSetup)
        saved.fastStartProfileId = 11
        saved.findsMetadataProfileId = 12
        saved.magpieTagId = 7
        saved.findTagId = 8
        LidarrSetupStore(defaults: defaults).save(saved)

        let model = makeModel()
        model.resumeSavedSession()
        #expect(model.lidarrSetup?.isProvisioned == true)
        #expect(model.findsSetup?.isComplete == true)
        #expect(model.findsStatus == .on)
        #expect(model.findsSetUpSteps.isEmpty)
        #expect(model.findsFooter == FindsCopy.done)
        cleanUp(model)
    }

    /// The provision button's reason, said beside it while Allow changes is off (D541).
    @Test func provisionNeedsAllowCopy() {
        #expect(LidarrPageCopy.provisionNeedsAllow == "Turn on \u{201C}Allow Magpie to change your library\u{201D} first")
    }
}

/// Holds a request until opened (no sleeps): waiters resume when `open` is called, or at once once it was.
private actor Latch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// Requests that reached the latch.
    private(set) var arrivals = 0

    func wait() async {
        arrivals += 1
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
