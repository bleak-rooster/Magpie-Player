import Foundation
import MagpieCore
import MagpieTransfer
import Synchronization
#if os(iOS)
import UIKit
#endif

/// Round 32 C1 (owner, 2026-12-06): "if you have signed up on iphone then you should be able to transfer the settings
/// via icloud. Nothing else there." The settings transfer on an iPhone or iPad (plan §7, D429–D435):
///
/// - **Publish** (D432): while Settings › Your settings › "Share my settings through iCloud" is on (the default) and the
///   device is signed in, this install keeps one snapshot in the settings cloud (`v1.settings.<install id>`), written
///   once the settings have been quiet for 5 s and at once when Magpie goes to the background. Only a change to a
///   transferred setting starts the wait (any other write to the app's defaults is ignored). Turning sharing off takes
///   this install's snapshot out of iCloud. Signed out, or before the first unlock (settings unreadable), nothing is
///   published. The account's key is derived off the main actor, once per account (fix round 1, security M2), and
///   this install's own record is read off it too (H1).
/// - **Read only when asked** (D433): once, right after this install's first sign-in, when another device's snapshot is
///   there ("Use settings from your iPhone?"); if none has arrived from iCloud yet, the offer waits up to a minute for
///   the store's change notice (fix round 1); and from Settings › Your settings whenever the owner likes. An install
///   already signed in when this starts, by any launch path (an update from an earlier build), is never offered.
///   Nothing follows afterwards.
/// - **Apply** (`AppModel.applySettings`, D434): replaces the listed settings here; the account's choices only on the
///   same account; never a download, offline, consent or Allow changes setting; nothing is sent to any server.
@MainActor @Observable final class SettingsTransfer {
    /// The app's own transfer, on iCloud's key-value store unless under tests (`cloudChoice`).
    static let shared = SettingsTransfer(model: .shared, cloud: makeLaunchCloud())

    nonisolated static let shareKey = "magpie.transfer.share"
    nonisolated static let installKey = "magpie.transfer.install"
    nonisolated static let offerConsideredKey = "magpie.transfer.offerConsidered"
    /// §7.1: published once the settings have been quiet this long.
    nonisolated static let quietTime: Duration = .seconds(5)
    /// Fix round 1: how long after the first sign-in the offer waits for another device's snapshot to arrive.
    nonisolated static let offerWait: Duration = .seconds(60)

    @ObservationIgnored let model: AppModel
    @ObservationIgnored let cloud: any SettingsCloud
    @ObservationIgnored let shelf: SnapshotShelf
    @ObservationIgnored let installId: String
    @ObservationIgnored let device: SnapshotDevice
    /// CarPlay's choices are applied on iPhones only (§7.2).
    @ObservationIgnored let appliesCarPlay: Bool
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let offerSleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var defaults: UserDefaults { model.appDefaults }

    /// The offer right after the first sign-in; nil when there's none (or it was answered).
    var offer: SettingsOffer?
    /// The window that shows the offer (iPad windows each have a presenter; one shows it).
    var offerWindow: UUID?
    /// The other devices' snapshots, as last listed for Settings › Your settings.
    var listed: [SnapshotEntry] = []

    /// Settings › Your settings › "Share my settings through iCloud" (on by default; this device's own choice, never in
    /// the snapshot). Off withdraws this install's snapshot; on publishes after the quiet time.
    var isSharing: Bool {
        didSet {
            guard isSharing != oldValue else { return }
            defaults.set(isSharing, forKey: Self.shareKey)
            if isSharing {
                lastPublished = nil
                settingsMayHaveChanged()
            } else {
                cancelPending()
                shelf.withdraw(installId: installId)
                lastPublished = nil
                cloud.synchronize()
            }
        }
    }

