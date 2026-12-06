import Foundation
import MagpieCore

/// Round 32 T4 (owner, 2026-12-06): the account's choices as the TV applies them (PD20; D481).
public struct TVAccountSettings: Equatable, Sendable {
    public var playlistShowYours: Bool?
    public var mainLibrary: Int?
    public var findsLibrary: Int?

    public init(playlistShowYours: Bool?, mainLibrary: Int?, findsLibrary: Int?) {
        self.playlistShowYours = playlistShowYours; self.mainLibrary = mainLibrary; self.findsLibrary = findsLibrary
    }
}

/// Round 32 T4 (owner, 2026-12-06): a snapshot's settings, kept to what a TV has (D481).
public struct TVTransferredSettings: Equatable, Sendable {
    public var streamingQuality: StreamQuality
    public var home: [TVLayout.Entry<HomeSection>]
    public var library: [TVLayout.Entry<LibraryRow>]
    public var albumArtistsOnly: Bool
    public var genres: GenrePreferences
    public var countPlays: Bool
    public var scrobbleRule: ScrobbleRule
    public var replayGain: ReplayGainMode
    public var character: String?
    public var accent: String?
    /// Nil unless the TV is signed in to the snapshot's account.
    public var account: TVAccountSettings?
}

/// Round 32 T4 (owner, 2026-12-06): "Use settings from your iPhone" on the TV (plan §5.3, §5.10, PD13, PD20; D481).
///
/// - The phone's **Wi-Fi** quality becomes the TV's one Streaming quality (no mobile data on a TV).
/// - Only the TV's Home shelves (server shelves, §5.4) and Library rows (six, §5.6) are kept, in the phone's order and
///   visibility; the TV's other ones follow in their default order.
/// - Count plays follows the phone's Count plays **and** its "through Navidrome" choice (the only way a TV counts,
///   PD17); the rule comes too.
/// - The account's choices (Playlists All or Yours, the main and Finds libraries) apply only on the same account; a
///   Finds library the TV already knows is never replaced (D29, as C1's fix round 1 on the phone).
/// - Applying replaces the TV's copies (PD20) and touches nothing else: never the sign-in, an address, a consent, or a
///   server. Nothing secret is in the snapshot to copy.
public enum TVSettingsMapping {
    public static let homeSections: Set<HomeSection> = [.greeting, .jumpBackIn, .recentlyAdded, .mostPlayed, .favourites,
                                                        .randomAlbums, .playlists, .genres]
    public static let libraryRows: Set<LibraryRow> = [.artists, .albums, .songs, .genres, .favourites, .finds]

    public static func map(_ values: TVSnapshotValues, accountScope: String?) -> TVTransferredSettings {
        let layout = layout(from: values.layout)
        let account: TVAccountSettings? = values.account.flatMap { choices in
            guard let accountScope, choices.matches(accountScope) else { return nil }
            return TVAccountSettings(playlistShowYours: choices.playlistShow.map { $0 == "yours" },
                                     mainLibrary: choices.mainLibrary, findsLibrary: choices.findsLibrary)
        }
        return TVTransferredSettings(
            streamingQuality: values.playback.wifi,
            home: layout.home, library: layout.library, albumArtistsOnly: layout.albumArtistsOnly,
            genres: values.genres,
            countPlays: (values.countPlays ?? true) && values.scrobbling.viaNavidrome,
            scrobbleRule: values.scrobbling.rule.normalised(),
            replayGain: values.playback.replayGain,
            character: values.character, accent: values.accent,
            account: account)
    }

    /// Writes `settings` into the TV's own keys, replacing what was there (PD20).
    public static func apply(_ settings: TVTransferredSettings, to defaults: UserDefaults, accountScope: String?) {
        defaults.set(settings.streamingQuality.rawValue, forKey: TVSettingsKeys.streamingQuality)
        TVLayout(home: settings.home, library: settings.library, albumArtistsOnly: settings.albumArtistsOnly).write(defaults)
        if let data = settings.genres.encoded() { defaults.set(data, forKey: TVSettingsKeys.genres) }
        defaults.set(settings.countPlays, forKey: TVSettingsKeys.countPlays)
        if let data = try? JSONEncoder().encode(settings.scrobbleRule) { defaults.set(data, forKey: TVSettingsKeys.scrobbleRule) }
        defaults.set(settings.replayGain.rawValue, forKey: TVSettingsKeys.replayGain)
        func put(_ value: String?, _ key: String) {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        put(settings.character, TVSettingsKeys.character)
        put(settings.accent, TVSettingsKeys.accent)
        guard let accountScope, let account = settings.account else { return }
        if let yours = account.playlistShowYours { defaults.set(yours, forKey: TVSettingsKeys.playlistShow(accountScope)) }
        var roles = TVLibraryRoles(defaults: defaults, accountScope: accountScope)
        if roles.findsLibrary == nil, let finds = account.findsLibrary, finds != account.mainLibrary {
            roles.set(.finds, for: finds)
        }
        if let main = account.mainLibrary, roles.role(of: main) == .notShown { roles.set(.main, for: main) }
    }

    // MARK: - Layout

    public static func layout(from phone: LayoutPreferences) -> TVLayout {
        layout(home: phone.home.entries.map { .init(item: $0.item, visible: $0.visible) },
               library: phone.library.entries.map { .init(item: $0.item, visible: $0.visible) },
               albumArtistsOnly: phone.albumArtistsOnly)
    }

    /// Keeps only the TV's shelves and rows (first of each), then adds any missing in the phone's default order.
    static func layout(home: [TVLayout.Entry<HomeSection>], library: [TVLayout.Entry<LibraryRow>],
                       albumArtistsOnly: Bool) -> TVLayout {
        let defaults = LayoutPreferences.defaultValue
        return TVLayout(
            home: kept(home, defaults.home.entries.map { .init(item: $0.item, visible: $0.visible) }, homeSections),
            library: kept(library, defaults.library.entries.map { .init(item: $0.item, visible: $0.visible) }, libraryRows),
            albumArtistsOnly: albumArtistsOnly)
    }

    private static func kept<Item>(_ entries: [TVLayout.Entry<Item>], _ standard: [TVLayout.Entry<Item>],
                                   _ allowed: Set<Item>) -> [TVLayout.Entry<Item>] {
        var seen = Set<Item>()
        var out = entries.filter { allowed.contains($0.item) && seen.insert($0.item).inserted }
        out += standard.filter { allowed.contains($0.item) && seen.insert($0.item).inserted }
        // Anything the phone's default doesn't list (never today) still shows, last.
        out += allowed.sorted { "\($0)" < "\($1)" }.filter { seen.insert($0).inserted }.map { .init(item: $0, visible: true) }
        return out
    }
}
