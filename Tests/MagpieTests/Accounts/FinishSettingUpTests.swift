import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import MagpieTransfer
import NavidromeKit
import Testing
@testable import Magpie

/// Round 36 F1 (owner, 2026-12-12: "I have managed to update the where new music goes option but I am still left with the
/// review settings at the top of the home screen. Ensure that everything can be completed easily from the review settings
/// option and that it updates accordingly. There should be no errors left with this setting").
///
/// The owner's sequence, model-level, fakes only: the iPhone set Lidarr up completely (Allow changes, "Set up Magpie in
/// Lidarr", where new music goes, a Finds folder and its library), shared its sign-ins (K1) and its settings (C1). The
/// fresh iPad takes both, chooses the Finds folder, then taps "Use /music/library" (R35L2). Home's "Finish setting up"
/// card is still there: Allow changes is per device and off on a Lidarr that came by shared sign-ins (D439), Magpie's
/// set-up in Lidarr had to be run again here although the iPhone made every profile and tag (D542), and the Finds library
/// isn't chosen. Review opened the long Lidarr page, whose top row the owner fixed; the rest was further down, unnamed.
@MainActor
@Suite(.serialized) struct FinishSettingUpTests {
    static let lidarrBase = URL(string: "http://192.168.1.2:8686")!

    private func stubNavidrome(_ device: SharingDevice, libraries: String? = nil) {
        let t = device.transport
        let all = libraries ?? #"[{"id":1,"name":"Music","path":"/music/library"},{"id":2,"name":"Samples","path":"/music/samples"}]"#
        t.stub(pathSuffix: "/api/library", body: Data(all.utf8))
        let folders = #"{"subsonic-response":{"status":"ok","version":"1.16.1","musicFolders":{"musicFolder":[{"id":1,"name":"Music"},{"id":2,"name":"Samples"}]}}}"#
        t.stub(pathSuffix: "/rest/getMusicFolders", body: Data(folders.utf8))
    }