    @ObservationIgnored private var started = false
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var externalToken: AnyObject?
    @ObservationIgnored private var sessionWatch: Task<Void, Never>?
    /// A look at the settings is already on its way to the main actor.
    @ObservationIgnored private nonisolated let checkQueued = Atomic<Bool>(false)
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// The snapshot waiting for the quiet time to end.
    @ObservationIgnored private var pendingSnapshot: SettingsSnapshot?
    /// What this install last published (or found already published). Round 33 S1 hook: read by Replace (D500).
    @ObservationIgnored private(set) var lastPublished: SettingsSnapshot?
    /// This install's own record has been read (off the main actor) at start.
    @ObservationIgnored private var ownLoaded = false
    /// The signed-in account's key, derived off the main actor, and the account it is for. Round 33 S1 hook: Replace
    /// derives it when sharing was off (D500).
    @ObservationIgnored var accountKey: (scope: String, key: SnapshotAccountKey)?
    /// The account C1's derivation is on its way for. Round 33 S1 hook (fix round 1, M1): Replace clears it once it
    /// keeps its own key for that account, so the derivation still on its way bails at its guard (D500).
    @ObservationIgnored var deriving: String?
    /// Round 33 S1 hook (fix round 1, M6), tests only: runs when Replace's key is derived, before it is kept or used.
    @ObservationIgnored var replaceKeyDerived: (@MainActor () async -> Void)?
    @ObservationIgnored private var lastSession: SessionMark?
    /// Fix round 1: the first sign-in found nothing yet; another device's snapshot arriving now is still offered.
    @ObservationIgnored private var offerOpen: Task<Void, Never>?
    /// Tests: how many times a change to the app's defaults, and to the session, has been looked at.
    @ObservationIgnored private(set) var changesSeen = 0
    @ObservationIgnored private(set) var sessionChangesSeen = 0
    @ObservationIgnored private(set) var externalChangesSeen = 0
    /// Tests: the last session change looked at was signed in.
    var seesSignedIn: Bool { lastSession?.signedIn == true }
    /// Tests: the account key for the signed-in account is ready.
    var hasAccountKey: Bool { accountKey != nil && accountKey?.scope == model.navidromeScope }

    init(model: AppModel, cloud: any SettingsCloud,
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         offerSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         device: SnapshotDevice = SettingsTransfer.thisDevice, appliesCarPlay: Bool = SettingsTransfer.thisDevice == .iPhone,
         vendor: String? = SettingsTransfer.vendorId, now: @escaping @Sendable () -> Date = { Date() }) {
        self.model = model
        self.cloud = cloud
        self.shelf = SnapshotShelf(cloud: cloud)
        self.sleep = sleep
        self.offerSleep = offerSleep
        self.device = device
        self.appliesCarPlay = appliesCarPlay
        self.now = now
        self.installId = Self.installId(defaults: model.appDefaults, vendor: vendor)
        self.isSharing = model.appDefaults.object(forKey: Self.shareKey) as? Bool ?? true
    }

    // MARK: - Start

    /// Whether this launch finds a sign-in already there (or on its way): saved, waiting for the Keychain, for plain-http
    /// consent, or for a library switch to finish (fix round 1, task review I2). Such an install isn't at its first
    /// sign-in.
    var launchFindsASignIn: Bool {
        model.session != nil || model.isWaitingForUnlock || model.savedSessionAwaitingConsent != nil
            || model.librarySource.finishingSwitch || model.librarySource.waitingForUnlock || model.hasSavedSignIn
    }

