import Foundation

/// Round 41 A1 (owner, 2026-12-16; D602): the smart playlist made from one song. Pure. Table: `similarMix.json`.
public enum SimilarMix {
    public static let lengths = stride(from: 10, through: 100, by: 5)
    public static let defaultLength = 25

    /// The saved length (`UserDefaults`' object): 10 to 100 in steps of 5; anything else reads as 25.
    public static func length(saved: Any?) -> Int {
        guard let length = wholeNumber(saved), lengths.contains(length) else { return defaultLength }
        return length
    }

    /// The one request: more than the length, for the songs left out, in AudioMuse-AI's own playlist order.
    public static func request(_ id: String, length: Int) -> SimilarRequest {
        SimilarRequest(id: id, n: min(AudioMuseRoute.maxSongs, 2 * length + 20), walk: true)
    }

    /// The playlist: the starting song, then AudioMuse-AI's in its order (no cap of Magpie's on an artist), `length` in all
    /// or as many as there are. `barred`: ids of finds, Aurral copies and songs the library doesn't have (make it again
    /// with them to fill their places).
    public static func songs(from seed: SimilarSong, answer: [SimilarSong], length: Int,
                             barred: Set<String> = []) -> [SimilarSong] {
        var taken = TakenSongs([seed], barred: barred)
        return Array(([seed] + answer.filter { taken.take($0) }).prefix(max(0, length)))
    }
}

/// A whole number kept in `UserDefaults`; nil for anything else (a text, a fraction).
func wholeNumber(_ saved: Any?) -> Int? { (saved as? NSNumber).flatMap { Int(exactly: $0.doubleValue) } }
