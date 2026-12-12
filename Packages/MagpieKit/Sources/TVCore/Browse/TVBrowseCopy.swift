import Foundation
import MagpieCore

/// Round 32 T2 (owner, 2026-12-06): the TV's browsing words, as plan §5.4–§5.8 writes them (D465–D469). Plain, about
/// music, British spelling, curly quotes.
public enum TVBrowseCopy {
    public static let loading = "Loading\u{2026}"
    public static let play = "Play"
    public static let shuffle = "Shuffle"
    public static let playNext = "Play Next"
    public static let playLater = "Play Later"
    public static let goToAlbum = "Go to Album"
    public static let goToArtist = "Go to Artist"

    public static let noPlaylistsTitle = "No playlists yet"
    public static let noYourPlaylistsTitle = "You haven\u{2019}t made any playlists yet."
    public static let noPlaylistsLine = "Playlists you make in Magpie or on your server show here."

    public static let searchPrompt = "Search your library"
    public static func nothingFound(_ query: String) -> String { "Nothing in your library for \u{201C}\(query)\u{201D}" }

    public static let topSongs = "Top songs"
    public static let albums = "Albums"
    public static let singlesAndEPs = "Singles & EPs"
    public static let songs = "Songs"
    public static let artists = "Artists"
    public static let nothingHere = "Nothing here yet"

    /// What couldn't be read (plan §5.11's words).
    public static let unreachableTitle = "Can\u{2019}t reach your music"
    public static let unreachableLine = "Your music server isn\u{2019}t answering right now. Magpie keeps trying."
    public static let tryAgain = "Try Again"
    /// Round 37 A (owner, 2026-12-13, D573): a page whose playlist the music server says isn't there (deleted
    /// elsewhere); it has already left Home and Playlists. The phone's words (`PlaylistGoneCopy`).
    public static let goneTitle = "This isn\u{2019}t there any more"
    public static let goneLine = "It may have been deleted. It\u{2019}s gone from your lists too."
    public static let goneSymbol = "questionmark.folder"
    /// Fix round 1 (M6): a long-press Play whose songs couldn't be read.
    public static let couldNotPlay = "Couldn\u{2019}t start that music. Try again in a moment."

    public static func songCount(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }

    /// Under a playlist tile: "N songs".
    public static func playlistLine(_ playlist: Playlist) -> String { songCount(playlist.songCount) }

    /// Under a page's title: "Playlist · 40 songs · 2 h 31 min" (minutes under an hour: "3 min").
    public static func pageLine(kind: String, songs: Int, duration: TimeInterval) -> String {
        "\(kind) \u{00B7} \(songCount(songs)) \u{00B7} \(length(duration))"
    }

    /// Bounded before `Int(_:)`, which traps on NaN or past Int (the duration comes from the server).
    public static func length(_ seconds: TimeInterval) -> String {
        let s = seconds.isFinite ? min(max(seconds, 0), 1e9) : 0
        let minutes = Int((s / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    /// A song row's time, "3:41".
    public static func time(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.isFinite ? min(max(seconds, 0), 1e9) : 0)
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
