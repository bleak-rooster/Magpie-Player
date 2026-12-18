import AurralKit
import Foundation
import HubKit
import MagpieCore
import NavidromeKit
import os

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 3, §4.5; D660): in Magpie server mode the app builds every connection
/// from the server's `me` and §4.5's placeholders, for `ready` services only, and writes none of them to its Keychain
/// stores. The direct sign-ins stay where they are, untouched and unused (D-P27), so "Sign in directly instead" can go
/// back without typing.
///
/// How: each sign-in store the model reads (`SessionStoring`, Lidarr, ListenBrainz, slskd, AudioMuse-AI, Aurral) is
/// wrapped once at `init` by a switch that, while `HubBox` holds an active Magpie server, answers with the synthesized
/// connection, refuses a save and ignores a clear; inactive, it passes every call to the direct store unchanged (direct
/// mode byte for byte). So every existing reader (launch, `reloadKeychainItems`, the runner, Settings) follows the mode
/// without a branch of its own.
final class HubBox: Sendable {
    /// The Magpie server this device is running through, and what its `me` said last.
    struct Active: Sendable, Equatable {
        var base: URL
        var username: String
        var credential: HubDeviceCredential
        var me: HubMe
        var carried: HubCarried?
    }

    /// Direct sign-ins (every store passes through), a Magpie server, or a Magpie server that signed this device out
    /// (every store reads empty: the sign-in shows, never the direct account behind it).
    enum Mode: Sendable, Equatable {
        case direct
        case hub(Active)
        case signedOut
    }

    private let state = OSAllocatedUnfairLock<Mode>(initialState: .direct)
    /// The renewed Aurral login of the synthesized connection, in memory only (never the Keychain).
    private let aurralLogin = OSAllocatedUnfairLock<AurralLogin?>(initialState: nil)

    init() {}

    var mode: Mode { state.withLock { $0 } }
    /// The Magpie server in use (nil: direct, or signed out).
    var active: Active? { if case .hub(let a) = mode { a } else { nil } }
    /// Not direct: the stores answer for the Magpie server (or with nothing).
    var isActive: Bool { mode != .direct }
    func set(_ mode: Mode) {
        state.withLock { $0 = mode }
        if active == nil { aurralLogin.withLock { $0 = nil } }
    }
    func update(_ change: @Sendable (inout Active) -> Void) {
        state.withLock { if case .hub(var a) = $0 { change(&a); $0 = .hub(a) } }
    }

    var renewedAurralLogin: AurralLogin? { aurralLogin.withLock { $0 } }
    func keepAurralLogin(_ login: AurralLogin?) { aurralLogin.withLock { $0 = login } }

    /// What a store answers: the direct store's value, the synthesized one, or nothing (signed out).
    func read<T>(direct: () -> T?, hub: (Active) -> T?) -> T? {
        switch mode {
        case .direct: direct()
        case .hub(let a): hub(a)
        case .signedOut: nil
        }
    }
}

/// Saving a sign-in in Magpie server mode: refused (the server keeps them, D-P12); nothing is written.
struct HubModeKeepsSignIns: Error, Equatable {}

extension HubBox.Active {
    func service(_ kind: HubServiceKind) -> HubService { me.service(kind) }
    func ready(_ kind: HubServiceKind) -> Bool { me.service(kind).state == .ready }

    /// `<hub>/hub/<kind>` (path kept).
    func base(_ kind: HubServiceKind) -> URL? { HubPlaceholders.base(kind, hub: base) }

    /// The library: Navidrome when ready; with Navidrome not set up and Aurral ready, the Aurral library flavour (its
    /// session is Aurral's synthesized connection; see `aurralConnection`).
    var libraryKind: HubServiceKind? {
        if ready(.navidrome) { return .navidrome }
        if service(.navidrome).state == .notSetUp, ready(.aurral) { return .aurral }
        return nil
    }

    /// Navidrome's session: endpoint `<hub>/hub/navidrome`, the Magpie username and the library key (the server
    /// answers `auth/login` itself and hands the client `md5(libraryKey + salt)`, so stream and cover URLs work without
    /// headers; §4.2, §4.5).
    var librarySession: SavedSession? {
        guard libraryKind == .navidrome, let base = base(.navidrome) else { return nil }
        return SavedSession(endpoint: ServerEndpoint(bases: [base]),
                            credentials: NavidromeCredentials(username: username, password: credential.libraryKey))
    }

    /// Aurral (Discover, and the library when Navidrome isn't set up): `<hub>/hub/aurral`, the Magpie username and
    /// Aurral's placeholder password; the emulated login answers with the placeholder session.
    var aurralConnection: AurralConnection? {
        guard ready(.aurral), let base = base(.aurral) else { return nil }
        return AurralConnection(base: base, username: username, password: HubPlaceholders.aurralPassword, login: nil)
    }

    var lidarrConnection: LidarrConnection? {
        guard ready(.lidarr), let instance = service(.lidarr).instance, let base = base(.lidarr) else { return nil }
        return LidarrConnection(base: base, apiKey: HubPlaceholders.lidarrKey(instance: instance))
    }

    var slskdConnection: SlskdConnection? {
        guard ready(.slskd), let instance = service(.slskd).instance, let base = base(.slskd) else { return nil }
        return SlskdConnection(base: base, apiKey: HubPlaceholders.slskdKey(instance: instance))
    }

    var audioMuseConnection: AudioMuseConnection? {
        guard ready(.audiomuse), let base = base(.audiomuse) else { return nil }
        return AudioMuseConnection(base: base, username: username, password: HubPlaceholders.audioMusePassword)
    }

