import AurralKit
import Foundation
import HubKit
import LidarrKit
import ListenBrainzKit
import MagpieCore
import NavidromeKit
import Observation
import os
#if os(iOS)
import UIKit
#endif

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 7): what Settings (I3) reads of Magpie server mode.
struct HubMode: Equatable, Sendable {
    let address: URL
    let username: String
    let isAdmin: Bool
    let services: [HubServiceKind: HubServiceState]
}

/// Round 43 I2 (owner, 2026-12-18; D658–D663): signing in to a Magpie server, and running through it. What the model keeps
/// of Magpie server mode; observable so Connect and Settings follow it.
@MainActor @Observable final class HubState {
    @ObservationIgnored let box: HubBox
    @ObservationIgnored let store: any HubConnectionStoring
    /// The direct stores behind the switches (D-P27: read for earlier sign-ins, cleared by a full sign-out).
    @ObservationIgnored var direct: HubDirectStores
    /// Every transport bound to the Magpie server: the main, the probe and the preview transports (made at `init`).
    @ObservationIgnored private(set) var transports: [HubTransport] = []
    /// LRCLIB's bound transport (one of `transports`).
    @ObservationIgnored var lrclib: HubTransport?
    /// What the Keychain item says (also after `signed_out`: address and username kept for the form).
    var connection: HubConnection?
    /// What Settings reads (nil while signed in directly).
    var mode: HubMode?
    /// The server signed this device out: the sign-in shows with §6's notice.
    var signedOutNotice = false
    /// When `me` was last asked (at most once a minute on coming to the front, plan item 4).
    @ObservationIgnored var lastMeAt: Date?
    /// Round 43 S43 M1 (D685): one live `me` has answered in this run (a sign-in or move is one; a launch from the saved
    /// copy is not). A carried Lidarr ledger writes only after it.
    @ObservationIgnored var meConfirmed = false
    @ObservationIgnored var meRead: Task<Void, Never>?
    @ObservationIgnored var now: () -> Date = { Date() }
    /// A move's signed-in credential waiting for "Start fresh" or "Stay as I am" (memory only).
    @ObservationIgnored var pendingMove: HubPendingMove?
    /// What the last move adds after "Moved." (§6).
    var moveNotes: HubMoveNotes?
    /// Bumped when the earlier sign-ins are forgotten (Settings reads `hasEarlierSignIns` again).
    var earlierRevision = 0
    /// Tests: a Lidarr write is in flight.
    @ObservationIgnored var writeInFlightForTesting = false
    /// Tests: what `UIDevice` would say.
    @ObservationIgnored var deviceName: String?
    @ObservationIgnored var deviceKind: HubDeviceKind?

    init(box: HubBox, store: any HubConnectionStoring, direct: HubDirectStores) {
        self.box = box
        self.store = store
        self.direct = direct
    }

    /// A transport the Magpie server's credential is set on (all of them at once).
    func bind(_ transport: HubTransport) { transports.append(transport) }

    func setCredential(_ credential: HubCredential?) { transports.forEach { $0.setCredential(credential) } }
}

extension AppModel {
    /// How long a front-coming `me` waits after the last one (plan item 4).
    static let hubMeInterval: TimeInterval = 60

    /// The Keychain item's store for a new model: the real one, except in hosted tests (which never read the simulator's
    /// Keychain: G0, C-I1).
    nonisolated static func defaultHubStore() -> any HubConnectionStoring {
        isHostedTestProcess ? InMemoryHubConnectionStore() : HubConnectionStore.standard
    }

    nonisolated static var isHostedTestProcess: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    // MARK: - What I3 reads

    var hubMode: HubMode? { hub.mode }

    /// `<hub>/settings/magpie-account`: the user's own page (service sign-ins, devices, password).
    var hubAccountPage: URL? {
        guard let base = hub.connection?.base else { return nil }
        return ServerEndpoint(bases: [base]).url(base, path: "settings/magpie-account")
    }

    /// The Magpie server's address while running through it.
    var hubBase: URL? { hub.box.active?.base }

