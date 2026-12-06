import Foundation
import MagpieCore

/// The owner's Lidarr: its address and API key.
struct LidarrConnection: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
                        CustomReflectable {
    var base: URL
    var apiKey: String
    /// Round 32 K1 fix round 1 (KM4): a fresh id for each connect (stamped by the store), so a device sharing sign-ins
    /// can tell a Lidarr connected again elsewhere (same address) from the one it allowed changes for.
    var link: String?

    /// The link is bookkeeping, not part of which Lidarr this is.
    static func == (a: LidarrConnection, b: LidarrConnection) -> Bool { a.base == b.base && a.apiKey == b.apiKey }

    // Y6 fix M6: never prints the key.
    var description: String { "LidarrConnection(\(Redactor.sanitize(base)))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["base": Redactor.sanitize(base)]) }
}

/// Where the Lidarr connection is kept. Tests substitute their own.
protocol LidarrConnectionStoring: Sendable {
    func save(_ connection: LidarrConnection) throws
    func load() -> LidarrConnection?
    func clear()
    /// Round 32 K1 fix round 1 (KM4): the saved Lidarr isn't the connection this device last saw (connected again on
    /// another device); notes it as seen.
    func changedElsewhere() -> Bool
}

extension LidarrConnectionStoring {
    /// Stores only this device writes (tests' own).
    func changedElsewhere() -> Bool { false }
}

/// Kept in the Keychain next to the Navidrome session (same service), never in UserDefaults.
struct LidarrConnectionStore: LidarrConnectionStoring {
    let keychain: KeychainStore

    static let standard = LidarrConnectionStore(keychain: SessionStore.standard.keychain)

    static let key = "lidarr.connection"
    /// Round 32 K1 fix round 1 (KM4): the link of the connection this device last saw, this device only.
    static let seenKey = "lidarr.seenLink"

    func save(_ connection: LidarrConnection) throws {
        var stamped = connection
        if stamped.link == nil { stamped.link = UUID().uuidString }   // a new connect: a new link (KM4)
        try keychain.set(JSONEncoder().encode(stamped), for: Self.key)
        try? keychain.pinned(to: .local).set(Data((stamped.link ?? "").utf8), for: Self.seenKey)
    }

    func load() -> LidarrConnection? {
        guard let data = SignInItems.bounded(try? keychain.get(Self.key)),
              let connection = try? JSONDecoder().decode(LidarrConnection.self, from: data),
              SignInItems.isServer(connection.base) else { return nil }   // K1 fix round 1 (KL1)
        return connection
    }

    func clear() { try? keychain.remove(Self.key) }

    func changedElsewhere() -> Bool {
        guard let current = load() else { return false }
        let local = keychain.pinned(to: .local)
        let seen = (try? local.get(Self.seenKey)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) }
        let link = current.link ?? ""
        guard seen != link, !(seen == nil && link.isEmpty) else { return false }
        try? local.set(Data(link.utf8), for: Self.seenKey)
        return true
    }
}

/// The optional ListenBrainz user token (Settings). Keychain only.
protocol ListenBrainzTokenStoring: Sendable {
    func save(_ token: String) throws
    func load() -> String?
    func clear()
}

struct ListenBrainzTokenStore: ListenBrainzTokenStoring {
    let keychain: KeychainStore

    static let standard = ListenBrainzTokenStore(keychain: SessionStore.standard.keychain)

    static let key = "listenbrainz.token"

    func save(_ token: String) throws { try keychain.set(Data(token.utf8), for: Self.key) }

    func load() -> String? {
        guard let data = SignInItems.bounded(try? keychain.get(Self.key)), let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    func clear() { try? keychain.remove(Self.key) }
}
