import Foundation
import MagpieCore
import MagpieTestSupport
import MagpieTransfer
import NavidromeKit
import Testing
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":true,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
"""#.utf8)
private let home = URL(string: "http://nas.local:4533")!
private let phoneInstall = "22222222-2222-4222-8222-222222222222"
private let padInstall = "33333333-3333-4333-8333-333333333333"

/// Round 33 S1 (owner, 2026-12-08: "a button to allow you to forcibly sync the settings on your current device to replace
/// any others, or to synchronise with whatever is currently uploaded there"; controller ruling R1): Settings › Your
/// settings › "Replace iCloud's settings with this iPhone's" publishes this install's snapshot at once and takes every
/// other device's out of iCloud (turning sharing on when it was off); "Use the settings in iCloud" opens the newest
/// usable snapshot in the offer sheet; both are hidden when they can't work (D500–D503). Never real iCloud: a
/// `FakeSettingsCloud` is injected.
@MainActor @Suite(.serialized) final class TransferReplaceAppTests {
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "TransferReplaceAppTests.\(UUID().uuidString)")!
    let gateSuite = "TransferReplaceAppTests.gate.\(UUID().uuidString)"
    let transport = HostSwitchTransport()
    let cloud = FakeSettingsCloud()
    let sleeper = TransferSleeper()
    let offerSleeper = TransferSleeper()

    init() {
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok)
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
    }

    deinit { store.clear() }

    func makeModel() -> AppModel {
        AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(), matchIndexDirectory: nil,
                 dataDirectory: nil, gateDefaultsSuite: gateSuite, transport: transport, probeTransport: transport,
                 engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false)
    }

    func makeTransfer(_ model: AppModel, device: SnapshotDevice = .iPad) -> SettingsTransfer {
        let sleeper = self.sleeper, offerSleeper = self.offerSleeper
        return SettingsTransfer(model: model, cloud: cloud, sleep: { try await sleeper.sleep($0) },
                                offerSleep: { try await offerSleeper.sleep($0) }, device: device,
                                appliesCarPlay: false, vendor: "vendor-a")
    }

    func signIn(_ model: AppModel) async throws {
        try await model.signIn(urls: [home], username: "jordan", password: "pw")
    }

    func put(_ device: SnapshotDevice, at seconds: TimeInterval, installId: String) {
        var body = SettingsSnapshot()
        body.character = "immersive"
        cloud.put(SnapshotRecord(at: Date(timeIntervalSince1970: seconds), device: device, body: body), installId: installId)
    }

    /// A snapshot from a newer Magpie (a later scheme's key), the newest in the store.
    func putNewer(at seconds: TimeInterval) throws {
        let data = try #require(SnapshotRecord(at: Date(timeIntervalSince1970: seconds), device: .iPhone,
                                               body: SettingsSnapshot()).encoded())
        cloud.setData(data, forKey: "v2.settings.44444444-4444-4444-8444-444444444444")
    }

    func ownRecord(_ transfer: SettingsTransfer) -> SnapshotRecord? { cloud.record(installId: transfer.installId) }

    // MARK: - Replace

    /// R1: Replace publishes this install's snapshot now (no quiet time), with the settings as they are this moment,
    /// takes every other snapshot out of iCloud (a newer Magpie's too) and asks the store to exchange after the writes.
    @Test func replacePublishesNowAndRemovesEveryOther() async throws {
        let model = makeModel()
        try await signIn(model)
        put(.iPhone, at: 100, installId: phoneInstall)
        put(.iPad, at: 200, installId: padInstall)
        try putNewer(at: 300)
        let transfer = makeTransfer(model)
        transfer.start()
        #expect(await eventually { self.sleeper.pending == 1 }, "C1's publish waits the quiet time")
        await transfer.refreshListed()
        #expect(transfer.listed.count == 3)
        #expect(transfer.canReplaceICloud)
        #expect(!transfer.replaceTurnsSharingOn)
        model.updatePreferences { $0.playback.wifi = .aacHigh }

        #expect(await transfer.replaceICloud())
        #expect(cloud.keys() == ["v1.settings.\(transfer.installId)"], "iCloud holds this device's settings only")
        #expect(ownRecord(transfer)?.device == .iPad)
        #expect(ownRecord(transfer)?.body.playback.wifi == .aacHigh, "the settings as they are now")
        #expect(transfer.listed.isEmpty)
        #expect(transfer.inICloud == .nothing)
        #expect(cloud.writesAtLastSynchronize == cloud.writes.count, "synchronize() comes after every write")
        #expect(await eventually { self.sleeper.pending == 0 }, "nothing waits the quiet time any more")
        // Nothing more is published for the same settings.
        let writes = cloud.writes.count
        transfer.flush()
        #expect(cloud.writes.count == writes)
    }

    /// R1: with sharing off, the confirmation says Replace turns it on, and confirming does (the account's key is
    /// derived for it: sharing off never derived one).
    @Test func replaceWithSharingOffTurnsItOn() async throws {
        let model = makeModel()
        try await signIn(model)
        put(.iPhone, at: 100, installId: phoneInstall)
        let transfer = makeTransfer(model)
        transfer.isSharing = false
        transfer.start()
        #expect(await eventually { transfer.changesSeen > 0 })
        #expect(transfer.canReplaceICloud, "shown while sharing is off")
        #expect(transfer.replaceTurnsSharingOn)
        #expect(TransferCopy.replaceMessage(.iPad, turnsSharingOn: true).hasSuffix(
            "This turns on Share my settings through iCloud."))
        #expect(cloud.writes.allSatisfy { $0.data == nil }, "only the withdrawal when sharing went off")

        #expect(await transfer.replaceICloud())
        #expect(transfer.isSharing)
        #expect(defaults.object(forKey: SettingsTransfer.shareKey) as? Bool == true)
        #expect(cloud.keys() == ["v1.settings.\(transfer.installId)"])
        #expect(ownRecord(transfer)?.body.account != nil, "the account's choices go with it")
        #expect(cloud.writesAtLastSynchronize == cloud.writes.count)
        #expect(await eventually { self.sleeper.pending == 0 })
        #expect(!transfer.replaceTurnsSharingOn)
    }

    /// R1: signed out there is nothing to publish: Replace is hidden and does nothing (sharing stays as it was).
    @Test func replaceHiddenAndInertSignedOut() async throws {
        let model = makeModel()
        put(.iPhone, at: 100, installId: phoneInstall)
        let transfer = makeTransfer(model)
        transfer.isSharing = false
        transfer.start()
        #expect(!transfer.canReplaceICloud)
        let writes = cloud.writes.count   // turning sharing off withdrew this install's key
        #expect(!(await transfer.replaceICloud()))
        #expect(!transfer.isSharing)
        #expect(cloud.writes.count == writes)
        #expect(cloud.keys() == ["v1.settings.\(phoneInstall)"])
    }

    // MARK: - Use the settings in iCloud

    /// R1: hidden when no other device's snapshot is listed (the none line says so).
    @Test func useICloudHiddenWhenNoneListed() async throws {
        let model = makeModel()
        try await signIn(model)
        let transfer = makeTransfer(model)
        await transfer.refreshListed()
        #expect(transfer.listed.isEmpty)
        #expect(transfer.inICloud == .nothing)
        let syncs = cloud.synchronizeCount
        #expect(await transfer.newestInICloud() == nil)
        #expect(cloud.synchronizeCount > syncs, "asks the store to catch up first")
    }

    /// R1: the newest usable snapshot (SnapshotShelf.newest's rule), passing over a newer Magpie's; only a newer
    /// Magpie's listed: says so instead.
    @Test func useICloudOpensTheNewestUsable() async throws {
        let model = makeModel()
        try await signIn(model)
        put(.iPad, at: 100, installId: padInstall)
        put(.iPhone, at: 200, installId: phoneInstall)
        try putNewer(at: 300)
        let transfer = makeTransfer(model)
        await transfer.refreshListed()
        let newest = try #require(SnapshotShelf(cloud: cloud).newest(excluding: transfer.installId))
        #expect(newest.device == .iPhone)
        #expect(transfer.inICloud == .newest(newest))
        #expect(await transfer.newestInICloud() == newest)

        // One that arrives after the list was read is found when the button is pressed.
        put(.iPad, at: 400, installId: padInstall)
        let latest = try #require(await transfer.newestInICloud())
        #expect(latest.device == .iPad && latest.at == Date(timeIntervalSince1970: 400))
        #expect(transfer.inICloud == .newest(latest))

        // Only a newer Magpie's.
        cloud.setData(nil, forKey: "v1.settings.\(padInstall)")
        cloud.setData(nil, forKey: "v1.settings.\(phoneInstall)")
        await transfer.refreshListed()
        #expect(transfer.inICloud == .newerOnly)
        #expect(await transfer.newestInICloud() == nil)
    }

    /// Applying the one it opens is C1's apply (the offer sheet's Use Settings).
    @Test func useICloudAppliesThroughTheOfferSheet() async throws {
        let model = makeModel()
        try await signIn(model)
        put(.iPhone, at: 200, installId: phoneInstall)
        let transfer = makeTransfer(model)
        let entry = try #require(await transfer.newestInICloud())
        #expect(model.theme.character != .immersive)
        await transfer.apply(entry)
        #expect(model.theme.character == .immersive)
        #expect(cloud.writes.isEmpty, "copying writes nothing to iCloud")
    }

    // MARK: - Fix round 1

    /// M1: C1's derivation for this account still on its way when Replace keeps its own key bails at its guard: the key
    /// Replace published stays, and nothing is published again after the quiet time.
    @Test func replaceKeyWinsOverAPendingDerivation() async throws {
        let model = makeModel()
        try await signIn(model)
        let scope = try #require(model.navidromeScope)
        let transfer = makeTransfer(model)
        transfer.isSharing = false   // no key derived yet
        transfer.start()
        #expect(await eventually { transfer.changesSeen > 0 })
        #expect(transfer.accountKey == nil)
        transfer.deriving = scope   // C1's derivation, on its way
        #expect(await transfer.replaceICloud())
        #expect(transfer.deriving == nil, "C1's derivation for this account bails at its guard when it lands")
        let published = try #require(ownRecord(transfer)?.body.account?.key)
        #expect(transfer.accountKey?.scope == scope && transfer.accountKey?.key == published)
        transfer.settingsMayHaveChanged()
        #expect(sleeper.pending == 0, "nothing to publish again")
    }

    /// M6: a sign-out while Replace's key is derived writes nothing and leaves sharing as it was.
    @Test func signOutDuringReplaceWritesNothing() async throws {
        let model = makeModel()
        try await signIn(model)
        put(.iPhone, at: 100, installId: phoneInstall)
        let transfer = makeTransfer(model)
        transfer.isSharing = false
        transfer.start()
        #expect(await eventually { transfer.changesSeen > 0 })
        let writes = cloud.writes.count
        transfer.replaceKeyDerived = { model.signOut() }
        #expect(!(await transfer.replaceICloud()))
        #expect(!transfer.isSharing)
        #expect(cloud.writes.count == writes)
        #expect(cloud.keys() == ["v1.settings.\(phoneInstall)"])
        #expect(transfer.accountKey == nil)
    }

    /// M6: a change of account while Replace's key is derived writes nothing, and the old account's key isn't kept.
    @Test func accountChangeDuringReplaceWritesNothing() async throws {
        let model = makeModel()
        try await signIn(model)
        let first = try #require(model.navidromeScope)
        put(.iPhone, at: 100, installId: phoneInstall)
        let transfer = makeTransfer(model)
        transfer.isSharing = false
        transfer.start()
        #expect(await eventually { transfer.changesSeen > 0 })
        let writes = cloud.writes.count
        transfer.replaceKeyDerived = {
            model.signOut()
            try? await model.signIn(urls: [URL(string: "http://nas.local:4600")!], username: "jordan", password: "pw")
        }
        #expect(!(await transfer.replaceICloud()))
        #expect(model.navidromeScope != nil && model.navidromeScope != first, "signed in to another account")
        #expect(!transfer.isSharing)
        #expect(cloud.writes.count == writes)
        #expect(cloud.keys() == ["v1.settings.\(phoneInstall)"])
        #expect(transfer.accountKey?.scope != first)
    }

    /// M2, M6: the over-the-cap guard is defensive only. The settings are bounded far below the record's 256 KB cap
    /// (genres normalise to 64 hidden names of at most 100 characters, and so on), so even 300 KB of hidden genres
    /// publish and Replace removes the others. The cap itself is pinned by `SettingsSnapshotTests` (an over-cap record
    /// encodes to nil, so `SnapshotShelf.publish` writes nothing and Replace stops before removing anything).
    @Test func settingsNeverReachTheCap() async throws {
        let model = makeModel()
        try await signIn(model)
        put(.iPhone, at: 100, installId: phoneInstall)
        let names = (0..<1_000).map { "genre-\($0)-" + String(repeating: "x", count: 300) }
        model.updatePreferences { $0.genres.hidden = .init(names) }
        let transfer = makeTransfer(model)
        transfer.isSharing = false
        transfer.start()
        #expect(await eventually { transfer.changesSeen > 0 })
        #expect(await transfer.replaceICloud())
        let data = try #require(cloud.data(forKey: "v1.settings.\(transfer.installId)"))
        #expect(data.count < SnapshotRecord.maxBytes / 4, "\(data.count) bytes")
        #expect(cloud.keys() == ["v1.settings.\(transfer.installId)"])
    }

    /// M3, M4: the outcome line shows only while sharing and the listing are as they were when Replace ended.
    @Test func outcomeLineNeverOutlivesTheTruth() throws {
        put(.iPhone, at: 100, installId: phoneInstall)
        let entry = try #require(SnapshotShelf(cloud: cloud).entries(excluding: padInstall).first)
        let done = ICloudSettingsActions.Outcome(replaced: true, sharing: true, listed: [])
        #expect(ICloudSettingsActions.Outcome.shown(done, sharing: true, listed: []) == done)
        #expect(ICloudSettingsActions.Outcome.shown(done, sharing: false, listed: []) == nil, "sharing turned off")
        #expect(ICloudSettingsActions.Outcome.shown(done, sharing: true, listed: [entry]) == nil, "another device published")
        #expect(ICloudSettingsActions.Outcome.shown(nil, sharing: true, listed: []) == nil)
        let failed = ICloudSettingsActions.Outcome(replaced: false, sharing: true, listed: [entry.id])
        #expect(ICloudSettingsActions.Outcome.shown(failed, sharing: true, listed: [entry]) == failed)
        #expect(TransferCopy.replaceFailed == "Couldn\u{2019}t replace iCloud\u{2019}s settings. Try again in a moment.")
        #expect(ICloudSettingsActions.replaceFailedIdentifier == "settings-replace-failed")
    }

    // MARK: - Words

    /// R1's words, the device named through DeviceCopy.
    @Test func replaceAndUseCopy() {
        #expect(TransferCopy.replaceTitle(.iPhone) == "Replace iCloud\u{2019}s settings with this iPhone\u{2019}s")
        #expect(TransferCopy.replaceTitle(.iPad) == "Replace iCloud\u{2019}s settings with this iPad\u{2019}s")
        #expect(TransferCopy.replaceConfirmTitle(.iPad) == "Replace iCloud\u{2019}s settings with this iPad\u{2019}s?")
        #expect(TransferCopy.replaceMessage(.iPhone, turnsSharingOn: false)
            == "Settings from your other devices leave iCloud, and this iPhone\u{2019}s take their place. "
            + "Your other devices stay as they are until you copy settings there.")
        #expect(TransferCopy.replaceMessage(.iPhone, turnsSharingOn: true)
            == TransferCopy.replaceMessage(.iPhone, turnsSharingOn: false) + " This turns on Share my settings through iCloud.")
        #expect(TransferCopy.replaceConfirm == "Replace")
        #expect(TransferCopy.replaced(.iPad) == "iCloud now has this iPad\u{2019}s settings.")
        #expect(TransferCopy.useICloud == "Use the settings in iCloud")
        #expect(ICloudSettingsActions.replaceIdentifier == "settings-replace-icloud")
        #expect(ICloudSettingsActions.useIdentifier == "settings-use-icloud")
        #expect(ICloudSettingsActions.newerIdentifier == "settings-use-icloud-newer")
    }
}