    /// Starts watching the settings and the session (once; every window calls it).
    func start() {
        guard !started else { return }
        started = true
        if launchFindsASignIn { defaults.set(true, forKey: Self.offerConsideredKey) }
        lastSession = SessionMark(model)
        // Any thread may write the defaults; a burst of writes is looked at once, on the main actor.
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                          object: model.appDefaults, queue: nil) { [weak self] _ in
            guard let self, !self.checkQueued.exchange(true, ordering: .acquiringAndReleasing) else { return }
            Task { @MainActor [weak self] in
                self?.checkQueued.store(false, ordering: .releasing)
                self?.settingsMayHaveChanged()
            }
        }
        externalToken = cloud.observeExternalChanges { [weak self] in
            Task { @MainActor [weak self] in self?.externalChange() }
        }
        sessionWatch = Task { [weak self, model] in
            let marks = Observations { @MainActor in SessionMark(model) }
            for await mark in marks {
                guard let self else { return }
                self.sessionChanged(mark)
            }
        }
        // This install's own record, read off the main actor (H1); its key is reused when it is this account's.
        let shelf = self.shelf, installId = self.installId, scope = model.navidromeScope
        Task { [weak self] in
            let (own, matches) = await Task.detached(priority: .utility) { () -> (SnapshotRecord?, Bool) in
                let own = shelf.ownRecord(installId: installId)
                let matches = scope.map { own?.body.account?.key.matches(accountScope: $0) ?? false } ?? false
                return (own, matches)
            }.value
            guard let self else { return }
            if let own, matches, let scope, self.model.navidromeScope == scope, let key = own.body.account?.key {
                self.accountKey = (scope, key)
            }
            self.lastPublished = own?.body
            self.ownLoaded = true
            self.settingsMayHaveChanged()
        }
    }

    // MARK: - Publish

    /// A setting may have changed: when the snapshot differs from what was published, publish it once the settings
    /// have been quiet for `quietTime` (a change meanwhile starts the wait again).
    func settingsMayHaveChanged() {
        changesSeen += 1
        guard let snapshot = publishable() else { return cancelPending() }
        guard snapshot != lastPublished else { return cancelPending() }
        guard snapshot != pendingSnapshot else { return }   // a write that changed nothing transferred
        pendingSnapshot = snapshot
        pending?.cancel()
        pending = Task { [weak self, sleep] in
            do { try await sleep(Self.quietTime) } catch { return }
            guard !Task.isCancelled else { return }
            self?.publishNow()
        }
    }

    /// Going to the background: a waiting change is published now.
    func flush() {
        cancelPending()
        guard let snapshot = publishable(), snapshot != lastPublished else { return }
        publish(snapshot)
    }

    private func publishNow() {
        pending = nil
        pendingSnapshot = nil
        guard let snapshot = publishable(), snapshot != lastPublished else { return }
        publish(snapshot)
    }

    /// Round 33 S1 hook: Replace publishes through here too (`SettingsTransfer+Replace.swift`, D500).
    func publish(_ snapshot: SettingsSnapshot) {
        guard shelf.publish(SnapshotRecord(at: now(), device: device, body: snapshot), installId: installId) else { return }
        lastPublished = snapshot
        cloud.synchronize()
    }

    /// The snapshot to publish now, or nil: sharing off, signed out, the settings not readable yet, this install's own
    /// record not read yet, or the account's key still being derived (it publishes once the key is ready).
    private func publishable() -> SettingsSnapshot? {
        guard isSharing, ownLoaded, let scope = model.navidromeScope, model.preferencesReadLocked == nil else { return nil }
        guard let accountKey, accountKey.scope == scope else {
            deriveAccountKey(for: scope)
            return nil
        }
        return model.settingsSnapshot(accountKey: accountKey.key)
    }

    /// Derives the account's key under a new random salt, off the main actor, then looks at the settings again.
    private func deriveAccountKey(for scope: String) {
        guard deriving != scope else { return }
        deriving = scope
        // Fix round 2 (re-review m2): the key last published is reused when it is this account's (same salt, no new
        // record just for a new salt), checked off the main actor like a fresh derivation.
        let previous = lastPublished?.account?.key
        Task { [weak self] in
            let key = await Task.detached(priority: .utility) {
                previous.flatMap { $0.matches(accountScope: scope) ? $0 : nil } ?? SnapshotAccountKey(accountScope: scope)
            }.value
            guard let self, self.deriving == scope else { return }
            self.deriving = nil
            guard self.model.navidromeScope == scope else { return }
            self.accountKey = (scope, key)
            self.settingsMayHaveChanged()
        }
    }

    /// Round 33 S1 hook: Replace cancels a waiting publish before publishing now (`SettingsTransfer+Replace.swift`, D500).
    func cancelPending() {
        pending?.cancel()
        pending = nil
        pendingSnapshot = nil
    }

    // MARK: - Session and the offer

    private func sessionChanged(_ mark: SessionMark) {
        sessionChangesSeen += 1
        let previous = lastSession
        lastSession = mark
        guard mark != previous else { return }
        if !mark.signedIn { closeOfferWindow(considered: offerOpen != nil) }
        if mark.signedIn, previous?.signedIn != true { considerOffer() }
        settingsMayHaveChanged()   // signed in, out or to another account: the account's part changed
    }

    /// Once, right after this install's first sign-in: another device's newest usable snapshot. When none is there yet
    /// (the store may not have pulled from iCloud on a new device), the offer stays open for `offerWait` for the store's
    /// change notice, then this install counts as offered.
    private func considerOffer() {
        guard !defaults.bool(forKey: Self.offerConsideredKey), offerOpen == nil else { return }
        cloud.synchronize()
        offerOpen = Task { [weak self, offerSleep] in
            try? await offerSleep(Self.offerWait)
            self?.closeOfferWindow(considered: true)
        }
        offerNewest()
    }

    /// Looks for the newest usable snapshot off the main actor (fix round 2, N1: decoding a crowded store takes a
    /// while), then, back here, offers it only while the first sign-in's offer is still open, the device is still
    /// signed in and this install hasn't been offered yet; offering closes the window and counts this install as offered.
    private func offerNewest() {
        let shelf = self.shelf, installId = self.installId
        Task { [weak self] in
            let entry = await Task.detached(priority: .userInitiated) { shelf.newest(excluding: installId) }.value
            guard let self, let entry, self.offerOpen != nil, self.model.session != nil,
                  !self.defaults.bool(forKey: Self.offerConsideredKey) else { return }
            self.offer = SettingsOffer(entry: entry)
            self.closeOfferWindow(considered: true)
        }
    }

    private func closeOfferWindow(considered: Bool) {
        offerOpen?.cancel()
        offerOpen = nil
        if considered { defaults.set(true, forKey: Self.offerConsideredKey) }
    }

    /// Another device's change arrived: while the first sign-in's offer is open, offer it now.
    private func externalChange() {
        externalChangesSeen += 1
        guard offerOpen != nil, model.session != nil, !defaults.bool(forKey: Self.offerConsideredKey) else { return }
        offerNewest()
    }

    func dismissOffer() {
        offer = nil
        offerWindow = nil
    }

    // MARK: - Copy

    /// The other devices' snapshots, newest first (asks the store to catch up first).
    func entries() -> [SnapshotEntry] {
        cloud.synchronize()
        return shelf.entries(excluding: installId)
    }

    /// Lists the other devices' snapshots for Settings, read off the main actor.
    func refreshListed() async {
        cloud.synchronize()
        let shelf = self.shelf, installId = self.installId
        listed = await Task.detached(priority: .userInitiated) { shelf.entries(excluding: installId) }.value
    }

    /// Applies a listed snapshot here (D434). A newer one is never applied.
    func apply(_ entry: SnapshotEntry) async {
        guard let record = entry.record else { return }
        await model.applySettings(record.body, includingCarPlay: appliesCarPlay)
    }

    /// Fix round 1 (security L2): Settings › Your settings › Remove takes that device's snapshot out of iCloud.
    func remove(_ entry: SnapshotEntry) {
        shelf.remove(entry)
        listed.removeAll { $0.id == entry.id }
        cloud.synchronize()
    }

    // MARK: - This device

    static var thisDevice: SnapshotDevice {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #else
        .iPhone
        #endif
    }

    static var vendorId: String? {
        #if os(iOS)
        UIDevice.current.identifierForVendor?.uuidString
        #else
        nil
        #endif
    }

    /// This install's id: random, saved with the device's vendor id, so a backup restored onto another device makes a
    /// new one and two devices never write the same key. While the vendor id isn't known yet, the saved id stands.
    nonisolated static func installId(defaults: UserDefaults, vendor: String?) -> String {
        if let saved = defaults.dictionary(forKey: installKey), let id = saved["id"] as? String,
           SnapshotShelf.key(installId: id) != nil {
            let savedVendor = saved["vendor"] as? String
            if vendor == nil || savedVendor == vendor { return id }
            if savedVendor == nil, let vendor {
                defaults.set(["id": id, "vendor": vendor], forKey: installKey)
                return id
            }
        }
        let id = UUID().uuidString.lowercased()
        var saved: [String: String] = ["id": id]
        if let vendor { saved["vendor"] = vendor }
        defaults.set(saved, forKey: installKey)
        return id
    }

    // MARK: - Which cloud

    enum CloudChoice: Equatable { case iCloud, memory }

    /// Hosted tests (`XCTestConfigurationFilePath`), UI tests (`-MagpieUITesting YES`) and `-MagpieSettingsCloudFake YES`
    /// keep the snapshot in memory: tests never reach iCloud (plan §4).
    nonisolated static func cloudChoice(environment: [String: String], arguments fake: String?,
                                        uiTesting: Bool = false) -> CloudChoice {
        environment["XCTestConfigurationFilePath"] != nil || fake == "YES" || uiTesting ? .memory : .iCloud
    }

    private static func makeLaunchCloud() -> any SettingsCloud {
        let defaults = UserDefaults.standard
        switch cloudChoice(environment: ProcessInfo.processInfo.environment,
                           arguments: defaults.string(forKey: "MagpieSettingsCloudFake"),
                           uiTesting: defaults.string(forKey: "MagpieUITesting") == "YES") {
        case .memory: return MemorySettingsCloud()
        case .iCloud: return UbiquitousSettingsCloud()
        }
    }
}

/// The offer of another device's snapshot.
struct SettingsOffer: Identifiable, Equatable {
    let id = UUID()
    let entry: SnapshotEntry
}

/// Signed in or not, and to which account: what the transfer reacts to.
private struct SessionMark: Equatable, Sendable {
    let signedIn: Bool
    let scope: String?

    @MainActor init(_ model: AppModel) {
        signedIn = model.session != nil
        scope = model.navidromeScope
    }
}
