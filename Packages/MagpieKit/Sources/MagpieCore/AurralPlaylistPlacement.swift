import Foundation

/// Round 29 C (owner, 2026-11-23, item 2): "The new update makes it so that Flows remain in the Discovered tab but Aurral
/// playlists live in Playlists within Magpie. There should be a setting to ensure it is all within Discover or have it as
/// it currently is." Settings › Aurral › Aurral playlists: one picker that replaces D188's toggle (D365).
///
/// - **In Discover** (the default, Q5): as before D188 (D183, D185, D187): flows and the user's own Aurral playlists
///   live in Discover only.
/// - **In Playlists:** flows stay in Discover; the user's own Aurral playlists leave Discover and appear in Library ›
///   Playlists (All and Yours), Home's Playlists shelf and the car's Playlists, read-only (D366).
/// - **In both** (shown as "In Discover and Playlists"; fix round 1, design H2): the union of the two: the user's own
///   Aurral playlists stay in Discover and also appear everywhere In Playlists puts them (All, Yours, Home's Playlists
///   shelf, the car's Playlists); flows stay in Discover and also appear in Library › Playlists (All) and the car's
///   Playlists, as D188 had them. Supersedes the part of D188 that kept the user's own playlists out of Yours.
/// - Another user's flows and playlists never enter Playlists, whatever the choice (D189); Discover lists them only with
///   "Show everyone's flows" on (D190), which this type leaves to the caller.
public enum AurralPlaylistPlacement: String, CaseIterable, Sendable, Hashable {
    case inDiscover, inPlaylists, inBoth

    /// Q5: "Default should be everything in Discover."
    public static let defaultValue: AurralPlaylistPlacement = .inDiscover

    /// What one of Aurral's Navidrome playlists is, for placing it.
    public enum Item: Sendable, Hashable {
        /// One of the user's own flows (or anything Aurral's that isn't known to be one of their playlists).
        case flow
        /// One of the user's own Aurral playlists (a status `sharedPlaylists` item, D189's "mine").
        case ownPlaylist
        /// Another user's flow or playlist.
        case others
    }

    /// The saved choice, else D188's old switch (on reads as In both), else the default. A value that doesn't read is
    /// the default.
    public static func resolved(saved: String?, legacyShowInPlaylists: Bool?) -> AurralPlaylistPlacement {
        if let saved { return AurralPlaylistPlacement(rawValue: saved) ?? defaultValue }
        return legacyShowInPlaylists == true ? .inBoth : defaultValue
    }

    /// Whether Discover (Home's Your flows, Library › Discover, the car's Discover) lists `item`. Flows always.
    public func listsInDiscover(_ item: Item) -> Bool {
        item != .ownPlaylist || self != .inPlaylists
    }

    /// Whether Library › Playlists (All) and the car's Playlists list `item`.
    public func listsInPlaylistsAll(_ item: Item) -> Bool {
        switch (self, item) {
        case (.inPlaylists, .ownPlaylist), (.inBoth, .flow), (.inBoth, .ownPlaylist): true
        default: false
        }
    }

    /// Whether Library › Playlists (Yours) lists `item`: only the user's own playlists, In Playlists and In both.
    public func listsInYours(_ item: Item) -> Bool { self != .inDiscover && item == .ownPlaylist }

    /// Whether Home's Playlists shelf lists `item`: as Yours (flows have Home's Your flows shelf).
    public func listsOnHomePlaylists(_ item: Item) -> Bool { listsInYours(item) }

    /// The picker's words (plan §8).
    public var title: String {
        switch self {
        case .inDiscover: "In Discover"
        case .inPlaylists: "In Playlists"
        case .inBoth: "In Discover and Playlists"
        }
    }

    /// Fix round 1 (design M2): what VoiceOver reads for the choice's row, saying what it is about.
    public var accessibilityLabel: String {
        switch self {
        case .inDiscover: "Aurral playlists in Discover"
        case .inPlaylists: "Aurral playlists in Playlists"
        case .inBoth: "Aurral playlists in Discover and Playlists"
        }
    }

    /// The section's footer for the choice (plan §8).
    public var footer: String { footer(withCar: true) }

    /// Round 32 I3 (owner, 2026-12-06; iPad design critique M1, D494): `withCar` false (an iPad, which never connects
    /// to a car) leaves the car's Playlists out; true is the plan's words exactly.
    public func footer(withCar: Bool) -> String {
        guard !withCar else { return footerWithCar }
        switch self {
        case .inDiscover: return footerWithCar
        case .inPlaylists:
            return "Flows stay in Discover. Your Aurral playlists move to Library \u{203A} Playlists and Home\u{2019}s Playlists shelf. They can\u{2019}t be changed there."
        case .inBoth:
            return "Flows and Aurral playlists stay in Discover and also appear in Library \u{203A} Playlists. Your Aurral playlists show on Home\u{2019}s Playlists shelf too. They can\u{2019}t be changed there."
        }
    }

    private var footerWithCar: String {
        switch self {
        case .inDiscover: "Flows and Aurral playlists live in Discover."
        case .inPlaylists:
            "Flows stay in Discover. Your Aurral playlists move to Library \u{203A} Playlists, Home\u{2019}s Playlists shelf and the car\u{2019}s Playlists. They can\u{2019}t be changed there."
        case .inBoth:
            "Flows and Aurral playlists stay in Discover and also appear in Library \u{203A} Playlists and the car\u{2019}s Playlists. Your Aurral playlists show on Home\u{2019}s Playlists shelf too. They can\u{2019}t be changed there."
        }
    }
}

/// Round 29 C: the words of Settings › Aurral › Aurral playlists (plan §8, final; British).
public enum AurralPlaylistPlacementCopy {
    public static let title = "Aurral playlists"

    /// Round 29 B → C (D362): the old copies of flows Magpie hides, counted; nil when there are none.
    public static func oldCopies(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        if count == 1 {
            return "1 old copy of a flow is still on your Navidrome server. Magpie hides it; you can delete it in Navidrome."
        }
        return "\(count) old copies of your flows are still on your Navidrome server. Magpie hides them; you can delete them in Navidrome."
    }

    /// The section's footer: the choice's line, then the old copies' line when there are any.
    /// Round 32 I3 (D494): `withCar` as `AurralPlaylistPlacement.footer(withCar:)`.
    public static func footer(_ placement: AurralPlaylistPlacement, oldCopies count: Int, withCar: Bool = true) -> String {
        let line = placement.footer(withCar: withCar)
        guard let old = oldCopies(count) else { return line }
        return line + "\n\n" + old
    }
}
