import Foundation
import MagpieCore

/// Round 41 A2 (owner, 2026-12-16; D605): the owner's AudioMuse-AI: its address and an ordinary account's username and
/// password (both empty when it has no sign-in). Never the API token (an administrator's key). A refused password is
/// forgotten here (kept empty) and the page says "Sign in again".
struct AudioMuseConnection: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
                            CustomReflectable {
    var base: URL
    var username: String
    var password: String

    /// A name with no password: the sign-in was refused, or this copy never had one.
    var needsSignIn: Bool { !username.isEmpty && password.isEmpty }

    // Never prints the name or the password.
    var description: String { "AudioMuseConnection(\(Redactor.sanitize(base)))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["base": Redactor.sanitize(base)]) }
}

/// Where the AudioMuse-AI connection is kept. Tests substitute their own.
protocol AudioMuseConnectionStoring: Sendable {
    func save(_ connection: AudioMuseConnection) throws
    func load() -> AudioMuseConnection?
    func clear()
}

/// Kept in the Keychain beside the others (same service, so it follows the iCloud choice, D436–D439), never in
/// UserDefaults. The password is in this item and nowhere else.
struct AudioMuseConnectionStore: AudioMuseConnectionStoring {
    let keychain: KeychainStore

    static let standard = AudioMuseConnectionStore(keychain: SessionStore.standard.keychain)

    static let key = "audiomuse.connection"

    func save(_ connection: AudioMuseConnection) throws {
        try keychain.set(JSONEncoder().encode(connection), for: Self.key)
    }

    func load() -> AudioMuseConnection? {
        guard let data = SignInItems.bounded(try? keychain.get(Self.key)),
              let connection = try? JSONDecoder().decode(AudioMuseConnection.self, from: data),
              SignInItems.isServer(connection.base) else { return nil }
        return connection
    }

    func clear() { try? keychain.remove(Self.key) }
}

/// Tests: kept in memory.
final class InMemoryAudioMuseStore: AudioMuseConnectionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: AudioMuseConnection?
    init(_ connection: AudioMuseConnection? = nil) { saved = connection }
    func save(_ connection: AudioMuseConnection) throws { lock.withLock { saved = connection } }
    func load() -> AudioMuseConnection? { lock.withLock { saved } }
    func clear() { lock.withLock { saved = nil } }
}