    /// The device sign-in form's saved address and username (after `signed_out`, or a sign-out of the server with the
    /// address kept).
    var hubSavedForm: (address: URL, username: String)? {
        hub.connection.map { ($0.base, $0.username) }
    }

    // MARK: - The transports

    /// LRCLIB's own transport (no redirects, no cookies), bound to the Magpie server like the others: made once, so the
    /// credential reaches it at every sign-in and sign-out.
    var lrclibHubTransport: HubTransport {
        if let kept = hub.lrclib { return kept }
        let bound = HubTransport(LrcLibTransport(), credential: hub.transports.first?.credential, onSignedOut: hubSignedOutHandler)
        hub.bind(bound)
        hub.lrclib = bound
        return bound
    }

    /// Every transport says when the server answered `signed_out` (once per credential).
    var hubSignedOutHandler: @Sendable (HubCredential) -> Void {
        { [weak self] _ in Task { @MainActor in self?.hubSignedOut() } }
    }

    /// One factory for every ListenBrainz client (plan item 3): direct as today; through the Magpie server
    /// (`<hub>/hub/ext/…`) in Magpie server mode.
    /// The call sites keep today's arguments (a limiter or not, the client version or not), so direct mode is byte for
    /// byte today's.
    func makeListenBrainzClient(token: String?, limited: Bool = true, clientVersion: String = "unknown") -> ListenBrainzClient {
        ListenBrainzClient(transport: transport, token: token, limiter: limited ? listenBrainzLimiter : nil,
                           clientVersion: clientVersion, hubBase: hubBase)
    }

    // MARK: - Signing in

    /// The device sign-in (plan item 1): the address is checked by ATS and the consent rule exactly as Navidrome's,
    /// `info()` proves it is a Magpie server before the password is sent, then `POST hub/api/devices`. Saves the item on
    /// this device only, then opens the library through the server. Throws `PlainHTTPConsentRequired` (nothing sent),
    /// `SignInError.unreachable` (with ATS's or the transport's failure), or a `HubError`.
    func signInToHub(address: URL, username: String, password: String) async throws {
        let signIn = try await hubDeviceSignIn(address: address, username: username, password: password)
        let connection = HubConnection(base: address, username: signIn.me.user.username, credential: signIn.credential,
                                       me: signIn.me)
        try hub.store.save(connection)
        hub.connection = connection
        hub.signedOutNotice = false
        activateHub(connection, me: signIn.me)
        switchLibraryForMode()
    }

    /// The checks and the two calls, nothing kept: the move holds the credential in memory until it switches (§4.9 step 2).
    func hubDeviceSignIn(address: URL, username: String, password: String) async throws -> HubSignIn {
        leaveOfflineModeForSignIn()   // signing in is an explicit act (Round 28 security H1)
        if atsBlocks(address) { throw SignInError.unreachable([ProbeFailure(url: address, error: Self.atsError(address))]) }
        guard hubPasswordConsent.allows(address) else { throw PlainHTTPConsentRequired(urls: [address]) }
        _ = await localNetwork.ensureAccess(for: [address])
        // The main transport: bound to no server yet (first run), or to none at all (a move starts in direct mode).
        let client = HubClient(base: address, transport: transport)
        do {
            // I1 fix round 1: `signIn` proves the address itself (info first, read again at each sign-in), so no extra read.
            return try await client.signIn(username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                           password: password, deviceName: hubDeviceName, deviceKind: hubDeviceKind)
        } catch HubError.transport(let failure) {
            let error = URLError(failure == .timedOut ? .timedOut : .cannotConnectToHost,
                                 userInfo: [NSURLErrorFailingURLErrorKey: address])
            throw SignInError.unreachable([ProbeFailure(url: address, error: error)])
        }
    }

    var hubDeviceName: String {
        if let name = hub.deviceName { return name }
        #if os(iOS)
        return UIDevice.current.name
        #else
        return "iPhone"
        #endif
    }

    var hubDeviceKind: HubDeviceKind {
        if let kind = hub.deviceKind { return kind }
        return DeviceCopy.current == .pad ? .ipad : .iphone
    }

