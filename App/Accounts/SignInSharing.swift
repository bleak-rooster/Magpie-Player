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
/// the originals go; a kill in between leaves both readable, and `finishUnfinishedMove` tidies at the next launch.
struct SignInSharing: @unchecked Sendable {   // immutable; `UserDefaults` is thread-safe (see `SharedFlag`)
    /// This device shares its sign-ins (absent: separate).
    static let defaultsKey = "magpie.signIns.sharedHere"

    /// Every sign-in item that moves (one Keychain service): Navidrome's address and credentials, Lidarr, ListenBrainz,
    /// slskd and Aurral. The Aurral session (`AurralConnectionStore.sessionKey`) is not among them.
    static let signInKeys = [SessionStore.endpointKey, SessionStore.credentialsKey, LidarrConnectionStore.key,
                             ListenBrainzTokenStore.key, SlskdConnectionStore.key, AurralConnectionStore.key]

    /// The sign-ins' Keychain store (its mode follows `defaults`).
    let keychain: KeychainStore
    let defaults: UserDefaults

    static let standard = SignInSharing(keychain: SessionStore.standard.keychain, defaults: .standard)

    /// A Keychain store whose mode is this device's choice, read at every call.
    static func keychain(service: String, backend: any KeychainBackend, defaults: UserDefaults) -> KeychainStore {
        let flag = SharedFlag(defaults)
        return KeychainStore(service: service, backend: backend) { flag.isOn ? .shared : .local }
    }

    /// This device shares its sign-ins.
    var isOn: Bool { defaults.bool(forKey: Self.defaultsKey) }

    /// What goes to iCloud Keychain for `key`: the Aurral connection without its session; the rest as kept.
    static func shareable(_ key: String, _ data: Data) -> Data? {
        key == AurralConnectionStore.key ? AurralConnectionStore.withoutSession(data) : data
    }

