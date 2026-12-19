import MagpieCore

// Round 41 A1 (owner, 2026-12-16; D602): what the three rules over similar songs share. The web player has the same rules
// (its W623) and both follow the same tables, `Tests/AudioMuseKitTests/Tables`: a change to a rule changes its table
// first, in both repos.

/// A song as the rules see it: the library's, or a row of AudioMuse-AI's answer (an unknown name is "").
public struct SimilarSong: Sendable, Hashable {
    public var id: String
    public var title: String
    public var artist: String

    public init(id: String, title: String, artist: String) {
        self.id = id; self.title = title; self.artist = artist
    }
}

/// One read of similar songs (`AudioMuseClient.similar`); the rules make it.
public struct SimilarRequest: Sendable, Equatable {
    /// The song they should sound like.
    public var id: String
    /// How many; held to 1–200.
    public var n: Int
    /// One copy of a song and a few songs of an artist at most (`eliminate_duplicates`).
    public var oneCopy: Bool
    /// Ordered so each song leads to the next (`radius_similarity`), not by closeness to the first.
    public var walk: Bool

    public init(id: String, n: Int, oneCopy: Bool = true, walk: Bool = false) {
        self.id = id; self.n = n; self.oneCopy = oneCopy; self.walk = walk
    }
}

/// The songs already taken, by id and by name: `SongIdentity`'s artist and title, when both are known.
struct TakenSongs {
    private var ids: Set<String>
    private var names: Set<String>

    /// Every song already there counts by its id and its name both, a find or a second copy of another one included:
    /// only a candidate is refused (`take`).
    init(_ songs: [SimilarSong], barred: Set<String>) {
        ids = barred.union(songs.map(\.id))
        names = Set(songs.compactMap(Self.name))
    }

    /// Takes `song`, or answers false when it, or a copy of it, is taken already.
    mutating func take(_ song: SimilarSong) -> Bool {
        let name = Self.name(song)
        guard !ids.contains(song.id), name.map(names.contains) != true else { return false }
        ids.insert(song.id)
        if let name { names.insert(name) }
        return true
    }

    /// Whether `song`, or a copy of it, is taken (nothing is taken by asking).
    func holds(_ song: SimilarSong) -> Bool {
        ids.contains(song.id) || Self.name(song).map(names.contains) == true
    }

    private static func name(_ song: SimilarSong) -> String? {
        let title = SongIdentity.titleKey(song.title), artist = SongIdentity.artistKey(song.artist)
        return title.isEmpty || artist.isEmpty ? nil : artist + "\n" + title
    }
}

/// A song with its artist's name for comparing ("" when unknown), folded once.
struct KeyedSong {
    let song: SimilarSong
    let artist: String

    init(_ song: SimilarSong) {
        self.song = song
        artist = SongIdentity.artistKey(song.artist)
    }
}

/// One seed's answer, best first, and how much it counts.
public struct WeightedAnswer: Sendable {
    public var weight: Double
    public var songs: [SimilarSong]

    public init(weight: Double = 1, songs: [SimilarSong]) {
        self.weight = weight; self.songs = songs
    }

    /// Every song the answers name, best first: the sum of weight / (10 + its place, from 1) over the answers that hold it
    /// (its first place in each). Added in the answers' order; a tie goes to the song met first, answer by answer.
    static func blend(_ answers: [WeightedAnswer]) -> [SimilarSong] {
        var found: [(song: SimilarSong, score: Double)] = []
        var places: [String: Int] = [:]
        for answer in answers {
            var seen = Set<String>()
            for (index, song) in answer.songs.enumerated() where seen.insert(song.id).inserted {
                let at = places[song.id] ?? found.count
                if at == found.count {
                    places[song.id] = at
                    found.append((song, 0))
                }
                found[at].score += answer.weight / Double(10 + index + 1)
            }
        }
        return found.enumerated()
            .sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
            .map(\.element.song)
    }
}
