import AurralKit
import Foundation
import MagpieCore
import NavidromeKit

/// Round 32 K1 (owner, 2026-12-06, Q3: "all login settings can either be synchronised or allowed to be independent"):
/// this iPhone or iPad keeps its sign-ins to itself (the default, as before) or shares them through iCloud Keychain
/// with the other iPhones and iPads on the Apple ID that also chose to (D436). Shared together: the music server
/// (Navidrome), Lidarr, Aurral (address, user and password: never the session token, D438), ListenBrainz and slskd.
/// Never shared: the Aurral session, plain-http consent, the Allow changes switches, the Lidarr and Finds set-up, the
/// ledger (all in UserDefaults or files, which this never touches, D439).
///
/// The choice is one flag in this device's settings (`defaultsKey`, never in the settings snapshot); every sign-in store
/// reads it at each call (`keychain(service:backend:defaults:)`), so the stores built at launch follow it. Moving is
/// persist-then-remove (`KeychainStore.move`, D437): the copies are written and read back, then the flag changes, then
/// the originals go (each only if unchanged); a kill in between leaves both readable, and `finishUnfinishedMove` tidies
/// at the next launch.
struct SignInSharing: @unchecked Sendable {   // immutable; `UserDefaults` is thread-safe (see `SharedFlag`)
    /// This device shares its sign-ins (absent: separate).
    static let defaultsKey = "magpie.signIns.sharedHere"
    /// Fix round 1 (KL2): "Only This iPhone/iPad" was chosen here: Connect doesn't offer the shared sign-in again until
    /// sharing is turned on in Settings.
    static let declinedKey = "magpie.signIns.declinedHere"

    /// Every sign-in item that moves (one Keychain service): Navidrome's address and credentials, Lidarr, ListenBrainz,
    /// slskd and Aurral. The Aurral session (`AurralConnectionStore.sessionKey`) is not among them.
    static let signInKeys = [SessionStore.endpointKey, SessionStore.credentialsKey, LidarrConnectionStore.key,
                             ListenBrainzTokenStore.key, SlskdConnectionStore.key, AurralConnectionStore.key,
                             AudioMuseConnectionStore.key]

    /// The sign-ins' Keychain store (its mode follows `defaults`).
    let keychain: KeychainStore
    let defaults: UserDefaults

    static let standard = SignInSharing(keychain: SessionStore.standard.keychain, defaults: .standard)

    /// A Keychain store whose mode is this device's choice, read at every call. Fix round 2 (N1, replacing round 1's
    /// protected-data trigger): the flag absent means "never chose"; a local Keychain probe then settles it. Readable
    /// (anything but "locked"): this device is separate, and the flag is written as such. Locked (before first unlock,
    /// when the settings may read empty too): the mode is unknown and every call fails as locked, never reads "local".
    static func keychain(service: String, backend: any KeychainBackend, defaults: UserDefaults) -> KeychainStore {
        let flag = SharedFlag(defaults, probe: KeychainStore(service: service, mode: .local, backend: backend))
        return KeychainStore(service: service, backend: backend) { flag.mode }
    }

    /// Fix round 2 (m2): runs `body` with every sign-in store on `defaults` held to this device's own items, in memory
    /// only (the flag isn't touched, so a kill part-way leaves sharing as it was).
    func whileLocalOnly(_ body: () -> Void) {
        LocalOnly.begin(defaults)
        defer { LocalOnly.end(defaults) }
        body()
    }

    /// This device shares its sign-ins.
    var isOn: Bool { defaults.bool(forKey: Self.defaultsKey) }

    /// Fix round 1 (KL2).
    var declinedHere: Bool { defaults.bool(forKey: Self.declinedKey) }

    /// What goes to iCloud Keychain for `key`: the Aurral connection without its session; the credentials paired with
    /// this device's own addresses (fix round 1, KM2: credentials from a build before round 32 are plain); the rest as
    /// kept.
    func shareable(_ key: String, _ data: Data) -> Data? {
        switch key {
        case AurralConnectionStore.key:
            return AurralConnectionStore.withoutSession(data)
        case SessionStore.credentialsKey:
            let local = keychain.pinned(to: .local)
            guard let saved = SessionStore.decode(endpoint: try? local.get(SessionStore.endpointKey), credentials: data,
                                                  allowsPlain: true) else { return nil }
            return try? SessionStore.pairedData(saved.endpoint, saved.credentials)
        default:
            return data
        }
    }