    /// Shares this device's sign-ins: they replace the shared ones (a sign-in this device doesn't have is left as
    /// iCloud holds it, so this device picks it up), then the local copies go. Throws, changing nothing here, when a
    /// copy couldn't be written or read back.
    func turnOn() throws {
        guard !isOn else { return }
        try AurralConnectionStore(keychain: keychain.pinned(to: .local)).keepSessionLocally()
        try keychain.move(Self.signInKeys, from: .local, to: .shared, transform: Self.shareable,
                          between: { defaults.set(true, forKey: Self.defaultsKey) })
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

    /// Ruling c1 (controller, 2026-12-06): what `join` changed, so a failed sign-in can put it all back.
    struct Join {
        /// This device's own items before (the keys it held, and whether it kept an Aurral session apart).
        fileprivate var local: [String: Data]
        fileprivate var hadKeptSession: Bool
        /// Keys copied to iCloud that it didn't hold.
        fileprivate var added: [String]
    }

    /// Ruling c1: Connect's "Use sign-ins from your iPhone" on a device that doesn't share yet. Unlike `turnOn`, the
    /// shared sign-ins stay as iCloud holds them (they are what is being used): only a sign-in iCloud lacks is copied
    /// there (persist first), then the flag, then this device's own copies go. Nil when sharing was already on.
    func join() throws -> Join? {
        guard !isOn else { return nil }
        let local = keychain.pinned(to: .local), shared = keychain.pinned(to: .shared)
        var mine: [String: Data] = [:]
        var missing: [String] = []
        for key in Self.signInKeys {
            if let data = try local.get(key) { mine[key] = data }
            if try shared.get(key) == nil { missing.append(key) }
        }
        let hadKeptSession = try local.get(AurralConnectionStore.sessionKey) != nil
        try AurralConnectionStore(keychain: local).keepSessionLocally()
        let result = try keychain.move(missing, from: .local, to: .shared, removingSource: false, transform: Self.shareable,
                                       between: { defaults.set(true, forKey: Self.defaultsKey) })
        for key in mine.keys { try? local.remove(key) }
        return Join(local: mine, hadKeptSession: hadKeptSession, added: result.moved)
    }

    /// Ruling c1: the sign-in after `join` failed: this device's own items are written back first, then sharing goes
    /// off here, then what `join` added to iCloud is removed, so nothing is left behind.
    func undo(_ join: Join) {
        let local = keychain.pinned(to: .local), shared = keychain.pinned(to: .shared)
        for (key, data) in join.local { try? local.set(data, for: key) }
        defaults.set(false, forKey: Self.defaultsKey)
        for key in join.added { try? shared.remove(key) }
        if !join.hadKeptSession { try? local.remove(AurralConnectionStore.sessionKey) }
    }

    /// "Only This iPhone/iPad" at sign-out: this device stops sharing (nothing copied back: it is signing out) and the
    /// shared sign-ins stay for the others.
    func stopSharingHere() {
        defaults.set(false, forKey: Self.defaultsKey)
    }

    /// The music server sign-in iCloud Keychain holds (Connect's "Use sign-ins from your iPhone"), if any.
    func sharedSession() -> SavedSession? {
        SessionStore(keychain: keychain.pinned(to: .shared)).load().saved
    }

    /// A launch after a move a kill interrupted (the flag says shared, local copies remain): each local copy iCloud holds
    /// unchanged goes; one iCloud doesn't hold, or holds otherwise, stays (when in doubt, nothing is removed). A locked
    /// Keychain reads as nothing and removes nothing.
    func finishUnfinishedMove() {
        guard isOn else { return }
        let local = keychain.pinned(to: .local), shared = keychain.pinned(to: .shared)
        for key in Self.signInKeys {
            guard let mine = try? local.get(key), let theirs = try? shared.get(key),
                  Self.holdsTheSame(key, mine: mine, shared: theirs) else { continue }
            if key == AurralConnectionStore.key {
                guard (try? AurralConnectionStore(keychain: local).keepSessionLocally()) != nil else { continue }
            }
            try? local.remove(key)
        }
    }

    /// iCloud holds what this device would have shared for `key`. The Aurral connection is compared decoded (without
    /// its session): JSON's key order isn't stable from one encoding to the next. The rest are copied byte for byte.
    static func holdsTheSame(_ key: String, mine: Data, shared: Data) -> Bool {
        guard key == AurralConnectionStore.key else { return mine == shared }
        let decoder = JSONDecoder()
        guard var local = try? decoder.decode(AurralConnection.self, from: mine),
              let theirs = try? decoder.decode(AurralConnection.self, from: shared) else { return false }
        local.login = nil
        return local == theirs
    }
}

/// The flag, read from any thread by the sign-in stores. `UserDefaults` is thread-safe (Apple's documentation) but the
/// SDK doesn't mark it `Sendable`.
private final class SharedFlag: @unchecked Sendable {
    private let defaults: UserDefaults
    init(_ defaults: UserDefaults) { self.defaults = defaults }
    var isOn: Bool { defaults.bool(forKey: SignInSharing.defaultsKey) }
}

/// Round 32 K1 (D440): what Connect offers when this device shares sign-ins and iCloud Keychain holds one.
struct SharedSignInOffer: Equatable, Sendable {
    var username: String
}

/// Round 32 K1 (plan §8.2): the words. This device's name comes from `DeviceCopy` (I2, D450). The footer and the
/// sign-out message name both devices on purpose ("your iPhone and iPad"), so this file stays out of the phone-word scan.
enum SignInSharingCopy {
    static let toggle = "Share sign-ins with your other devices"
    static let footer = "Your sign-ins for your music server, Lidarr, Aurral, ListenBrainz and slskd are kept in your "
        + "iCloud Keychain, so your iPhone and iPad can use the same ones. Each device still asks before sending a "
        + "password unencrypted, and still needs its own OK to change your library."
    /// Not in the plan: the switch's move failed (a locked or full Keychain), so nothing changed.
    static let couldNotChange = "Your sign-ins stayed where they were. Try again in a moment."
    static let signOutTitle = "Sign out everywhere?"
    /// Ruling c3 (controller, 2026-12-06): today's downloads warning is kept after the plan's line.
    static func signOutMessage(on device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "Your iPhone and iPad share these sign-ins. Songs downloaded to \(DeviceCopy.words(for: device).thisPhone) "
            + "will be removed."
    }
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
}