    /// The iPhone, set up completely as the owner's is: changes allowed, Magpie set up in Lidarr (through the gate, into
    /// the shared fake), new music to /music/library, Finds on /music/samples with the Samples library. Sharing on.
    private func phone(_ cloud: InMemoryKeychain.Cloud, _ lidarr: SharedFakeLidarr,
                       base: URL = lidarrBase) async throws -> (SharingDevice, AppModel, SettingsSnapshot) {
        let phone = SharingDevice(cloud: cloud, sharing: true)
        lidarr.serve(phone.transport)
        stubNavidrome(phone)
        let model = phone.makeModel()
        try await model.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        if ServerAddress.isUnencryptedPublic(base) { model.allowPlainHTTP([base]) }
        _ = try await model.connectLidarr(base: base, apiKey: "test-key-lidarr")
        await model.setChangesAllowed(true)
        _ = try await model.provisionLidarr()
        model.chooseRoot("/music/library")
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(try #require(libraries.first { $0.id == 2 }), among: libraries, mapping: nil)
        #expect(!model.showsFinishSettingUp, "the iPhone is set up")
        let scope = try #require(model.navidromeScope)
        return (phone, model, model.settingsSnapshot(accountKey: SnapshotAccountKey(accountScope: scope)))
    }

    /// The fresh iPad: shared sign-ins, then the iPhone's settings.
    private func pad(_ cloud: InMemoryKeychain.Cloud, _ snapshot: SettingsSnapshot, _ lidarr: SharedFakeLidarr,
                     libraries: String? = nil, waitForRead: Bool = true) async throws -> (SharingDevice, AppModel) {
        let pad = SharingDevice(cloud: cloud)
        lidarr.serve(pad.transport)
        stubNavidrome(pad, libraries: libraries)
        let model = pad.makeModel()
        try await model.useSharedSignIns()
        #expect(model.lidarr != nil, "the shared Lidarr came along")
        await model.applySettings(snapshot, includingCarPlay: false)
        if waitForRead { #expect(await eventually { model.lidarrStatus != nil }, "the shared Lidarr was read") }
        return (pad, model)
    }

    /// What a device sent Lidarr other than reads.
    private func lidarrWrites(_ device: SharingDevice) -> [URLRequest] {
        device.transport.requests.filter { $0.url?.path.contains("/api/v1/") == true && ($0.httpMethod ?? "GET") != "GET" }
    }

    private func chooseSamplesLibrary(_ model: AppModel) async throws {
        let libraries = try await model.navidromeLibraries()
        try model.chooseFindsLibrary(try #require(libraries.first { $0.id == 2 }), among: libraries, mapping: nil)
    }

    // MARK: - The owner's sequence (D560)

    /// RED before the fix: the iPad hadn't recognised the iPhone's set-up (D542 wanted it run again here), and there was
    /// no checklist. Ends with no card, kept across a relaunch, and nothing written to Lidarr from the iPad.
    @Test func theOwnersIPadEndsWithNoCard() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, phoneModel, snapshot) = try await phone(cloud, lidarr)
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        // The owner's R35 state: the Finds folder first, then "Use /music/library".
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        #expect(model.newMusicRootRow == .use("/music/library"))
        model.chooseRoot("/music/library")
        #expect(model.homeShowsFinishSettingUp, "the card the owner still sees")
        #expect(model.tryAvailability == .changesOff, "Allow changes is per device, and off here (D439)")

        // D561: the iPhone's profiles and tags are recognised here by reads, not made again.
        #expect(await eventually { model.lidarrSetup?.isProvisioned == true }, "the iPhone's set-up is found")
        #expect(model.lidarrSetup?.fastStartProfileId == phoneModel.lidarrSetup?.fastStartProfileId)
        #expect(model.lidarrSetup?.findsMetadataProfileId == phoneModel.lidarrSetup?.findsMetadataProfileId)
        #expect(model.lidarrSetup?.magpieTagId == phoneModel.lidarrSetup?.magpieTagId)
        #expect(model.lidarrSetup?.findTagId == phoneModel.lidarrSetup?.findTagId)
        #expect(model.lidarrSetup?.losslessProfileId == phoneModel.lidarrSetup?.losslessProfileId)

        // D560: Review lists exactly what's left, in order, and each turns done as it's done.
        #expect(SettingsPage.finishSettingUp(model.tryAvailability) == [.setUpChecklist])
        var list = try #require(model.setUpChecklist)
        #expect(list.steps == [.allowChanges, .setUpLidarr, .newMusicRoot, .findsFolder, .findsLibrary])
        #expect(list.left == [.allowChanges, .findsLibrary])
        #expect(list.blocker == nil)
        await model.setChangesAllowed(true)
        list = try #require(model.setUpChecklist)
        #expect(list.left == [.findsLibrary])
        #expect(model.homeShowsFinishSettingUp, "Finds is on and its library isn't chosen")
        try await chooseSamplesLibrary(model)
        list = try #require(model.setUpChecklist)
        #expect(list.left.isEmpty && list.allSet)
        #expect(!model.homeShowsFinishSettingUp, "the card goes without a relaunch")
        #expect(model.findsStatus == .on)
        #expect(model.triesGoIntoFinds)
        #expect(lidarrWrites(pad).isEmpty, "the iPad wrote nothing to Lidarr")
        #expect(lidarr.qualityNames.filter { $0.hasPrefix("Magpie") }.count == 2, "no duplicate profiles")
        #expect(lidarr.tagLabels.sorted() == ["magpie", "magpie-find"], "no duplicate tags")

        // Relaunched: still nothing left (nothing stale, nothing forgotten).
        let relaunched = pad.makeModel()
        relaunched.resumeSavedSession()
        #expect(await eventually { relaunched.lidarrReach == .read })
        #expect(relaunched.setUpChecklist?.allSet == true)
        #expect(!relaunched.homeShowsFinishSettingUp)
    }

    /// The same, tapping "Set up Magpie in Lidarr" too (an iPad whose read hadn't found it yet, or an owner who taps it):
    /// it only reads, adopts the iPhone's ids and says nothing needed changing. Nothing posted.
    @Test func settingUpOnTheIPadReusesTheIPhonesProfilesAndTags() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, phoneModel, snapshot) = try await phone(cloud, lidarr)
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        await model.setChangesAllowed(true)
        let outcome = await model.setUpMagpieInLidarr()
        #expect(outcome == .done(FinishSettingUpCopy.nothingNeeded))
        #expect(model.lidarrSetup?.fastStartProfileId == phoneModel.lidarrSetup?.fastStartProfileId)
        #expect(model.lidarrSetup?.findTagId == phoneModel.lidarrSetup?.findTagId)
        #expect(lidarrWrites(pad).isEmpty)
        #expect(lidarr.tagLabels.count == 2)
    }

    // MARK: - Error paths, each recoverable from the checklist (D563)

    /// A tag removed in Lidarr since the iPhone set up: nothing is half adopted; the step is left, and once changes are
    /// allowed, set-up makes only the tag (one POST, through the gate) and reuses the rest.
    @Test func aMissingTagIsMadeAndTheRestReused() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, phoneModel, snapshot) = try await phone(cloud, lidarr)
        lidarr.removeTag("magpie-find")
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        model.chooseRoot("/music/library")
        #expect(model.lidarrSetup?.isProvisioned != true, "never half adopted")
        #expect(model.setUpChecklist?.left == [.allowChanges, .setUpLidarr])
        #expect(await model.setUpMagpieInLidarr() == .failed(RequestsSettingsView.provisionError(WriteGateError.disabled)),
                "with changes off it says why, and writes nothing")
        #expect(lidarrWrites(pad).isEmpty)
        await model.setChangesAllowed(true)
        #expect(await model.setUpMagpieInLidarr() == .done("Added magpie-find."))
        #expect(lidarrWrites(pad).map { $0.url?.path ?? "" } == ["/api/v1/tag"], "only the missing tag")
        #expect(model.lidarrSetup?.fastStartProfileId == phoneModel.lidarrSetup?.fastStartProfileId)
        #expect(model.setUpChecklist?.allSet == true)
        #expect(!model.homeShowsFinishSettingUp)
    }

    /// A profile with one of Magpie's names, set up differently by hand: never taken as Magpie's or changed (G5). The step
    /// says what's wrong; once the owner renames it in Lidarr, Try Again makes Magpie's own.
    @Test func aSameNamedProfileSetUpDifferentlySaysWhyAndRecovers() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        lidarr.addOwnersProfile(named: Provisioner.losslessName)
        let pad = SharingDevice(cloud: cloud)
        lidarr.serve(pad.transport)
        stubNavidrome(pad)
        defer { pad.clean() }
        let model = pad.makeModel()
        try await model.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        _ = try await model.connectLidarr(base: Self.lidarrBase, apiKey: "test-key-lidarr")
        model.chooseRoot("/music/library")
        await model.setChangesAllowed(true)
        let refused = await model.setUpMagpieInLidarr()
        #expect(refused == .failed(RequestsSettingsView.provisionError(ProvisionError.conflict(Provisioner.losslessName))))
        #expect(lidarrWrites(pad).isEmpty, "nothing made while one is in doubt")
        #expect(model.setUpChecklist?.left == [.setUpLidarr])
        lidarr.renameQualityProfile(Provisioner.losslessName, to: "My Lossless")
        guard case .done = await model.setUpMagpieInLidarr() else { Issue.record("Try Again didn't set up"); return }
        #expect(model.setUpChecklist?.allSet == true)
        #expect(lidarr.qualityNames.contains("My Lossless"), "the owner's profile is untouched")
    }

    /// Lidarr not answering the iPad: the checklist says so at the top with Try Again; set-up says it couldn't reach
    /// Lidarr. Once it answers, Try Again reads it, finds the iPhone's set-up, and the steps go on.
    @Test func lidarrNotAnsweringSaysSoAndRecovers() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, _, snapshot) = try await phone(cloud, lidarr)
        lidarr.answering = false
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        #expect(model.setUpChecklist?.blocker == .notAnswering)
        #expect(LidarrReachCopy.action(.notAnswering) == "Try Again")
        await model.setChangesAllowed(true)
        #expect(await model.setUpMagpieInLidarr() == .failed(FinishSettingUpCopy.notReached))
        #expect(model.setUpChecklist?.left == [.setUpLidarr, .newMusicRoot])
        lidarr.answering = true
        model.retryLidarrRead()
        #expect(await eventually { model.lidarrReach == .read })
        #expect(await eventually { model.lidarrSetup?.isProvisioned == true }, "found on the read that worked")
        #expect(model.setUpChecklist?.blocker == nil)
        #expect(model.setUpChecklist?.left == [.newMusicRoot])
        model.chooseRoot("/music/library")
        #expect(model.setUpChecklist?.allSet == true)
        #expect(lidarrWrites(pad).isEmpty)
    }

    /// The key refused (regenerated in Lidarr): the checklist's notice says so, with Connect Lidarr Again; set-up says
    /// the key was refused. Nothing adopted from a Lidarr that wasn't read.
    @Test func aRefusedKeySaysConnectAgain() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, _, snapshot) = try await phone(cloud, lidarr)
        lidarr.refusesKey = true
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        #expect(model.setUpChecklist?.blocker == .keyRejected)
        #expect(LidarrReachCopy.action(.keyRejected) == "Connect Lidarr Again")
        #expect(model.lidarrSetup?.isProvisioned != true)
        await model.setChangesAllowed(true)
        #expect(await model.setUpMagpieInLidarr() == .failed(LidarrConnectCopy.badKey))
    }

    /// A plain-http public address: allowing it on this device is a step of its own, done in place (the same question).
    @Test func aPublicPlainAddressIsAStepDoneInPlace() async throws {
        let base = URL(string: "http://music.example:8686")!
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, _, snapshot) = try await phone(cloud, lidarr, base: base)
        let (pad, model) = try await pad(cloud, snapshot, lidarr, waitForRead: false)
        defer { phone.clean(); pad.clean() }
        var list = try #require(model.setUpChecklist)
        #expect(list.steps.first == .allowAddress)
        #expect(list.left.first == .allowAddress)
        #expect(list.blocker == nil, "the address is the step, not a notice")
        model.allowLidarrAddress()
        #expect(await eventually { model.lidarrReach == .read })
        list = try #require(model.setUpChecklist)
        #expect(list.steps.first == .allowAddress, "still listed, now done")
        #expect(!list.left.contains(.allowAddress))
        #expect(await eventually { model.lidarrSetup?.isProvisioned == true })
    }

    /// The Finds library missing in Navidrome: the Finds page says so and how to fix it, and the step stays to do. A
    /// mapping that doesn't land on the library says so too. Nothing is chosen from either.
    @Test func aMissingFindsLibraryOrAWrongMappingSaysWhy() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, _, snapshot) = try await phone(cloud, lidarr)
        let onlyMusic = #"[{"id":1,"name":"Music","path":"/music/library"}]"#
        let (pad, model) = try await pad(cloud, snapshot, lidarr, libraries: onlyMusic)
        defer { phone.clean(); pad.clean() }
        await model.setChangesAllowed(true)
        model.chooseRoot("/music/library")
        model.setUseFindsFolder(true)
        try model.confirmFindsRoot("/music/samples")
        let libraries = try await model.navidromeLibraries()
        #expect(model.findsLibraryMissing(in: libraries))
        #expect(FindsCopy.libraryMissing("/music/samples")
            == "None of these is the folder /music/samples. If your music server sees it at another path, choose its library "
             + "and say how the paths match. If it has no library for it yet, add one in Navidrome, then try again.")
        #expect(model.setUpChecklist?.left == [.findsLibrary])
        #expect(throws: FindsProblem.mappingMismatch) {
            try model.chooseFindsLibrary(libraries[0], among: libraries,
                                         mapping: PathMapping(lidarrPrefix: "/music", navidromePrefix: "/data"))
        }
        #expect(model.setUpChecklist?.left == [.findsLibrary])
        #expect(!model.findsLibraryMissing(in: [NavidromeLibrary(id: 2, name: "Samples", path: "/music/samples")]))
    }

    // MARK: - The checklist and the card agree (D562)

    /// In every state on the way, "All set" is exactly "no card" (online, with a Lidarr): the card can't outlive the
    /// checklist, nor the checklist the card.
    @Test func theChecklistAndTheCardAgreeAtEveryStep() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, _, snapshot) = try await phone(cloud, lidarr)
        lidarr.removeTag("magpie-find")
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        func agree(_ moment: String) {
            #expect(model.setUpChecklist?.allSet == !model.showsFinishSettingUp, "\(moment)")
        }
        agree("fresh")
        model.setUseFindsFolder(true)
        agree("Finds on")
        try model.confirmFindsRoot("/music/samples")
        agree("Finds folder")
        model.chooseRoot("/music/library")
        agree("new music")
        await model.setChangesAllowed(true)
        agree("changes on")
        try await chooseSamplesLibrary(model)
        agree("library, set-up left")
        #expect(model.findsStatus == .needsSetUpAgain)
        _ = await model.setUpMagpieInLidarr()
        agree("set up")
        #expect(model.setUpChecklist?.allSet == true)
        model.setUseFindsFolder(false)
        agree("Finds off: a choice, not a step")
        #expect(model.setUpChecklist?.steps == [.allowChanges, .setUpLidarr, .newMusicRoot])
        await model.setChangesAllowed(false)
        agree("changes off again")
        #expect(model.setUpChecklist?.left == [.allowChanges])
    }

    // MARK: - Review minors

    /// FLOWS §3g (round 36, D561): "Set-up is found by reads: Finds reads "Not finished" until this device knows Magpie's
    /// profiles and both tags: found by reads when another device made them (… nothing is written), or made here by "Set
    /// up Magpie in Lidarr" (…). Until then nothing goes into Finds."
    /// Before the read finds them (Lidarr not answering) Finds isn't in use; once read, it is, with Allow changes off and
    /// set-up never tapped, and nothing written.
    @Test func docClaim_setUpIsFoundByReadsNotRunAgain() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, _, snapshot) = try await phone(cloud, lidarr)
        lidarr.answering = false
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        model.setUseFindsFolder(true)
        lidarr.answering = true
        _ = await model.lidarrAudit()   // reads the roots, and finds the iPhone's set-up
        try model.confirmFindsRoot("/music/samples")
        model.chooseRoot("/music/library")
        try await chooseSamplesLibrary(model)
        #expect(!model.changesAllowed)
        #expect(model.findsStatus == .on, "found by reads: Finds is set up here without Set up being run")
        #expect(model.setUpChecklist?.left == [.allowChanges])
        #expect(lidarrWrites(pad).isEmpty)
        model.lidarrSetup?.fastStartProfileId = nil   // as before any read found it
        #expect(model.findsStatus == .needsSetUpAgain, "not finished until this device knows them")
    }

    /// M3: Set Up (and its Try Again) can run only with changes allowed and Lidarr read here; a failure never enables it.
    @Test func setUpRunsOnlyWithChangesAllowed() async throws {
        let cloud = InMemoryKeychain.Cloud(), lidarr = SharedFakeLidarr()
        let (phone, _, snapshot) = try await phone(cloud, lidarr)
        lidarr.removeTag("magpie-find")
        let (pad, model) = try await pad(cloud, snapshot, lidarr)
        defer { phone.clean(); pad.clean() }
        #expect(!model.setUpCanRun, "changes off")
        guard case .failed = await model.setUpMagpieInLidarr() else { Issue.record("expected a failure"); return }
        #expect(!model.setUpCanRun, "a failure with changes off doesn't enable Try Again")
        await model.setChangesAllowed(true)
        #expect(model.setUpCanRun)
        lidarr.answering = false
        _ = await model.lidarrAudit()
        #expect(!model.setUpCanRun, "Lidarr not read here: it waits")
    }

    /// M1: the checklist's own row is titled "Folder" (its step already says "New music goes to"); VoiceOver hears it whole.
    @Test func theChecklistsRootRowIsNotTitledTwice() {
        #expect(NewMusicRootControl.checklistTitle == "Folder")
        #expect(NewMusicRootControl.fullTitle == "New music goes to")
        #expect(FinishSettingUpCopy.title(.newMusicRoot) == NewMusicRootControl.fullTitle)
    }

    /// No Lidarr, or Aurral only: no checklist (Home's card opens Connect, or steps aside).
    @Test func noChecklistWithoutALidarr() async throws {
        let device = SharingDevice()
        stubNavidrome(device)
        defer { device.clean() }
        let model = device.makeModel()
        try await model.signIn(urls: [SharingDevice.home], username: "jordan", password: "navidrome-pw")
        #expect(model.setUpChecklist == nil)
        #expect(model.homeShowsFinishSettingUp, "Connect is the step, from the card")
    }
}
