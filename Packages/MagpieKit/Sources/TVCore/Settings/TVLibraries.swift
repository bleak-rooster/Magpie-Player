import Foundation
import MagpieCore
import NavidromeKit
import Observation

/// Round 32 T4 (owner, 2026-12-06): what each library is on this TV (plan §5.10 Libraries; D480).
public enum TVLibraryRole: String, Codable, CaseIterable, Sendable {
    case main, finds, notShown

    public var title: String {
        switch self {
        case .main: "Main"
        case .finds: "Finds"
        case .notShown: "Not shown"
        }
    }
}

/// Round 32 T4 (owner, 2026-12-06): the libraries' roles on this TV, per account (D480). Local only: kept in the TV's
/// own UserDefaults under the account's scope (a hash), never sent anywhere. At most one Finds library; a library not
/// chosen is Main. The server's library count and names are kept beside them, so a cold start without the server still
/// knows whether the Finds library is needed before a play may count (PD17).
public struct TVLibraryRoles {
    struct Stored: Codable, Equatable {
        var roles: [String: TVLibraryRole] = [:]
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

    public func role(of library: Int) -> TVLibraryRole { stored.roles[String(library)] ?? .main }

    public var findsLibrary: Int? {
        stored.roles.first { $0.value == .finds }.flatMap { Int($0.key) }
    }

    public var hiddenLibraries: Set<Int> {
        Set(stored.roles.filter { $0.value == .notShown }.compactMap { Int($0.key) })
    }

    /// The libraries as last read; nil: never read for this account.
    public var libraries: [MusicFolder]? { stored.libraries }
    public var libraryCount: Int? { stored.libraries?.count }

    /// Choosing Finds for one library makes any other Finds library Main (one at a time).
    public mutating func set(_ role: TVLibraryRole, for library: Int) {
        if role == .finds {
            for (key, value) in stored.roles where value == .finds { stored.roles[key] = .main }
        }
        stored.roles[String(library)] = role == .main ? nil : role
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