    /// Runs through `connection`'s server from now on (its credential on every bound transport, the stores switched).
    func activateHub(_ connection: HubConnection, me: HubMe, meIsLive: Bool = true) {
        guard let credential = connection.credential else { return }
        // Round 43 S43 I1 (D682): plain http to a public address without the owner's yes (a reinstall kept the Keychain,
        // not the consent): the item stays, no credential is set, nothing is sent; the sign-in form shows with the address filled in and asks its plain-http question before anything is sent.
        guard !ServerAddress.isUnencryptedPublic(connection.base) || hubPasswordConsent.allows(connection.base) else {
            hub.box.set(.signedOut)
            return
        }
        hub.meConfirmed = meIsLive
        hub.box.set(.hub(HubBox.Active(base: connection.base, username: connection.username, credential: credential,
                                      me: me, carried: connection.carried)))
        hub.setCredential(HubCredential(base: connection.base, token: credential.deviceToken))
        hub.lastMeAt = hub.now()
        syncHubMode()
    }

    func syncHubMode() {
        syncCarriedAurralAccountKey()
        let before = hub.mode?.address
        defer { if hub.mode?.address != before { attachLyricsClient() } }   // LRCLIB's route follows the mode
        guard let active = hub.box.active else { hub.mode = nil; return }
        let mode = HubMode(address: active.base, username: active.username, isAdmin: active.me.user.isAdmin,
                           services: active.me.services.mapValues(\.state))
        if hub.mode != mode { hub.mode = mode }
    }

    // MARK: - Launch

    /// At `init`: a saved Magpie server sign-in switches the stores before anything reads them (D-P10: one mode).
    /// Signed out by the server, every store reads empty and the sign-in shows. A locked Keychain leaves direct mode
    /// until `openLibrary` asks again after unlock.
    func readHubAtLaunch() {
        switch hub.store.load() {
        case .none, .unavailable:
            hub.connection = nil
        case .connection(let connection):
            hub.connection = connection
            guard connection.credential != nil, let saved = connection.me else {
                hub.box.set(.signedOut)
                hub.signedOutNotice = connection.credential == nil
                return
            }
            activateHub(connection, me: saved.me(username: connection.username), meIsLive: false)
        }
    }

    /// `openLibrary`'s first step: after a locked launch the item is read again (once readable). False: the Keychain is
    /// still locked (wait for unlock).
    func readHubBeforeOpening() -> Bool {
        if hub.box.isActive { return true }
        switch hub.store.load() {
        case .unavailable: return false
        case .none: return true
        case .connection:
            readHubAtLaunch()
            if hub.box.isActive { reloadConnectionsForModeSwitch() }
            return true
        }
    }

    // MARK: - me

    /// Asks `me` in the background: at launch, on coming to the front (at most once a minute), and after a
    /// `not_set_up`, `not_permitted`, `service_sign_in_needed` or `service_sign_in_refused` answer (plan item 4).
    func refreshHubMeSoon(force: Bool = false) {
        guard hub.box.active != nil else { return }
        if !force, let last = hub.lastMeAt, hub.now().timeIntervalSince(last) < Self.hubMeInterval { return }
        hub.lastMeAt = hub.now()
        hub.meRead?.cancel()
        hub.meRead = Task { [weak self] in await self?.refreshHubMe() }
    }

    func hubCameToFront() { refreshHubMeSoon() }

    /// One `me`: services appear and disappear by the four-setup rules; a new library instance is another library; a new
    /// Lidarr or slskd instance is a new ledger scope through its placeholder key (D-P15).
    func refreshHubMe() async {
        guard let active = hub.box.active, !isOffline else { return }
        let client = HubClient(base: active.base, transport: transport, deviceToken: active.credential.deviceToken)
        let me: HubMe
        do { me = try await client.me() } catch HubError.signedOut { return hubSignedOut() } catch { return }
        guard let still = hub.box.active, still.credential == active.credential else { return }
        if !hub.meConfirmed {
            hub.meConfirmed = true
            if still.carried?.lidarr != nil { rebuildRunner() }   // the carried Lidarr may write from here (S43 M1)
        }
        applyHubMe(me)
    }

