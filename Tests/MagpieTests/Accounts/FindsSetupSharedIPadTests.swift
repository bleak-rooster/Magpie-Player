import Foundation
import MagpieCore
import MagpieTestSupport
import MagpieTransfer
import NavidromeKit
import Testing
@testable import Magpie

/// Round 34 L1 (owner, 2026-12-09): "I am unable to set up the new music folder for Lidarr in the iPad version where the
/// settings were transfered". The owner's path, model-level: the iPhone signed in, connected Lidarr and set up Finds,
/// shared its sign-ins (K1, D436–D442) and published its settings (C1, D429–D434); the iPad signs in with "Use sign-ins
/// from your iPhone" (Lidarr arrives through iCloud Keychain, never typed) and applies the iPhone's settings. The iPad
/// must then be able to finish Finds set-up itself (Lidarr and Finds set-up never travel, D431, D439). Fakes only.
@MainActor
@Suite(.serialized) struct FindsSetupSharedIPadTests {
    /// The dev stack's shape: two Lidarr roots, two Navidrome libraries at the same paths.
    private func stubServers(_ device: SharingDevice) {
        let t = device.transport
        t.stub(pathSuffix: "/api/v1/system/status", body: Data(#"{"version":"3.2.0","instanceName":"Lidarr","authentication":"forms"}"#.utf8))
        t.stub(pathSuffix: "/api/v1/rootfolder", body: Data(#"[{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"}]"#.utf8))
        t.stub(pathSuffix: "/api/library", body: Data(#"[{"id":1,"name":"Music","path":"/music/library"},{"id":2,"name":"Samples","path":"/music/samples"}]"#.utf8))
        t.stub(pathSuffix: "/api/v1/config/mediamanagement", body: Data(#"{"recycleBin":"/recycle"}"#.utf8))
        let folders = #"{"subsonic-response":{"status":"ok","version":"1.16.1","musicFolders":{"musicFolder":[{"id":1,"name":"Music"},{"id":2,"name":"Samples"}]}}}"#
        t.stub(pathSuffix: "/rest/getMusicFolders", body: Data(folders.utf8))
    }

    /// The whole set-up, as Settings › Lidarr › Finds drives it.
    private func setUpFinds(_ model: AppModel) async throws {
        #expect(await eventually { model.lidarrStatus?.reachable == true }, "the shared Lidarr is read (audit)")
        if model.lidarrSetup?.rootFolderPath == nil { model.chooseRoot("/music/library") }
        let setup = try #require(model.findsSetup, "Use a Finds folder can be switched on (the toggle isn't disabled)")
        #expect(setup.findsRoot == nil)
        model.setUseFindsFolder(true)
        #expect(model.findsSetup?.useFindsFolder == true)
        #expect(model.findsRootProblem("/music/samples") == nil, "the Finds folder can be chosen")
        try model.confirmFindsRoot("/music/samples")
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(try #require(libraries.first { $0.id == 2 }), among: libraries, mapping: nil)
        #expect(model.findsSetup?.isComplete == true)
        #expect(model.findsStatus != .off && model.findsStatus != .notFinished)
    }

    /// The iPhone: signed in, Lidarr connected, Finds set up (Samples), sharing on, its snapshot taken.
    private func phone(_ cloud: InMemoryKeychain.Cloud) async throws -> (SharingDevice, SettingsSnapshot) {
        let phone = SharingDevice(cloud: cloud, sharing: true)
        stubServers(phone)
        let model = phone.makeModel()
        try await model.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        _ = try await model.connectLidarr(base: URL(string: "http://192.168.1.2:8686")!, apiKey: "test-key-lidarr")
        try await setUpFinds(model)
        let scope = try #require(model.navidromeScope)
        let snapshot = model.settingsSnapshot(accountKey: SnapshotAccountKey(accountScope: scope))
        #expect(snapshot.account?.findsLibrary == 2, "the Finds library travels (D431)")
        return (phone, snapshot)
    }

    @Test func sharedSignInsThenFindsSetUp() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, _) = try await phone(cloud)
        let pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        stubServers(pad)
        let model = pad.makeModel()
        try await model.useSharedSignIns()
        #expect(model.lidarr != nil, "the shared Lidarr came along")
        try await setUpFinds(model)
    }

    @Test func sharedSignInsAndTransferredSettingsThenFindsSetUp() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        stubServers(pad)
        let model = pad.makeModel()
        try await model.useSharedSignIns()
        await model.applySettings(snapshot, includingCarPlay: false)
        let scope = try #require(model.navidromeScope)
        #expect(pad.defaults.object(forKey: AppModel.findsLibraryKey(scope)) as? Int == 2, "the Finds library was applied")
        try await setUpFinds(model)
    }

    /// The same, after the iPad is launched again (the set-up must survive a relaunch).
    @Test func findsSetUpSurvivesARelaunchOnTheSharingIPad() async throws {
        let cloud = InMemoryKeychain.Cloud()
        let (phone, snapshot) = try await phone(cloud)
        let pad = SharingDevice(cloud: cloud)
        defer { phone.clean(); pad.clean() }
        stubServers(pad)
        let model = pad.makeModel()
        try await model.useSharedSignIns()
        await model.applySettings(snapshot, includingCarPlay: false)
        try await setUpFinds(model)
        let relaunched = pad.makeModel()
        relaunched.resumeSavedSession()
        #expect(relaunched.findsSetup?.findsRoot == "/music/samples", "kept across launches")
        #expect(relaunched.findsSetup?.library?.id == 2)
    }
}