    /// Shares this device's sign-ins: they replace the shared ones (a sign-in this device doesn't have is left as
    /// iCloud holds it, so this device picks it up), then the local copies go. Throws, changing nothing (fix round 1,
    /// KM2: what it wrote to iCloud is put back), when a copy couldn't be written or read back.
    func turnOn() throws {
        guard !isOn else { return }
        try AurralConnectionStore(keychain: keychain.pinned(to: .local)).keepSessionLocally()
        try keychain.move(Self.signInKeys, from: .local, to: .shared, transform: shareable,
                          between: {
                              defaults.set(true, forKey: Self.defaultsKey)
                              defaults.removeObject(forKey: Self.declinedKey)
                          })
    }

    /// Keeps the sign-ins on this device again: the shared ones are copied here (left in iCloud for the other devices),
    /// and a local leftover iCloud no longer holds (signed out elsewhere) goes, so nothing signed out comes back.
    func turnOff() throws {
        guard isOn else { return }
        let result = try keychain.move(Self.signInKeys, from: .shared, to: .local, removingSource: false,
                                       between: { defaults.set(false, forKey: Self.defaultsKey) })
        let local = keychain.pinned(to: .local)
        for key in Self.signInKeys where !result.moved.contains(key) { try? local.remove(key) }
        if !result.moved.contains(AurralConnectionStore.key) { try? local.remove(AurralConnectionStore.sessionKey) }
    }

    /// Ruling c1, reworked in fix round 1 (KM5): Connect's "Use sign-ins from your iPhone" on a device that doesn't
    /// share yet, called only after the sign-in succeeded (with sharing off, so it was saved here). The shared sign-ins
    /// stay as iCloud holds them: only a sign-in iCloud lacks (or holds unreadable, KL7) is copied there and read back,
    /// then the flag, then each local copy iCloud holds the same goes. A failure before the flag puts iCloud back and
    /// leaves this device signed in on its own.
    func join() throws {
        guard !isOn else { return }
        let local = keychain.pinned(to: .local), shared = keychain.pinned(to: .shared)
        let missing = Self.signInKeys.filter { key in
            guard let data = try? shared.get(key) else { return true }
            return !Self.isValid(key, data)
        }
        try AurralConnectionStore(keychain: local).keepSessionLocally()
        try keychain.move(missing, from: .local, to: .shared, removingSource: false, transform: shareable,
                          between: {
                              defaults.set(true, forKey: Self.defaultsKey)
                              defaults.removeObject(forKey: Self.declinedKey)
                          })
        tidyLocalCopies()
    }

    /// "Only This iPhone/iPad" at sign-out: this device stops sharing (nothing copied back but the ListenBrainz token,
    /// fix round 1 KM6: a sign-out here has always kept it) and the shared sign-ins stay for the others; Connect stops
    /// offering them here (KL2).
    func stopSharingHere(declining: Bool = true) {
        if isOn, let token = try? keychain.pinned(to: .shared).get(ListenBrainzTokenStore.key),
           Self.isValid(ListenBrainzTokenStore.key, token) {
            try? keychain.pinned(to: .local).set(token, for: ListenBrainzTokenStore.key)
        }
        defaults.set(false, forKey: Self.defaultsKey)
        if declining { defaults.set(true, forKey: Self.declinedKey) }
    }

    /// The music server sign-in iCloud Keychain holds (Connect's "Use sign-ins from your iPhone"), if any.
    func sharedSession() -> SavedSession? {
        SessionStore(keychain: keychain.pinned(to: .shared)).load().saved
    }

    /// A launch after a move a kill interrupted (the flag says shared, local copies remain): each local copy iCloud holds
    /// unchanged goes; one iCloud doesn't hold, or holds otherwise, stays (when in doubt, nothing is removed). A locked
    /// Keychain reads as nothing and removes nothing (the next launch tries again).
    func finishUnfinishedMove() {
        guard isOn else { return }
        tidyLocalCopies()
    }

    private func tidyLocalCopies() {
        let local = keychain.pinned(to: .local), shared = keychain.pinned(to: .shared)
        for key in Self.signInKeys {
            guard let mine = try? local.get(key), let theirs = try? shared.get(key),
                  holdsTheSame(key, mine: mine, shared: theirs) else { continue }
            if key == AurralConnectionStore.key {
                guard (try? AurralConnectionStore(keychain: local).keepSessionLocally()) != nil else { continue }
            }
            try? local.remove(key)
        }
    }