    /// The new `me`, adopted: saved with the item, then each connection follows.
    func applyHubMe(_ me: HubMe) {
        guard let before = hub.box.active, before.me != me else { return }
        hub.box.update { $0.me = me }
        if var saved = hub.connection {
            saved.me = HubSavedMe(me)
            try? hub.store.save(saved)
            hub.connection = saved
        }
        syncHubMode()
        guard let after = hub.box.active else { return }
        let libraryChanged = before.libraryKind != after.libraryKind || before.libraryInstance != after.libraryInstance
        if libraryChanged {
            // A new Navidrome or Aurral behind the server is another library: its own keys; the old ones stay.
            switchLibraryForMode()
            return
        }
        let servicesChanged = before.lidarrConnection != after.lidarrConnection || before.slskdConnection != after.slskdConnection
            || before.audioMuseConnection != after.audioMuseConnection || before.aurralConnection != after.aurralConnection
            || before.listenBrainzToken != after.listenBrainzToken
        if servicesChanged {
            reloadConnectionsForModeSwitch()
            rebuildRunner()
        }
    }

    /// How soon after the last `me` a refusal asks again (a burst of refusals asks once).
    static let hubRefusalInterval: TimeInterval = 10

    /// A refusal that may mean `me` changed (a service set up, removed, permitted or refused): the server's own code, or
    /// what a client makes of it (`not_set_up` is a 404, `not_permitted` a 403, the sign-in ones a 401).
    func noteHubRefusal(_ error: Error) {
        guard hub.box.active != nil else { return }
        switch error {
        case HubError.refused(let code) where [.notSetUp, .notPermitted, .serviceSignInNeeded, .serviceSignInRefused].contains(code):
            break
        case NavidromeError.http(let status) where [401, 403, 404].contains(status):
            break
        case NavidromeError.badCredentials:
            break
        default:
            return
        }
        if let last = hub.lastMeAt, hub.now().timeIntervalSince(last) < Self.hubRefusalInterval { return }
        refreshHubMeSoon(force: true)
    }

    // MARK: - Signed out by the server, and signing out

    /// `signed_out` (from any bound transport or `me`): playback stops, the token and library key are forgotten (the
    /// address and username stay for the form), and the sign-in shows with §6's notice. Nothing on the phone is erased.
    func hubSignedOut() {
        guard hub.box.active != nil, let connection = hub.connection else { return }
        let kept = connection.signedOut
        try? hub.store.save(kept)
        hub.connection = kept
        hub.setCredential(nil)
        hub.meConfirmed = false
        hub.box.set(.signedOut)
        hub.meRead?.cancel()
        syncHubMode()
        endLibrarySessionForSwitch()   // playback stops; nothing deleted
        reloadConnectionsForModeSwitch()
        rebuildRunner()
        hub.signedOutNotice = true
    }

    /// Settings › Magpie server › Sign out: the device signs out at the server (best effort), then today's full sign-out
    /// (downloads and the account's data go, as today), then the direct sign-ins too (D-P27) and the item.
    func signOutOfHub() async {
        if let active = hub.box.active {
            let client = HubClient(base: active.base, transport: transport, deviceToken: active.credential.deviceToken)
            try? await client.signOut()
        }
        signOut()
        hub.setCredential(nil)
        hub.box.set(.direct)
        hub.direct.clearAll()
        slskdStore.clear()   // the switches pass through now: the direct items go
        audioMuseState.store.clear()
        hub.store.clear()
        hub.connection = nil
        hub.signedOutNotice = false
        syncHubMode()
        reloadConnectionsForModeSwitch()
        rebuildRunner()
    }

    /// Leaves a signed-out Magpie server's form for the direct sign-ins (the first-run choice).
    func forgetSignedOutHub() {
        guard hub.box.active == nil else { return }
        hub.store.clear()
        hub.connection = nil
        hub.signedOutNotice = false
        hub.box.set(.direct)
        reloadConnectionsForModeSwitch()
    }

    // MARK: - Switching the library in place

