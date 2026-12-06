import Foundation
import MagpieCore

/// Round 32 T4 (owner, 2026-12-06): the part of an iPhone's or iPad's settings snapshot the TV reads (plan §7.2; D481).
/// One field for each of C1's `SettingsSnapshot` fields the TV uses (the rest — mobile data, downloads, CarPlay,
/// Automix, lyrics, Lidarr's choices — never reach the TV). It holds no secret, address or username: neither does the
/// snapshot (PD19).
public struct TVSnapshotValues: Sendable {
    public var playback: PlaybackPreferences
    public var layout: LayoutPreferences
    public var genres: GenrePreferences
    public var scrobbling: ScrobblePreferences
    public var countPlays: Bool?
    public var character: String?
    public var accent: String?
    public var account: TVAccountValues?

    public init(playback: PlaybackPreferences = .defaultValue, layout: LayoutPreferences = .defaultValue,
                genres: GenrePreferences = .defaultValue, scrobbling: ScrobblePreferences = .defaultValue,
                countPlays: Bool? = nil, character: String? = nil, accent: String? = nil, account: TVAccountValues? = nil) {
        self.playback = playback; self.layout = layout; self.genres = genres; self.scrobbling = scrobbling
        self.countPlays = countPlays; self.character = character; self.accent = accent; self.account = account
    }
}

/// Round 32 T4 (owner, 2026-12-06): the snapshot's "for your account" choices the TV uses, with how to tell whether they
/// are this TV's account (C1's `SnapshotAccountKey.matches(accountScope:)`: slow by design, so mapping runs off the main
/// actor).
public struct TVAccountValues: Sendable {
    public var matches: @Sendable (String) -> Bool
    /// `PlaylistShow`'s raw value ("all" or "yours").
    public var playlistShow: String?
    public var mainLibrary: Int?
    public var findsLibrary: Int?

    public init(matches: @escaping @Sendable (String) -> Bool, playlistShow: String?, mainLibrary: Int?, findsLibrary: Int?) {
        self.matches = matches; self.playlistShow = playlistShow; self.mainLibrary = mainLibrary
        self.findsLibrary = findsLibrary
    }
}

/// Round 32 T4 (owner, 2026-12-06): the newest snapshot another device left, as the TV is offered it.
public struct TVSnapshotOffer: Sendable {
    /// "iPhone" or "iPad".
    public var device: String
    public var at: Date
    public var values: TVSnapshotValues

    public init(device: String, at: Date, values: TVSnapshotValues) {
        self.device = device; self.at = at; self.values = values
    }
}

/// Round 32 T4 (owner, 2026-12-06): what reading the snapshots found.
public enum TVSnapshotLookup: Sendable {
    /// No snapshot from another device (or iCloud has none for this Apple ID).
    case none
    /// The newest comes from a newer Magpie: refused, and said so.
    case newer(device: String)
    case offer(TVSnapshotOffer)
}

/// Round 32 T4 (owner, 2026-12-06): where the TV reads snapshots from: C1's `SettingsCloud` through `SnapshotShelf` in the
/// app (`TVSettingsCloudSource`), a fake in tests. The TV only reads; it never publishes (plan §7.1).
public protocol TVSnapshotSource: Sendable {
    func newest() async -> TVSnapshotLookup
    /// Fix round 1 (M3): calls `handler` when snapshots change from elsewhere, for as long as the token is kept; nil:
    /// nothing to watch.
    func observeChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject?
}

public extension TVSnapshotSource {
    func observeChanges(_ handler: @escaping @Sendable () -> Void) -> AnyObject? { nil }
}

/// No snapshots anywhere (the TV before the settings transfer is wired, and tests).
public struct NoSnapshots: TVSnapshotSource {
    public init() {}
    public func newest() async -> TVSnapshotLookup { .none }
}
