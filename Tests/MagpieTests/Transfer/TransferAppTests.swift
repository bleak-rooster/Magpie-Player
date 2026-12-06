import Foundation
import LidarrKit
import MagpieCore
import MagpieTestSupport
import MagpieTransfer
import NavidromeKit
import Requests
import Search
import Synchronization
import SwiftUI
import Testing
import UIKit
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":true,"name":"Jordan","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
"""#.utf8)
private let home = URL(string: "http://nas.local:4533")!
private let otherInstall = "22222222-2222-4222-8222-222222222222"

/// A debounce sleep the test lets go of by hand (no real waiting): each `sleep` waits until `fire()`, and a cancelled
/// one throws at once.
final class TransferSleeper: Sendable {
    private struct State {
        var waiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
        var requested: [Duration] = []
    }
    private let state = Mutex(State())

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                let cancelled = state.withLock { s -> Bool in
                    if Task.isCancelled { return true }
                    s.waiters[id] = c
                    s.requested.append(duration)
                    return false
                }
                if cancelled { c.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            state.withLock { $0.waiters.removeValue(forKey: id) }?.resume(throwing: CancellationError())
        }
    }

    var pending: Int { state.withLock { $0.waiters.count } }
    var requested: [Duration] { state.withLock { $0.requested } }

    func fire() {
        let all = state.withLock { s in
            defer { s.waiters = [:] }
            return Array(s.waiters.values)
        }
        all.forEach { $0.resume() }
    }
}

/// Round 32 C1 (owner, 2026-12-06): the settings transfer in the app (plan §7): publishing while sharing is on
/// (debounced 5 s, flushed on going to the background), the offer once right after the first sign-in, and applying a
/// snapshot, which replaces those settings and never touches downloads, offline mode, consent or Allow changes
/// (D429–D435). Never real iCloud: a `FakeSettingsCloud` is injected.
@MainActor @Suite(.serialized) final class TransferAppTests {
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let defaults = UserDefaults(suiteName: "TransferAppTests.\(UUID().uuidString)")!
    let gateSuite = "TransferAppTests.gate.\(UUID().uuidString)"
    let transport = HostSwitchTransport()
    let cloud = FakeSettingsCloud()
    let sleeper = TransferSleeper()
    /// Fix round 1: the minute the first sign-in's offer waits for iCloud, let go of by hand.
    let offerSleeper = TransferSleeper()

    init() {
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok)
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
    }

    deinit { store.clear() }

    func makeModel(tokens: MemoryTokenStore = MemoryTokenStore(), lidarr: MemoryLidarrStore = MemoryLidarrStore()) -> AppModel {
        AppModel(store: store, lidarrStore: lidarr, tokenStore: tokens, matchIndexDirectory: nil, dataDirectory: nil,
                 gateDefaultsSuite: gateSuite, transport: transport, probeTransport: transport,
                 engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false)
    }

    func makeTransfer(_ model: AppModel, device: SnapshotDevice = .iPad, carPlay: Bool = false) -> SettingsTransfer {
        let sleeper = self.sleeper, offerSleeper = self.offerSleeper
        return SettingsTransfer(model: model, cloud: cloud, sleep: { try await sleeper.sleep($0) },
                                offerSleep: { try await offerSleeper.sleep($0) }, device: device,
                                appliesCarPlay: carPlay, vendor: "vendor-a")
    }

    func signIn(_ model: AppModel, password: String = "pw") async throws {
        try await model.signIn(urls: [home], username: "jordan", password: password)
    }

    /// Another device's snapshot: every listed choice away from this device's, and the account's choices for `scope`.
    func phoneSnapshot(accountScope: String?) -> SettingsSnapshot {
        var s = SettingsSnapshot()
        s.playback.wifi = .aacHigh
        s.playback.cellular = .opusLow
        s.playback.swipeLeft = .favourite
        s.layout.albumCovers = .small
        s.layout.homeFlowsOrder = .alphabetical
        s.layout.showsRecentlyAdded = false
        s.genres.mode = .all
        s.genres.hidden = ["polka"]
        s.scrobbling.viaListenBrainz = true
        s.carPlay.flowsWithPlaylists = true
        s.character = "immersive"
        s.accent = "tangerine"
        s.countPlays = false
        s.automixLength = Automix.Length.allCases.last?.rawValue
        s.automixVariety = Automix.Variety.allCases.last?.rawValue
        s.findLyricsOnline = true
        s.addWithMyDefaults = false
        s.whenYouAdd = (try? JSONEncoder().encode(DownloadChoices(what: .thisAlbum, quality: .smaller))).map { String(decoding: $0, as: UTF8.self) }
        s.stallLimit = StallLimit.tenMinutes.seconds
        s.account = accountScope.map {
            AccountChoices(key: SnapshotAccountKey(accountScope: $0), playlistShow: "yours", everyonesFlows: true,
                           aurralPlaylists: "inBoth", hiddenDiscoverPlaylists: ["pl-9"], mainLibrary: nil, findsLibrary: 7)
        }
        return SettingsSnapshot(playback: s.playback, layout: s.layout, genres: s.genres, scrobbling: s.scrobbling,
                                carPlay: s.carPlay, character: s.character, accent: s.accent, countPlays: s.countPlays,
                                automixLength: s.automixLength, automixVariety: s.automixVariety,
                                findLyricsOnline: s.findLyricsOnline, addWithMyDefaults: s.addWithMyDefaults,
                                whenYouAdd: s.whenYouAdd, stallLimit: s.stallLimit, account: s.account)
    }

    func putPhone(_ snapshot: SettingsSnapshot, at seconds: TimeInterval = 1_765_000_000) {
        cloud.put(SnapshotRecord(at: Date(timeIntervalSince1970: seconds), device: .iPhone, body: snapshot),
                  installId: otherInstall)
    }

    func ownRecord(_ transfer: SettingsTransfer) -> SnapshotRecord? { cloud.record(installId: transfer.installId) }

    // MARK: - Review focus

    /// §7.1: a change is published once the settings have been quiet for 5 s; changes in between restart the wait and
    /// make one publish; a write that changes no transferred setting doesn't.
    @Test func publishesOnChangeDebounced() async throws {
        let model = makeModel()
        try await signIn(model)
        let transfer = makeTransfer(model)
        transfer.start()
        // Nothing of this install in the cloud yet: the first publish waits the quiet time too.
        #expect(await eventually { self.sleeper.pending == 1 })
        #expect(sleeper.requested == [.seconds(5)])
        #expect(cloud.writes.isEmpty)
        sleeper.fire()
        #expect(await eventually { self.cloud.writes.count == 1 })
        #expect(ownRecord(transfer)?.device == .iPad)

        model.updatePreferences { $0.playback.wifi = .aacHigh }
        #expect(await eventually { self.sleeper.pending == 1 && self.sleeper.requested.count == 2 })
        model.setCharacter(.immersive)
        #expect(await eventually { self.sleeper.requested.count == 3 && self.sleeper.pending == 1 }, "the wait starts again")
        #expect(cloud.writes.count == 1, "nothing is published while the settings keep changing")
        sleeper.fire()
        #expect(await eventually { self.cloud.writes.count == 2 })
        #expect(ownRecord(transfer)?.body.playback.wifi == .aacHigh)
        #expect(ownRecord(transfer)?.body.character == "immersive")

        // A write that changes nothing transferred starts no wait.
        let seen = transfer.changesSeen
        defaults.set(42, forKey: "magpie.somethingElse")
        #expect(await eventually { transfer.changesSeen > seen })
        #expect(sleeper.pending == 0 && sleeper.requested.count == 3)
        #expect(cloud.writes.count == 2)
    }

    /// §7.1: once, right after the first sign-in, and only for another device's snapshot.
    @Test func offerShownOnceAfterFirstSignIn() async throws {
        putPhone(phoneSnapshot(accountScope: nil))
        let model = makeModel()
        let transfer = makeTransfer(model)
        transfer.start()
        #expect(transfer.offer == nil, "signed out: nothing offered")
        try await signIn(model)
        #expect(await eventually { transfer.offer != nil })
        #expect(transfer.offer?.entry.device == .iPhone)
        #expect(transfer.offer?.entry.at == Date(timeIntervalSince1970: 1_765_000_000))
        transfer.dismissOffer()
        #expect(transfer.offer == nil)
        // Signing out and in again offers nothing more (Settings › Your settings copies whenever you like).
        let seen = transfer.sessionChangesSeen
        model.signOut()
        try await signIn(model)
        #expect(await eventually { transfer.sessionChangesSeen > seen && transfer.seesSignedIn })
        #expect(transfer.offer == nil)
    }

    /// An install already signed in when the transfer starts (an update from an earlier build) is never offered.
    @Test func noOfferWhenAlreadySignedInAtLaunch() async throws {
        putPhone(phoneSnapshot(accountScope: nil))
        let model = makeModel()
        try await signIn(model)
        let transfer = makeTransfer(model)
        transfer.start()
        model.signOut()
        let seen = transfer.sessionChangesSeen
        try await signIn(model)
        #expect(await eventually { transfer.sessionChangesSeen > seen && transfer.seesSignedIn })
        #expect(transfer.offer == nil)
    }

    /// This install's own snapshot is never offered back to it.
    @Test func ownSnapshotIsNeverOffered() async throws {
        let model = makeModel()
        let transfer = makeTransfer(model)
        cloud.put(SnapshotRecord(at: Date(), device: .iPad, body: phoneSnapshot(accountScope: nil)), installId: transfer.installId)
        transfer.start()
        let seen = transfer.sessionChangesSeen
        try await signIn(model)
        #expect(await eventually { transfer.sessionChangesSeen > seen && transfer.seesSignedIn })
        #expect(transfer.offer == nil)
        #expect(transfer.entries().isEmpty)
    }

    /// PD20, PD23, §7.3: applying replaces the listed settings, and leaves downloads, offline mode, plain-http consent,
    /// Allow changes and the library source exactly as they were; nothing is sent to any server.
    @Test func applyReplacesAndTouchesNoSwitch() async throws {
        let model = makeModel()
        try await signIn(model)
        let scope = try #require(model.navidromeScope)
        // This device's own per-device state.
        model.updatePreferences {
            $0.downloads.downloadsLimit = .gb20
            $0.downloads.offlineMode = .off
            $0.downloads.keepFavourites = true
        }
        let downloads = model.preferences.downloads
        defaults.set(["http://music.example"], forKey: PlainHTTPConsent.key)
        defaults.set("navidrome", forKey: AppModel.librarySourceKeyPrefix + scope)
        let gate = try #require(UserDefaults(suiteName: gateSuite))
        gate.set(true, forKey: LidarrWriteGate.enabledKey(scope: "lidarr-scope"))
        gate.set(true, forKey: LidarrWriteGate.monitoringChangesKey(scope: "lidarr-scope"))
        model.setCharacter(.classic)
        model.newMusic.withMyDefaults = true
        let gateBefore = gate.dictionaryRepresentation().filter { $0.key.hasPrefix("magpie") || $0.key.contains("Lidarr") }
        let before = defaults.dictionaryRepresentation()
        let requestsBefore = transport.inner.requests.count

        let snapshot = phoneSnapshot(accountScope: scope)
        putPhone(snapshot)
        let transfer = makeTransfer(model, device: .iPad, carPlay: false)
        let entry = try #require(transfer.entries().first)
        await transfer.apply(entry)

        // Replaced.
        #expect(model.preferences.playback == snapshot.playback)
        #expect(model.preferences.layout == snapshot.layout)
        #expect(model.preferences.genres == snapshot.genres)
        #expect(model.preferences.scrobbling == snapshot.scrobbling)
        #expect(model.theme.character == .immersive && model.theme.accent == .tangerine)
        #expect(!model.countPlays)
        #expect(model.automixLength.rawValue == snapshot.automixLength)
        #expect(model.automixVariety.rawValue == snapshot.automixVariety)
        #expect(model.lyricsKeeper.findOnline)
        #expect(!model.newMusic.withMyDefaults)
        #expect(model.newMusic.whenYouAdd == DownloadChoices(what: .thisAlbum, quality: .smaller))
        #expect(model.stallLimit == .tenMinutes)
        // The account's choices (same account).
        #expect(model.playlistShow == .yours)
        #expect(model.showEveryonesFlows)
        #expect(model.aurralPlaylistPlacement == .inBoth)
        #expect(defaults.object(forKey: AppModel.findsLibraryKey(scope)) as? Int == 7)
        // CarPlay's choices only on an iPhone.
        #expect(!model.preferences.carPlay.flowsWithPlaylists)

        // Untouched.
        #expect(model.preferences.downloads == downloads)
        #expect(defaults.stringArray(forKey: PlainHTTPConsent.key) == ["http://music.example"])
        #expect(defaults.string(forKey: AppModel.librarySourceKeyPrefix + scope) == "navidrome")
        #expect(gate.dictionaryRepresentation().filter { $0.key.hasPrefix("magpie") || $0.key.contains("Lidarr") }.keys.sorted()
                == gateBefore.keys.sorted())
        #expect(gate.bool(forKey: LidarrWriteGate.enabledKey(scope: "lidarr-scope")))
        // Applying writes to no server: anything sent since is a read (the Finds library, now known, is read as usual).
        let sent = transport.inner.requests.dropFirst(requestsBefore)
        #expect(sent.allSatisfy { ($0.httpMethod ?? "GET") == "GET" }, "applying writes nothing: \(sent.map { $0.httpMethod ?? "" })")
        // Only the transferred keys changed.
        let after = defaults.dictionaryRepresentation()
        func same(_ a: Any?, _ b: Any?) -> Bool {
            switch (a, b) {
            case (nil, nil): true
            case let (a?, b?): (a as AnyObject).isEqual(b)
            default: false
            }
        }
        let allowed = SettingsSnapshot.Keys.appWide.union([
            AppModel.playlistShowKey(scope), AppModel.showEveryonesFlowsKeyPrefix + scope,
            AppModel.aurralPlaylistPlacementKeyPrefix + scope, AppModel.discoverHiddenPlaylistsKey(scope),
            AppModel.findsLibraryKey(scope), SettingsTransfer.installKey,
        ])
        let changed = Set(after.keys).union(before.keys).filter { !same(after[$0], before[$0]) }
        #expect(changed.isSubset(of: allowed), "touched \(changed.subtracting(allowed).sorted())")
    }

    /// Off: nothing is published, and this install's snapshot is taken out of iCloud. On again: published after the
    /// quiet time. On by default.
    @Test func sharingOffPublishesNothing() async throws {
        let model = makeModel()
        try await signIn(model)
        let transfer = makeTransfer(model)
        #expect(transfer.isSharing, "Share my settings through iCloud is on by default")
        transfer.start()
        #expect(await eventually { self.sleeper.pending == 1 })
        sleeper.fire()
        #expect(await eventually { self.ownRecord(transfer) != nil })

        transfer.isSharing = false
        #expect(ownRecord(transfer) == nil, "this install's snapshot is withdrawn")
        #expect(defaults.object(forKey: SettingsTransfer.shareKey) as? Bool == false)
        let writes = cloud.writes.count
        let seen = transfer.changesSeen
        model.updatePreferences { $0.playback.cellular = .mp3Low }
        #expect(await eventually { transfer.changesSeen > seen })
        #expect(sleeper.pending == 0)
        transfer.flush()   // going to the background
        #expect(cloud.writes.count == writes, "nothing published while sharing is off")

        transfer.isSharing = true
        #expect(await eventually { self.sleeper.pending == 1 })
        sleeper.fire()
        #expect(await eventually { self.ownRecord(transfer)?.body.playback.cellular == .mp3Low })
    }

    // MARK: - More

    /// §7.1: going to the background publishes a waiting change at once.
    @Test func flushOnBackgroundPublishesAtOnce() async throws {
        let model = makeModel()
        try await signIn(model)
        let transfer = makeTransfer(model)
        transfer.start()
        #expect(await eventually { self.sleeper.pending == 1 })
        transfer.flush()
        #expect(ownRecord(transfer) != nil)
        #expect(await eventually { self.sleeper.pending == 0 }, "the wait is cancelled")
        // Nothing changed since: a second flush writes nothing.
        let writes = cloud.writes.count
        transfer.flush()
        #expect(cloud.writes.count == writes)
    }

    /// Signed out, nothing is published (the account's choices would be lost) (D432).
    @Test func signedOutPublishesNothing() async throws {
        let model = makeModel()
        let transfer = makeTransfer(model)
        transfer.start()
        let seen = transfer.changesSeen
        model.updatePreferences { $0.playback.cellular = .mp3Low }
        #expect(await eventually { transfer.changesSeen > seen })
        transfer.flush()
        #expect(sleeper.pending == 0 && cloud.writes.isEmpty)
    }

    /// PD20: another account's choices never apply; the app-wide ones still do.
    @Test func accountChoicesApplyOnlyOnSameAccount() async throws {
        let model = makeModel()
        try await signIn(model)
        let scope = try #require(model.navidromeScope)
        putPhone(phoneSnapshot(accountScope: "another-account"))
        let transfer = makeTransfer(model)
        await transfer.apply(try #require(transfer.entries().first))
        #expect(model.playlistShow == .all)
        #expect(!model.showEveryonesFlows)
        #expect(defaults.object(forKey: AppModel.findsLibraryKey(scope)) == nil)
        #expect(model.preferences.playback.wifi == .aacHigh)
    }

    /// CarPlay's choices apply on an iPhone.
    @Test func carPlayChoicesApplyOnAnIPhone() async throws {
        let model = makeModel()
        try await signIn(model)
        putPhone(phoneSnapshot(accountScope: nil))
        let transfer = makeTransfer(model, device: .iPhone, carPlay: true)
        await transfer.apply(try #require(transfer.entries().first))
        #expect(model.preferences.carPlay.flowsWithPlaylists)
    }

    /// §7.3 in the app: the snapshot of a signed-in app with a Lidarr key and a ListenBrainz token holds none of them.
    @Test func snapshotFromASignedInAppCarriesNoSecret() async throws {
        let lidarr = MemoryLidarrStore()
        try lidarr.save(LidarrConnection(base: URL(string: "http://nas.local:8686")!, apiKey: "test-key"))
        let model = makeModel(tokens: MemoryTokenStore("test-token"), lidarr: lidarr)
        try await signIn(model, password: "test-password")
        model.updatePreferences { $0.genres.groupNames = ["g": "Late night"] }
        let snapshot = model.settingsSnapshot(accountKey: SnapshotAccountKey(accountScope: try #require(model.navidromeScope)))
        #expect(snapshot.account != nil)
        let data = try #require(SnapshotRecord(at: Date(), device: .iPhone, body: snapshot).encoded())
        let text = String(decoding: data, as: UTF8.self)
        for secret in ["://", "@", "test-password", "test-key", "test-token", "jordan", "nas.local", "jwt", "\"tok\""] {
            #expect(!text.contains(secret), "\(secret) leaked into the snapshot")
        }
    }

    /// The package's keys are the app's own (a renamed key would silently stop transferring).
    @Test func snapshotKeysAreTheAppsKeys() {
        #expect(SettingsSnapshot.Keys.character == AppModel.characterKey)
        #expect(SettingsSnapshot.Keys.accent == AppModel.accentKey)
        #expect(SettingsSnapshot.Keys.countPlays == AppModel.countPlaysKey)
        #expect(SettingsSnapshot.Keys.automixLength == AppModel.automixLengthKey)
        #expect(SettingsSnapshot.Keys.automixVariety == AppModel.automixVarietyKey)
        #expect(SettingsSnapshot.Keys.findLyricsOnline == LyricsKeeper.findOnlineKey)
        #expect(SettingsSnapshot.Keys.addWithMyDefaults == NewMusicSettings.withMyDefaultsKey)
        #expect(SettingsSnapshot.Keys.whenYouAdd == NewMusicSettings.whenYouAddKey)
        #expect(SettingsSnapshot.Keys.stallLimit == AppModel.stallLimitKey)
    }

    /// Hosted and UI tests, and `-MagpieSettingsCloudFake YES`, never reach iCloud.
    @Test func testsNeverReachICloud() {
        #expect(SettingsTransfer.cloudChoice(environment: ["XCTestConfigurationFilePath": "/x"], arguments: nil) == .memory)
        #expect(SettingsTransfer.cloudChoice(environment: [:], arguments: "YES") == .memory)
        #expect(SettingsTransfer.cloudChoice(environment: [:], arguments: nil, uiTesting: true) == .memory)
        #expect(SettingsTransfer.cloudChoice(environment: [:], arguments: nil) == .iCloud)
        // By name: the test bundle links its own copy of MagpieTransfer, so `is` compares two different classes.
        #expect(String(reflecting: type(of: SettingsTransfer.shared.cloud)) == "MagpieTransfer.MemorySettingsCloud",
                "the test host's own transfer is in memory")
    }

    /// One install id per install; a backup restored onto another device makes a new one (so two devices never share a
    /// key).
    @Test func installIdIsPerDevice() {
        let d = UserDefaults(suiteName: "TransferAppTests.install.\(UUID().uuidString)")!
        let first = SettingsTransfer.installId(defaults: d, vendor: "vendor-a")
        #expect(SnapshotShelf.key(installId: first) != nil)
        #expect(SettingsTransfer.installId(defaults: d, vendor: "vendor-a") == first)
        #expect(SettingsTransfer.installId(defaults: d, vendor: nil) == first, "no vendor id yet: the saved one stands")
        #expect(SettingsTransfer.installId(defaults: d, vendor: "vendor-b") != first, "restored onto another device")
    }

    /// The plan's words (§7.1, §7.3), naming the device the snapshot came from.
    @Test func copyIsThePlans() {
        #expect(TransferCopy.offerTitle(.iPhone) == "Use settings from your iPhone?")
        #expect(TransferCopy.offerTitle(.iPad) == "Use settings from your iPad?")
        #expect(TransferCopy.offerMessage(.iPhone) == "Your Home and Library layout, genre groups, sound and look will match your iPhone. Downloads and sign-ins here stay as they are.")
        #expect(TransferCopy.useSettings == "Use Settings" && TransferCopy.notNow == "Not Now")
        #expect(TransferCopy.copied == "Settings copied.")
        #expect(TransferCopy.shareTitle == "Share my settings through iCloud")
        #expect(TransferCopy.copyTitle(.iPad) == "Copy settings from your iPad")
        // Fix round 1 (review I3, controller ruling).
        #expect(TransferCopy.footer == "Your layout, genre groups, sound and look are kept in iCloud so your other devices can copy them. Passwords and server addresses never are.")
        #expect(TransferCopy.none == "No settings from your other devices yet. Open Magpie on another iPhone or iPad signed in to iCloud, then try again.")
        // Fix round 1 (review M6): a record that doesn't say which device it came from.
        #expect(TransferCopy.offerTitle(nil) == "Use settings from another device?")
        #expect(TransferCopy.copyTitle(nil) == "Copy settings from another device")
        #expect(TransferCopy.offerMessage(nil).contains("will match that device."))
        #expect(TransferCopy.removeTitle == "Remove these settings from iCloud?")
        #expect(TransferCopy.remove == "Remove" && TransferCopy.cancel == "Cancel")
        let gb = Locale(identifier: "en_GB")
        let line = TransferCopy.fromLine(.iPhone, at: Date(), locale: gb)
        #expect(line.hasPrefix("From your iPhone \u{00B7} today at "), "\(line)")
        let old = TransferCopy.fromLine(.iPad, at: Date(timeIntervalSince1970: 1_700_000_000), locale: gb)
        #expect(old.hasPrefix("From your iPad \u{00B7} ") && old.contains("2023"), "\(old)")
    }

    // MARK: - Fix round 1

    /// Security M1 / review I1: a Finds library already known here is never replaced; its songs stay finds (D29).
    @Test func findsLibraryKnownHereIsNeverReplaced() async throws {
        let model = makeModel()
        try await signIn(model)
        let scope = try #require(model.navidromeScope)
        defaults.set(5, forKey: AppModel.findsLibraryKey(scope))
        model.syncFindsIdentity()
        let find = Song(id: "s5", title: "Harbour", artist: "Corin Hale", album: "Saltwater", duration: 200, libraryId: 5)
        #expect(model.isFind(find))
        putPhone(phoneSnapshot(accountScope: scope))   // names library 7 as the Finds library
        let transfer = makeTransfer(model)
        await transfer.apply(try #require(transfer.entries().first))
        #expect(model.playlistShow == .yours, "the account's other choices did apply")
        #expect(defaults.object(forKey: AppModel.findsLibraryKey(scope)) as? Int == 5)
        #expect(model.isFind(find), "a library-5 song is still a find")
    }

    /// Security M1 / review I1: this device's main library never becomes the Finds library.
    @Test func findsLibraryNeverThisDevicesMainLibrary() async throws {
        let model = makeModel()
        try await signIn(model)
        let scope = try #require(model.navidromeScope)
        defaults.set([7, 8], forKey: AppModel.musicFoldersKey(scope))
        defaults.set(7, forKey: AppModel.autoMainLibraryKey(scope))
        #expect(model.mainLibraryId == 7)
        putPhone(phoneSnapshot(accountScope: scope))   // names library 7 as the Finds library
        let transfer = makeTransfer(model)
        await transfer.apply(try #require(transfer.entries().first))
        #expect(model.playlistShow == .yours, "the account's other choices did apply")
        #expect(defaults.object(forKey: AppModel.findsLibraryKey(scope)) == nil)
        #expect(model.mainLibraryId == 7)
    }

    /// Review I2: an install that finds a sign-in at launch by any path is never offered: here one waiting for plain-http
    /// consent (no session yet, but a saved sign-in).
    @Test func noOfferWhenLaunchWaitsForConsent() async throws {
        putPhone(phoneSnapshot(accountScope: nil))
        try store.save(endpoint: ServerEndpoint(bases: [URL(string: "http://music.example:4533")!]),
                       credentials: NavidromeCredentials(username: "jordan", password: "pw"))
        let model = makeModel()
        model.resumeSavedSession()
        #expect(model.session == nil && model.savedSessionAwaitingConsent != nil)
        let transfer = makeTransfer(model)
        #expect(transfer.launchFindsASignIn)
        transfer.start()
        #expect(defaults.bool(forKey: SettingsTransfer.offerConsideredKey))
        let seen = transfer.sessionChangesSeen
        try await signIn(model)
        #expect(await eventually { transfer.sessionChangesSeen > seen && transfer.seesSignedIn })
        #expect(transfer.offer == nil)
    }

    /// Review I2: a saved sign-in the model hasn't opened yet counts too.
    @Test func noOfferWithASavedSignIn() async throws {
        try store.save(endpoint: ServerEndpoint(bases: [home]), credentials: NavidromeCredentials(username: "jordan", password: "pw"))
        let model = makeModel()
        #expect(model.session == nil)
        #expect(makeTransfer(model).launchFindsASignIn)
        store.clear()
        #expect(!makeTransfer(model).launchFindsASignIn, "a fresh install with nothing saved is at its first sign-in")
    }

    /// Task review M1 / security note: on a new device the store may not have pulled from iCloud by the first sign-in;
    /// another device's snapshot arriving within the minute is offered once, and after the minute nothing is.
    @Test func offerWaitsForICloudAfterFirstSignIn() async throws {
        let model = makeModel()
        let transfer = makeTransfer(model)
        transfer.start()
        let seen = transfer.sessionChangesSeen
        try await signIn(model)
        #expect(await eventually { transfer.sessionChangesSeen > seen && transfer.seesSignedIn })
        #expect(transfer.offer == nil)
        #expect(await eventually { self.offerSleeper.pending == 1 }, "the offer waits for iCloud")
        #expect(offerSleeper.requested == [.seconds(60)])
        #expect(!defaults.bool(forKey: SettingsTransfer.offerConsideredKey))
        putPhone(phoneSnapshot(accountScope: nil))
        cloud.simulateExternalChange()
        #expect(await eventually { transfer.offer != nil })
        #expect(defaults.bool(forKey: SettingsTransfer.offerConsideredKey))
        #expect(await eventually { self.offerSleeper.pending == 0 }, "the wait is over")
        transfer.dismissOffer()
        let changes = transfer.externalChangesSeen
        cloud.simulateExternalChange()
        #expect(await eventually { transfer.externalChangesSeen > changes })
        #expect(transfer.offer == nil, "offered once")
    }

    /// The minute passes with nothing from iCloud: the install counts as offered, and a later arrival offers nothing.
    @Test func offerWindowCloses() async throws {
        let model = makeModel()
        let transfer = makeTransfer(model)
        transfer.start()
        try await signIn(model)
        #expect(await eventually { self.offerSleeper.pending == 1 })
        offerSleeper.fire()
        #expect(await eventually { self.defaults.bool(forKey: SettingsTransfer.offerConsideredKey) })
        putPhone(phoneSnapshot(accountScope: nil))
        let changes = transfer.externalChangesSeen
        cloud.simulateExternalChange()
        #expect(await eventually { transfer.externalChangesSeen > changes })
        #expect(transfer.offer == nil)
    }

    /// Security L2: Remove takes one device's snapshot out of iCloud, nothing else.
    @Test func removeTakesThatSnapshotOutOfICloud() async throws {
        let model = makeModel()
        try await signIn(model)
        putPhone(phoneSnapshot(accountScope: nil))
        let other = "33333333-3333-4333-8333-333333333333"
        cloud.put(SnapshotRecord(at: Date(timeIntervalSince1970: 1), device: .iPad, body: phoneSnapshot(accountScope: nil)),
                  installId: other)
        let transfer = makeTransfer(model)
        await transfer.refreshListed()
        #expect(transfer.listed.count == 2)
        let phone = try #require(transfer.listed.first { $0.device == .iPhone })
        transfer.remove(phone)
        #expect(cloud.writes.last == FakeSettingsCloud.Write(key: "v1.settings.\(otherInstall)", data: nil))
        #expect(transfer.listed.map(\.device) == [.iPad])
        #expect(cloud.keys() == ["v1.settings.\(other)"])
    }

    /// Security M3: Settings › Your settings shows the switch, and turning it off there takes this install's snapshot
    /// out of iCloud (pinned before the section reaches SettingsView at merge).
    @Test func shareSwitchInYourSettingsWithdraws() async throws {
        let model = makeModel()
        try await signIn(model)
        let transfer = makeTransfer(model)
        transfer.start()
        #expect(await eventually { self.sleeper.pending == 1 })
        sleeper.fire()
        #expect(await eventually { self.ownRecord(transfer) != nil })
        // The section's switch, by the identifier UI tests use once the section is in Settings.
        #expect(YourSettingsSection.shareIdentifier == "settings-share-settings")
        #expect(YourSettingsSection.shareBinding(transfer).wrappedValue)
        // Turning it off (the section's own binding, the one its switch uses).
        YourSettingsSection.shareBinding(transfer).wrappedValue = false
        #expect(!transfer.isSharing)
        #expect(cloud.writes.last == FakeSettingsCloud.Write(key: "v1.settings.\(transfer.installId)", data: nil))
        #expect(ownRecord(transfer) == nil)
    }

    // MARK: - Fix round 2

    /// N1 (finishes security H1): the first sign-in's look-up, and the one on a change notice, decode off the main
    /// actor: the store is never read on the main thread on the way to the offer.
    @Test func offerLookUpIsOffTheMainActor() async throws {
        let model = makeModel()
        let transfer = makeTransfer(model)
        transfer.start()
        try await signIn(model)
        #expect(await eventually { self.offerSleeper.pending == 1 }, "nothing yet: the offer waits")
        putPhone(phoneSnapshot(accountScope: nil))
        cloud.simulateExternalChange()
        #expect(await eventually { transfer.offer != nil })
        #expect(cloud.mainThreadReads == 0, "the store was read on the main thread \(cloud.mainThreadReads) times")
        // And at sign-in with the snapshot already there.
        let other = FakeSettingsCloud()
        other.put(SnapshotRecord(at: Date(), device: .iPhone, body: phoneSnapshot(accountScope: nil)), installId: otherInstall)
        let model2 = makeModel()
        model.signOut()
        store.clear()
        defaults.removeObject(forKey: SettingsTransfer.offerConsideredKey)
        let transfer2 = SettingsTransfer(model: model2, cloud: other, sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
                                         offerSleep: { _ in try await Task.sleep(for: .seconds(3600)) }, device: .iPad,
                                         appliesCarPlay: false, vendor: "vendor-b")
        transfer2.start()
        try await signIn(model2)
        #expect(await eventually { transfer2.offer != nil })
        #expect(other.mainThreadReads == 0, "the store was read on the main thread \(other.mainThreadReads) times")
    }
}