    /// iCloud holds what this device would have shared for `key`. JSON-encoded items are compared decoded (JSON's key
    /// order isn't stable from one encoding to the next): the Aurral connection without its session, the credentials
    /// with their addresses' fingerprint. The rest byte for byte.
    func holdsTheSame(_ key: String, mine: Data, shared: Data) -> Bool {
        let decoder = JSONDecoder()
        switch key {
        case AurralConnectionStore.key:
            guard var local = try? decoder.decode(AurralConnection.self, from: mine),
                  let theirs = try? decoder.decode(AurralConnection.self, from: shared) else { return false }
            local.login = nil
            return local == theirs
        case SessionStore.endpointKey:
            guard let local = try? decoder.decode(ServerEndpoint.self, from: mine),
                  let theirs = try? decoder.decode(ServerEndpoint.self, from: shared) else { return mine == shared }
            return local.bases == theirs.bases
        case SessionStore.credentialsKey:
            guard let ours = (try? decoder.decode(SessionStore.PairedCredentials.self, from: mine))
                    ?? shareable(key, mine).flatMap({ try? decoder.decode(SessionStore.PairedCredentials.self, from: $0) }),
                  let theirs = try? decoder.decode(SessionStore.PairedCredentials.self, from: shared) else { return false }
            return ours.endpoint == theirs.endpoint && ours.credentials.username == theirs.credentials.username
                && ours.credentials.password == theirs.credentials.password
        default:
            return mine == shared
        }
    }

    /// Fix round 1 (KL7): a shared item that reads as a sign-in of its kind (bounded, decodable, a web address).
    static func isValid(_ key: String, _ data: Data) -> Bool {
        guard let data = SignInItems.bounded(data) else { return false }
        let decoder = JSONDecoder()
        switch key {
        case SessionStore.endpointKey:
            return (try? decoder.decode(ServerEndpoint.self, from: data)).map(SignInItems.isServer) ?? false
        case SessionStore.credentialsKey:
            return (try? decoder.decode(SessionStore.PairedCredentials.self, from: data)) != nil
        case LidarrConnectionStore.key:
            return (try? decoder.decode(LidarrConnection.self, from: data)).map { SignInItems.isServer($0.base) } ?? false
        case SlskdConnectionStore.key:
            return (try? decoder.decode(SlskdConnection.self, from: data)).map { SignInItems.isServer($0.base) } ?? false
        case AudioMuseConnectionStore.key:
            return (try? decoder.decode(AudioMuseConnection.self, from: data)).map { SignInItems.isServer($0.base) } ?? false
        case AurralConnectionStore.key:
            return (try? decoder.decode(AurralConnection.self, from: data)).map { SignInItems.isServer($0.base) } ?? false
        case ListenBrainzTokenStore.key:
            return !(String(data: data, encoding: .utf8) ?? "").isEmpty
        default:
            return false
        }
    }
}

/// The flag, read from any thread by the sign-in stores. `UserDefaults` is thread-safe (Apple's documentation) but the
/// SDK doesn't mark it `Sendable`.
private final class SharedFlag: @unchecked Sendable {
    private let defaults: UserDefaults
    private let probe: KeychainStore
    init(_ defaults: UserDefaults, probe: KeychainStore) { self.defaults = defaults; self.probe = probe }

    /// Fix round 2 (N1): nil (locked) only while the flag is absent and the local Keychain answers "locked".
    var mode: KeychainStore.Mode? {
        if LocalOnly.isActive(defaults) { return .local }
        if let value = defaults.object(forKey: SignInSharing.defaultsKey) as? Bool { return value ? .shared : .local }
        let found: Bool
        do { found = try probe.get(SessionStore.endpointKey) != nil } catch let error as KeychainError where error.isLocked {
            return nil
        } catch {
            return .local   // re-review P2: an odd answer is read as separate here, never written down
        }
        // Re-review P2: written only when this device's own item answered, so the Keychain was readable for certain
        // (a "not found" before first unlock, or with unreadable preferences, writes nothing).
        if found { defaults.set(false, forKey: SignInSharing.defaultsKey) }   // never chose: separate, said explicitly
        return .local
    }
}