    /// ListenBrainz's placeholder token, when the server holds this user's token and no direct play waits (D-P27).
    var listenBrainzToken: String? {
        guard ready(.listenbrainz), carried?.listenBrainzHeld != true else { return nil }
        return HubPlaceholders.listenBrainzToken
    }

    /// The instance of the service the library plays from.
    var libraryInstance: String? { libraryKind.flatMap { service($0).instance } }

    /// The carried keys apply only while the library is the instance they were proven against (D-P24, D-P15).
    var carriedForLibrary: HubCarried? {
        guard let carried, let instance = libraryInstance, carried.libraryInstance == instance else { return nil }
        return carried
    }
}

// MARK: - The switched stores

struct HubSwitchedSessionStore: SessionStoring {
    let direct: any SessionStoring
    let box: HubBox
    func save(endpoint: ServerEndpoint, credentials: NavidromeCredentials) throws {
        guard !box.isActive else { throw HubModeKeepsSignIns() }
        try direct.save(endpoint: endpoint, credentials: credentials)
    }
    func load() -> SessionLoad {
        guard box.isActive else { return direct.load() }
        return box.active?.librarySession.map(SessionLoad.session) ?? .none
    }
    func clear() { if !box.isActive { direct.clear() } }
    func accountHere() -> SessionAccount? { box.isActive ? nil : direct.accountHere() }
    func accountRead() -> SessionAccountRead { box.isActive ? .unknown : direct.accountRead() }
}

struct HubSwitchedLidarrStore: LidarrConnectionStoring {
    let direct: any LidarrConnectionStoring
    let box: HubBox
    func save(_ connection: LidarrConnection) throws {
        guard !box.isActive else { throw HubModeKeepsSignIns() }
        try direct.save(connection)
    }
    func load() -> LidarrConnection? { box.read(direct: direct.load, hub: \.lidarrConnection) }
    func clear() { if !box.isActive { direct.clear() } }
    func changedElsewhere() -> Bool { box.isActive ? false : direct.changedElsewhere() }
}

struct HubSwitchedTokenStore: ListenBrainzTokenStoring {
    let direct: any ListenBrainzTokenStoring
    let box: HubBox
    func save(_ token: String) throws {
        guard !box.isActive else { throw HubModeKeepsSignIns() }
        try direct.save(token)
    }
    func load() -> String? { box.read(direct: direct.load, hub: \.listenBrainzToken) }
    func clear() { if !box.isActive { direct.clear() } }
}

struct HubSwitchedSlskdStore: SlskdConnectionStoring {
    let direct: any SlskdConnectionStoring
    let box: HubBox
    func save(_ connection: SlskdConnection) throws {
        guard !box.isActive else { throw HubModeKeepsSignIns() }
        try direct.save(connection)
    }
    func load() -> SlskdConnection? { box.read(direct: direct.load, hub: \.slskdConnection) }
    func clear() { if !box.isActive { direct.clear() } }
}

struct HubSwitchedAudioMuseStore: AudioMuseConnectionStoring {
    let direct: any AudioMuseConnectionStoring
    let box: HubBox
    func save(_ connection: AudioMuseConnection) throws {
        guard !box.isActive else { throw HubModeKeepsSignIns() }
        try direct.save(connection)
    }
    func load() -> AudioMuseConnection? { box.read(direct: direct.load, hub: \.audioMuseConnection) }
    func clear() { if !box.isActive { direct.clear() } }
}

/// Aurral's: a renewed login in Magpie server mode is kept in memory only (`HubBox`), for the synthesized account.
struct HubSwitchedAurralStore: AurralConnectionStoring {
    let direct: any AurralConnectionStoring
    let box: HubBox
    func save(_ connection: AurralConnection) throws {
        guard box.isActive else { return try direct.save(connection) }
        guard connection.account == box.active?.aurralConnection?.account else { throw HubModeKeepsSignIns() }
        box.keepAurralLogin(connection.login)
    }
    func load() -> AurralConnection? {
        box.read(direct: direct.load) { active in
            guard var connection = active.aurralConnection else { return nil }
            connection.login = box.renewedAurralLogin
            return connection
        }
    }
    func clear() {
        if box.isActive { box.keepAurralLogin(nil) } else { direct.clear() }
    }
    func removeLegacyKey() -> URL? { box.isActive ? nil : direct.removeLegacyKey() }
    func isLocked() -> Bool { box.isActive ? false : direct.isLocked() }
    func saveRenewed(_ connection: AurralConnection) throws {
        guard box.isActive else { return try direct.saveRenewed(connection) }
        try save(connection)
    }
    func saveRefused(_ connection: AurralConnection, refusedPassword: String?) throws {
        guard box.isActive else { return try direct.saveRefused(connection, refusedPassword: refusedPassword) }
        box.keepAurralLogin(nil)   // the server refused its sign-in: `me` says so, and the next read asks again
    }
}

/// The direct stores behind the switches: read for "earlier sign-ins" (D-P27) and cleared by a Magpie server sign-out.
struct HubDirectStores {
    var session: any SessionStoring
    var lidarr: any LidarrConnectionStoring
    var token: any ListenBrainzTokenStoring
    var aurral: any AurralConnectionStoring

    /// A direct library sign-in is still on this device.
    var hasLibrarySignIn: Bool {
        if case .session = session.load() { return true }
        return aurral.load() != nil
    }
}
