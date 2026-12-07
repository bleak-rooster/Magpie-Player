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

    // Round 33 N1 (owner, 2026-12-08; R5, D509–D512): the Queue and Lyrics views.
    public static let queue = "Queue"
    public static let lyrics = "Lyrics"
    /// On the current song's row in the queue (with a speaker symbol: never the highlight alone).
    public static let nowPlaying = "Now Playing"
    public static let nowPlayingSymbol = "speaker.wave.2.fill"
    /// Under the queue's current song when nothing is coming. Fix round 1 (M1): the music stops only when nothing
    /// repeats; with Repeat All or One it plays on, so the line just says nothing else is queued.
    public static func nothingNext(repeats: Bool) -> String {
        repeats ? "Nothing else is queued." : "Nothing else is queued. When this song ends, the music stops."
    }
    /// Now Playing with nothing queued (it is only shown with music, but never blank).
    public static let nothingPlaying = "Nothing is playing"
    public static let noLyrics = "No lyrics for this song"
    public static let noLyricsLine = "Your music server has no words for it."
    public static let noLyricsSymbol = "text.quote"
    public static let loadingLyrics = "Finding the words\u{2026}"
    public static let lyricsFailed = "The words couldn\u{2019}t be loaded"
    public static let lyricsFailedLine = "Check your connection, then try again."
    public static let tryAgain = "Try Again"

    /// Shuffle's state, in words under its symbol.
    public static func shuffleState(_ on: Bool) -> String { on ? "On" : "Off" }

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