/// Fix round 2 (m2): the settings whose sign-in stores are held to this device's own items for now (in memory).
private enum LocalOnly {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var active: [ObjectIdentifier: Int] = [:]

    static func begin(_ defaults: UserDefaults) { lock.withLock { active[ObjectIdentifier(defaults), default: 0] += 1 } }
    static func end(_ defaults: UserDefaults) {
        lock.withLock {
            let id = ObjectIdentifier(defaults)
            active[id] = (active[id] ?? 1) - 1
            if active[id] == 0 { active[id] = nil }
        }
    }
    static func isActive(_ defaults: UserDefaults) -> Bool { lock.withLock { active[ObjectIdentifier(defaults)] != nil } }
}

/// Round 32 K1 (D440): what Connect offers when iCloud Keychain holds a music server sign-in. Fix round 1 (KL2): the
/// server's host and the username, without control or direction characters (another device wrote them).
struct SharedSignInOffer: Equatable, Sendable {
    var username: String
    var host: String

    init(username: String, host: String) {
        self.username = Self.plain(username)
        self.host = Self.plain(host)
    }

    init(_ saved: SavedSession) {
        self.init(username: saved.credentials.username, host: saved.endpoint.bases.first?.host ?? "")
    }

    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter {
            !$0.properties.isBidiControl && $0.properties.generalCategory != .control
                && $0.properties.generalCategory != .format
        }).prefix(120))
    }
}

/// Round 32 K1 (plan §8.2): the words. This device's name comes from `DeviceCopy` (I2, D450). Two strings name both
/// devices on purpose ("your iPhone and iPad"); the phone-word scan skips just those lines (marked).
enum SignInSharingCopy {
    static let toggle = "Share sign-ins with your other devices"
    static let footer = "Your sign-ins for your music server, Lidarr, Aurral, ListenBrainz and slskd are kept in your "
        + "iCloud Keychain, so your iPhone and iPad can use the same ones. Each device still asks before sending a "   // DeviceCopy: both devices
        + "password unencrypted, and still needs its own OK to change your library."
    /// Fix round 1 (KL3): while it's on, what turning it off does.
    static func footer(sharing: Bool) -> String {
        sharing ? footer + " Turning this off keeps them in iCloud for your other devices. To remove them, sign out "
            + "everywhere." : footer
    }
    /// Not in the plan: the switch's move failed (a locked or full Keychain), so nothing changed.
    static let couldNotChange = "Your sign-ins stayed where they were. Try again in a moment."
    static let signOutTitle = "Sign out everywhere?"
    /// Ruling c3 (controller, 2026-12-06): today's downloads warning is kept after the plan's line.
    static func signOutMessage(on device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "Your iPhone and iPad share these sign-ins. Songs downloaded to \(DeviceCopy.words(for: device).thisPhone) "   // DeviceCopy: both devices
            + "will be removed."
    }
    /// Fix round 1 (KM6 / TR-M3): under a disconnect on a device that shares.
    static let disconnectsOthers = "Your other iPhone or iPad that shares sign-ins will be disconnected too."
    /// Ruling c1: under Connect's row on a device that doesn't share yet ("This iPad will then share its sign-ins with
    /// your iPhone too.").
    static func willShare(on device: DeviceCopy.Device = DeviceCopy.current) -> String {
        DeviceCopy.capitalised(DeviceCopy.words(for: device).thisIPhone) + " will then share its sign-ins with "
            + DeviceCopy.words(for: device == .pad ? .phone : .pad).yourIPhone + " too."
    }
    static let signOutEverywhere = "Sign Out Everywhere"
    /// "Only This iPhone" / "Only This iPad".
    static func onlyThisDevice(on device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "Only " + DeviceCopy.capitalised(DeviceCopy.words(for: device).thisIPhone)
    }
    /// The other device's name: the plan's "your iPhone" on an iPad, and "your iPad" on an iPhone.
    static func useSignIns(on device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "Use sign-ins from " + DeviceCopy.words(for: device == .pad ? .phone : .pad).yourIPhone
    }
    static func signedInAs(_ username: String) -> String { "Signed in as \(username)" }
    /// Fix round 1 (KL2): with the server's host.
    static func signedInAs(_ username: String, host: String) -> String {
        host.isEmpty ? signedInAs(username) : "Signed in as \(username) on \(host)"
    }
}
