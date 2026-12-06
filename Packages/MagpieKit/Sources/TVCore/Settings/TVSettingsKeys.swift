import Foundation
import MagpieCore

/// Round 32 T4 (owner, 2026-12-06): the TV's own UserDefaults keys for its settings (plan §5.10; D480, D481). The TV
/// never writes the phone's keys for things it doesn't have (mobile data, downloads, CarPlay, Lidarr's choices).
public enum TVSettingsKeys {
    /// PD13 (T1's key, kept): the one Streaming quality.
    public static let streamingQuality = "magpie.tv.streamingQuality"
    /// PD17: Count plays (Navidrome only). Unset: on, the phone's default.
    public static let countPlays = "magpie.tv.countPlays"
    /// When a play counts (the phone's rule, copied).
    public static let scrobbleRule = "magpie.tv.scrobbleRule"
    /// Home's shelves and Library's rows (`TVLayout`).
    public static let layout = "magpie.tv.layout"
    /// Your genre groups (the phone's `GenrePreferences`, copied whole).
    public static let genres = "magpie.tv.genres"
    public static let replayGain = "magpie.tv.replayGain"
    /// The look: DesignSystem's own keys, so its readers find the copied character and accent on the TV too.
    public static let character = "MagpieCharacter"
    public static let accent = "MagpieAccent"
    /// "Use settings from your iPhone?" was answered (or settings were copied) after this TV's first sign-in.
    public static let offerAnswered = "magpie.tv.settingsOfferAnswered"

    /// Per account (a hash, `TVAccountScope`).
    public static func libraryRoles(_ scope: String) -> String { "magpie.tv.libraryRoles.\(scope)" }
    /// Playlists: true shows Yours, false All.
    public static func playlistShow(_ scope: String) -> String { "magpie.tv.playlistsYours.\(scope)" }

    /// Every key the TV's settings may write for `accountScope`.
    public static func all(accountScope: String?) -> Set<String> {
        var keys: Set<String> = [streamingQuality, countPlays, scrobbleRule, layout, genres, replayGain, character, accent,
                                 offerAnswered, TVPendingPlays.key]
        if let accountScope { keys.formUnion([libraryRoles(accountScope), playlistShow(accountScope)]) }
        return keys
    }
}

/// Round 32 T4 (owner, 2026-12-06): Home's shelves and Library's rows on the TV, in order with their visibility (plan
/// §5.4, §5.6; D481). Only the TV's own: `TVSettingsMapping.homeSections` and `.libraryRows`.
public struct TVLayout: Codable, Hashable, Sendable {
    public struct Entry<Item: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
        public var item: Item
        public var visible: Bool
        public init(item: Item, visible: Bool) { self.item = item; self.visible = visible }
    }

    public var home: [Entry<HomeSection>]
    public var library: [Entry<LibraryRow>]
    public var albumArtistsOnly: Bool

    public init(home: [Entry<HomeSection>], library: [Entry<LibraryRow>], albumArtistsOnly: Bool) {
        self.home = home; self.library = library; self.albumArtistsOnly = albumArtistsOnly
    }

    /// The phone's default order, filtered to the TV's (used until settings are copied).
    public static let standard = TVSettingsMapping.layout(from: .defaultValue)

    public static func read(_ defaults: UserDefaults) -> TVLayout? {
        guard let data = defaults.data(forKey: TVSettingsKeys.layout), data.count <= 16 * 1024,
              let layout = try? JSONDecoder().decode(TVLayout.self, from: data) else { return nil }
        return TVSettingsMapping.layout(home: layout.home, library: layout.library, albumArtistsOnly: layout.albumArtistsOnly)
    }

    func write(_ defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: TVSettingsKeys.layout)
    }
}
