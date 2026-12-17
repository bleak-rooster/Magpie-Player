import Foundation
import MagpieCore

/// Round 41 A1 (owner, 2026-12-16; D603): what lines up when a queue is nearly done: how many, which songs are followed,
/// and which songs come next. Pure: the caller hands over the time and what it remembers; when it may run at all is the
/// player's. Table: `keepPlayingPlan.json`.
public enum KeepPlayingPlan {
    /// A song in the queue. `chosen`: the user put it there, not keep playing.
    public struct Entry: Sendable, Equatable {
        public var id: String
        public var chosen: Bool

        public init(id: String, chosen: Bool) {
            self.id = id; self.chosen = chosen
        }
    }

    /// The songs to follow.
    public struct Seeds: Sendable, Equatable {
        public struct Ask: Sendable, Equatable {
            public var id: String
            public var weight: Double
        }

        /// Asked first, each with how much its answer counts.
        public var asks: [Ask]
        /// Tried one by one, with weight 1, only when AudioMuse-AI knows none of `asks`; then it waits for the next song.
        public var earlier: [String]
    }

    /// A song that was started, and when.
    public struct Play: Sendable, Equatable {
        public var id: String
        public var at: Date

        public init(id: String, at: Date) {
            self.id = id; self.at = at
        }
    }

    public static let counts = 5...25
    public static let defaultCount = 10
    /// How many plays count, and for how long: all the caller need keep.
    public static let remembered = 200
    public static let rememberedFor: TimeInterval = 24 * 60 * 60
    static let rememberedWhenShort = 25
    /// An artist isn't heard twice within any four songs: not one of the three before.
    static let spacing = 3

    /// The saved number of songs to line up (`UserDefaults`' object): 5 to 25; anything else reads as 10.
    public static func count(saved: Any?) -> Int {
        guard let count = wholeNumber(saved), counts.contains(count) else { return defaultCount }
        return count
    }

    /// How many songs to add: none until the songs coming up fall to half the number (rounded up), then back up to it.
    public static func songsToLineUp(count: Int, upcoming: Int) -> Int {
        upcoming > (count + 1) / 2 ? 0 : count - upcoming
    }

    /// What is asked for each seed.
    public static func request(_ id: String) -> SimilarRequest { SimilarRequest(id: id, n: 60) }

    /// The seeds, for flow: the last song in the queue (1), the last heard to its end (0.6) and the last the user chose
    /// (0.4), which keeps the music from drifting away; a song in two parts is asked once with both weights. `queue`: the
    /// whole queue in its order, played, playing and coming up. `heard`: ids heard to their end, oldest first. Skipped
    /// songs (this session's), and `barred` (finds and Aurral copies), never seed.
    public static func seeds(queue: [Entry], heard: [String], skipped: Set<String>, barred: Set<String> = []) -> Seeds {
        let never = skipped.union(barred)
        let queue = queue.filter { !never.contains($0.id) }
        let parts: [(String?, Double)] = [
            (queue.last?.id, 1), (heard.last { !never.contains($0) }, 0.6), (queue.last(where: \.chosen)?.id, 0.4),
        ]
        var asks: [Seeds.Ask] = []
        for case (let id?, let weight) in parts {
            if let at = asks.firstIndex(where: { $0.id == id }) { asks[at].weight += weight } else { asks.append(.init(id: id, weight: weight)) }
        }
        var seen = Set(asks.map(\.id))
        let earlier = queue.reversed().map(\.id).filter { seen.insert($0).inserted }.prefix(5)
        return Seeds(asks: asks, earlier: Array(earlier))
    }

    /// The next `wanted` songs, fewer when there aren't enough. Never one in the queue (or its second copy), one of the
    /// last 200 started in the past 24 hours, or an artist skipped twice this session; no artist twice within any four
    /// songs. Each place goes to the best song that fits; when none does, the spacing goes first, then the memory shrinks
    /// to the last 25.
    /// - Parameters:
    ///   - queue: the whole queue as it is now, in its order.
    ///   - recent: songs started, oldest first.
    ///   - skippedArtists: the artist of every skip this session, one entry a skip.
    ///   - barred: ids of finds, Aurral copies and songs the library doesn't have (ask again with them to fill the places).
    public static func picks(answers: [WeightedAnswer], queue: [SimilarSong], recent: [Play], now: Date,
                             skippedArtists: [String], barred: Set<String> = [], wanted: Int) -> [SimilarSong] {
        let skips = Dictionary(skippedArtists.map { (SongIdentity.artistKey($0), 1) }, uniquingKeysWith: +)
        func isTired(_ artist: String) -> Bool { !artist.isEmpty && skips[artist, default: 0] > 1 }
        var taken = TakenSongs(queue, barred: barred)
        var pool = WeightedAnswer.blend(answers).map(KeyedSong.init).filter { !isTired($0.artist) && taken.take($0.song) }
        let started = recent.filter { now.timeIntervalSince($0.at) <= rememberedFor }.map(\.id)
        let memory = Set(started.suffix(remembered)), shortMemory = Set(started.suffix(rememberedWhenShort))
        var before = queue.suffix(spacing).map { SongIdentity.artistKey($0.artist) }
        var picks: [SimilarSong] = []
        while picks.count < wanted {
            let near = before.suffix(spacing)
            func best(outside memory: Set<String>) -> Int? {
                pool.firstIndex { !memory.contains($0.song.id) && ($0.artist.isEmpty || !near.contains($0.artist)) }
                    ?? pool.firstIndex { !memory.contains($0.song.id) }
            }
            guard let index = best(outside: memory) ?? best(outside: shortMemory) else { break }
            let pick = pool.remove(at: index)
            picks.append(pick.song)
            before.append(pick.artist)
        }
        return picks
    }
}