    /// Ends whatever library runs (playback paused, the queue kept; downloads stopped, never erased), reads every
    /// connection again through the switched stores, and opens the library the normal way (§4.9 step 5). Never signs
    /// out, so nothing on the phone is lost.
    func switchLibraryForMode() {
        endLibraryForModeSwitch()
        recommendedArtSlot = nil   // its pictures' route follows the mode (the disk copies stay)
        reloadConnectionsForModeSwitch()
        openLibrary()
        player.urlsInvalidated()
    }
}

extension HubDirectStores {
    /// A full sign-out of the Magpie server clears the direct sign-ins too, as today's Sign out does (D-P27).
    func clearAll() {
        session.clear()
        lidarr.clear()
        token.clear()
        aurral.clear()
    }
}

// MARK: - The keys in Magpie server mode (D690)

extension AppModel {
    /// The library account's scope in Magpie server mode (`navidromeScope` returns it): the carried direct scope while
    /// the library is the instance the move proved (D-P23), otherwise the server's own, per library instance (a new
    /// Navidrome or Aurral behind the server is another library, D-P15). Nil in direct mode.
    var hubLibraryScope: String? {
        guard let active = hub.box.active, let s = session else { return nil }
        if let carried = active.carriedForLibrary { return carried.libraryScope }
        return Self.libraryScope(base: s.endpoint.bases[0], username: Self.hubScopedName(active), source: s.source)
    }

    /// `artworkScope` in Magpie server mode, on the same rule.
    var hubArtworkScope: String? {
        guard let active = hub.box.active, let s = session else { return nil }
        if let carried = active.carriedForLibrary { return carried.artworkScope }
        return "\(s.endpoint.bases[0].absoluteString)|\(Self.hubScopedName(active))"
    }

    /// "username|instance": the server's own scopes name the library instance.
    nonisolated static func hubScopedName(_ active: HubBox.Active) -> String {
        "\(active.username)|\(active.libraryInstance ?? "-")"
    }

    /// The direct Lidarr's ledger scope, only while the server's Lidarr is the instance the move proved (D-P25).
    var hubCarriedLidarrScope: String? {
        guard let active = hub.box.active else { return nil }
        return active.carried?.lidarrScope(forInstance: active.service(.lidarr).instance)
    }

    /// The carried Aurral keys (feeds' disk scope, account key), only for the Aurral user and instance proven.
    var hubCarriedAurralKeys: (feedScope: String, accountKey: String)? {
        guard let active = hub.box.active else { return nil }
        return active.carried?.aurralKeys(forInstance: active.service(.aurral).instance)
    }

    /// Keeps `aurralAccountKey` (a static the Aurral pages call with the connection) answering the carried key for the
    /// synthesized Aurral account while it is proven, and nothing else.
    func syncCarriedAurralAccountKey() {
        guard let account = hub.box.active?.aurralConnection?.account else {
            HubCarriedAurralKeys.shared.set(nil)
            return
        }
        HubCarriedAurralKeys.shared.set(hubCarriedAurralKeys.map { (account, $0.accountKey) })
    }
}

/// The Aurral account key carried for the synthesized Aurral account (base `<hub>/hub/aurral`, the Magpie username), for
/// `AppModel.aurralAccountKey`. One device runs through one Magpie server (D-P10), so one entry at most.
final class HubCarriedAurralKeys: Sendable {
    static let shared = HubCarriedAurralKeys()
    private let entry = OSAllocatedUnfairLock<(AurralConnection.Account, String)?>(initialState: nil)
    func set(_ value: (AurralConnection.Account, String)?) { entry.withLock { $0 = value } }
    func key(for account: AurralConnection.Account) -> String? {
        entry.withLock { e in e.flatMap { $0.0 == account ? $0.1 : nil } }
    }
}

extension AppModel {
    /// The Aurral library flavour through the Magpie server (§4.5): `.aurral(username: <magpie username>, password:
    /// <libraryKey>)`, for the synthesized Aurral account only. Nil otherwise (direct: Aurral's own password).
    func hubAurralLibraryPassword(_ connection: AurralConnection) -> String? {
        guard let active = hub.box.active, connection.account == active.aurralConnection?.account else { return nil }
        return active.credential.libraryKey
    }
}
