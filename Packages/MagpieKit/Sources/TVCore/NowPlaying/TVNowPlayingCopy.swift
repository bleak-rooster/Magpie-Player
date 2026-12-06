import Foundation
import MagpieCore

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, D474): which songs are finds on the TV. A song is a find when it comes
/// from the library chosen as Finds (Settings › Libraries, or the iPhone's settings: T4). With no Finds library known,
/// or a song whose library isn't known, it isn't marked (counting fails closed on its own: PD17, D29).
public enum TVFinds {
    public static func isFind(_ song: Song, findsLibraryId: Int?) -> Bool {
        guard let findsLibraryId, let library = song.libraryId else { return false }
        return library == findsLibraryId
    }
}

/// Round 32 T3 (plan §5.9, D474, D475): Now Playing's words on the TV, as the plan writes them, and the phone's where
/// the plan says so.
public enum TVNowPlayingCopy {
    /// Under the title, only for a find (plan §5.9: "✦ Find · not counted").
    public static let findLine = "Find \u{00B7} not counted"
    public static let findSymbol = "sparkles"
    /// The phone's line for a song that won't play (`NowPlayingView`); the player then takes its next step.
    public static let didntPlay = "This song didn't play. Try it again, or skip to the next one."
    public static let didntPlaySymbol = "exclamationmark.triangle"
    public static let upNext = "Up Next"

    /// "Artist — Album" (the album left out when there is none).
    public static func subtitle(artist: String, album: String) -> String {
        album.isEmpty ? artist : "\(artist) \u{2014} \(album)"
    }

    /// The longest time shown (bounded, so a server's nonsense never traps a conversion).
    public static let longest: TimeInterval = 99 * 3600 + 59 * 60 + 59

    /// "1:12" (hours when there are any).
    public static func elapsed(_ t: TimeInterval) -> String {
        clock(t)
    }

    /// "−2:31": what's left; empty when the length isn't known.
    public static func remaining(position: TimeInterval, duration: TimeInterval?) -> String {
        guard let duration, duration.isFinite, duration > 0 else { return "" }
        let left = position.isFinite ? duration - position : duration
        return "\u{2212}" + clock(left)
    }

    private static func clock(_ t: TimeInterval) -> String {
        let bounded = t.isFinite ? min(max(t, 0), longest) : 0
        let s = Int(bounded.rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}
