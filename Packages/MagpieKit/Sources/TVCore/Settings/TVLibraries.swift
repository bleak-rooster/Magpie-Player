import Foundation
import MagpieCore
import NavidromeKit
import Observation

/// Round 32 T4 (owner, 2026-12-06): what each library is on this TV (plan §5.10 Libraries; D480). Fix round 1 (I1):
/// "Not shown" is deferred: nothing on the TV hides a library yet, so it isn't offered.
public enum TVLibraryRole: String, Codable, CaseIterable, Sendable {
    case main, finds

    public var title: String {
        switch self {
        case .main: "Main"
        case .finds: "Finds"
        }
    }
}

/// Round 32 T4 (owner, 2026-12-06): the libraries' roles on this TV, per account (D480). Local only: kept in the TV's
/// own UserDefaults under the account's scope (a hash), never sent anywhere. At most one Finds library; a library not
/// chosen is Main. The server's library count and names are kept beside them, so a cold start without the server still
/// knows whether the Finds library is needed before a play may count (PD17).
public struct TVLibraryRoles {
    struct Stored: Codable, Equatable {
        /// Raw roles, so one this build doesn't know (an older "notShown") reads as Main instead of losing the rest.
        var roles: [String: String] = [:]
        var libraries: [MusicFolder]?
    }

    public let defaults: UserDefaults
    public let accountScope: String
    private var stored: Stored

    public init(defaults: UserDefaults, accountScope: String) {
        self.defaults = defaults
        self.accountScope = accountScope
        stored = defaults.data(forKey: TVSettingsKeys.libraryRoles(accountScope)).flatMap {
            $0.count <= 64 * 1024 ? try? JSONDecoder().decode(Stored.self, from: $0) : nil
        } ?? Stored()
    }

    public func role(of library: Int) -> TVLibraryRole {
        stored.roles[String(library)].flatMap(TVLibraryRole.init(rawValue:)) ?? .main
    }

    /// Fix round 1 (M5): the lowest id should more than one ever be marked (never by this code), so it is always the same.
    public var findsLibrary: Int? {
        stored.roles.filter { $0.value == TVLibraryRole.finds.rawValue }.compactMap { Int($0.key) }.min()
    }

    /// The libraries as last read; nil: never read for this account.
    public var libraries: [MusicFolder]? { stored.libraries }
    public var libraryCount: Int? { stored.libraries?.count }

    /// Choosing Finds for one library makes any other Finds library Main (one at a time).
    public mutating func set(_ role: TVLibraryRole, for library: Int) {
        if role == .finds {
            for (key, value) in stored.roles where value == TVLibraryRole.finds.rawValue { stored.roles[key] = nil }
        }
        stored.roles[String(library)] = role == .main ? nil : role.rawValue
        save()
    }

    mutating func setLibraries(_ libraries: [MusicFolder]) {
        stored.libraries = Array(libraries.prefix(256))
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: TVSettingsKeys.libraryRoles(accountScope))
    }
}

/// Round 32 T4 (owner, 2026-12-06): Settings › Libraries (plan §5.10; D480). Reads the server's libraries with
/// `getMusicFolders` (any account may); choosing a role writes nothing to the server.
@MainActor @Observable
public final class TVLibraries {
    public private(set) var roles: TVLibraryRoles

    public init(defaults: UserDefaults, accountScope: String) {
        roles = TVLibraryRoles(defaults: defaults, accountScope: accountScope)
    }

    public var list: [MusicFolder] { roles.libraries ?? [] }

    public func load(from client: NavidromeClient) async throws {
        let folders = try await client.musicFolders()
        roles.setLibraries(folders)
    }

    public func choose(_ role: TVLibraryRole, for library: Int) {
        roles.set(role, for: library)
    }
}
