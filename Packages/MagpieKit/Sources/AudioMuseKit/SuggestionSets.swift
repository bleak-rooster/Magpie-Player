import MagpieCore

/// Round 41 A1 (owner, 2026-12-16; D602): the songs suggested under a playlist: which of its songs are asked about, the
/// four sets of eight and their cycle, and what takes an added song's place. Pure and seeded: the caller asks, keeps the
/// value and looks songs up. Table: `suggestionSets.json`.
public struct SuggestionSets: Sendable, Equatable {
    /// The sets in their order.
    public private(set) var sets: [[SimilarSong]] = []
    /// The shown set's index; 0 when there are none.
    public private(set) var shown = 0
    /// The songs left over, best first, to fill a gap.
    public private(set) var reserve: [SimilarSong] = []
    /// Fewer than four full sets: five other seeds may be asked, once (`seeds` with `used`).
    public private(set) var wantsMore = false

    static let setSize = 8
    static let setCount = 4
    static let seedCount = 5
    static let perArtist = 2

    /// The songs to ask about, in the playlist's order: all of one to five; of more, one at random from each third of the
    /// rest and the last two. `barred`: finds and Aurral copies. `used`: the first round's seeds, for the second.
    public static func seeds(playlist: [String], barred: Set<String> = [], used: Set<String> = [], seed: UInt32) -> [String] {
        var seen = barred.union(used)
        let ids = playlist.filter { seen.insert($0).inserted }
        guard ids.count > seedCount else { return ids }
        let rest = ids.dropLast(2)
        var random = Random32(seed: seed)
        let picked = (0..<3).map { third in
            let from = third * rest.count / 3, to = (third + 1) * rest.count / 3
            return rest[from + random.below(to - from)]
        }
        return picked + ids.suffix(2)
    }

    /// What is asked for one of `seeds` seeds.
    public static func request(_ id: String, seeds: Int) -> SimilarRequest {
        SimilarRequest(id: id, n: max(24, 120 / max(1, seeds)))
    }

    /// The sets from every answer so far (both rounds', in the order asked). `barred`: ids of finds and Aurral copies. A
    /// song that turns out not to be in the library is taken out with `takeOut`.
    ///
    /// The second round (`wantsMore`) makes a new value from both rounds' answers, which starts at its first set again. So
    /// finish it before the first set is shown; pass the playlist as it is now, and every id already taken out in `barred`,
    /// or they come back. It is asked once: the caller keeps that flag (`wantsMore` can stay true), and asks nothing when
    /// `seeds` with `used` answers none.
    public init(playlist: [SimilarSong], answers: [[SimilarSong]], barred: Set<String> = []) {
        var taken = TakenSongs(playlist, barred: barred)
        var pool = WeightedAnswer.blend(answers.map { WeightedAnswer(songs: $0) }).filter { taken.take($0) }.map(KeyedSong.init)
        while sets.count < Self.setCount, !pool.isEmpty {
            var picked = Set<Int>()
            var artists: [String: Int] = [:]
            // Two of an artist first; then anyone, so a set is only short when the songs run out.
            for (index, song) in pool.enumerated() where picked.count < Self.setSize {
                guard song.artist.isEmpty || artists[song.artist, default: 0] < Self.perArtist else { continue }
                artists[song.artist, default: 0] += 1
                picked.insert(index)
            }
            for index in pool.indices where picked.count < Self.setSize { picked.insert(index) }
            sets.append(pool.indices.filter(picked.contains).map { pool[$0].song })
            pool = pool.indices.filter { !picked.contains($0) }.map { pool[$0] }
        }
        reserve = pool.map(\.song)
        wantsMore = sets.joined().count < Self.setSize * Self.setCount
    }

    /// The songs on show.
    public var songs: [SimilarSong] { sets.indices.contains(shown) ? sets[shown] : [] }

    /// Whether there is another set to show; with one, the button is hidden.
    public var canRefresh: Bool { sets.count > 1 }

    /// New songs: the next set, and after the last the first again.
    public mutating func refresh() {
        if !sets.isEmpty { shown = (shown + 1) % sets.count }
    }

    /// Round 43 (owner, 2026-12-18: "when a song is added from the suggested at the bottom of a playlist, it should be
    /// removed from there and be replaced by another suggestion that isn't in that playlist"; D695): every song `playlist`
    /// holds now, by its id or by its name (another copy), leaves the reserve and every set, not only the one shown, and
    /// what takes a place is never one it holds (the reserve is cleared of them first). The sets were made against the
    /// playlist as it was then; an add from here or elsewhere, or another copy, makes that stale. Returns the ids taken out.
    @discardableResult
    public mutating func leaveOut(_ playlist: [SimilarSong]) -> [String] {
        let held = TakenSongs(playlist, barred: [])
        var gone = reserve.filter(held.holds).map(\.id)
        reserve.removeAll(where: held.holds)
        for song in sets.joined() where held.holds(song) {
            gone.append(song.id)
            takeOut(song.id)
        }
        return gone
    }

    /// Takes `id` out (added to the playlist, or not in the library after all): the next unused song takes its place in
    /// its set, and no other set changes. A set left empty goes.
    ///
    /// Round 43 (controller ruling on the owner's "replaced by another suggestion", 2026-12-18; D695, superseding D602's
    /// "no reserve left: the set is shorter"): with no reserve left, a place in the shown set is filled by the last song of
    /// the last set that isn't shown, and back through the earlier ones when that one is empty (a set left empty by
    /// lending goes). Only when no other set has a song is the shown set shorter. A set not shown is never lent to.
    public mutating func takeOut(_ id: String) {
        reserve.removeAll { $0.id == id }
        guard let at = sets.firstIndex(where: { $0.contains { $0.id == id } }),
              let place = sets[at].firstIndex(where: { $0.id == id }) else { return }
        sets[at].remove(at: place)
        let artists = sets[at].map { SongIdentity.artistKey($0.artist) }
        let fits = reserve.firstIndex { song in
            let artist = SongIdentity.artistKey(song.artist)
            return artist.isEmpty || artists.count { $0 == artist } < Self.perArtist
        }
        if let next = fits ?? reserve.indices.first {
            sets[at].insert(reserve.remove(at: next), at: place)
        } else if at == shown, let lender = sets.indices.reversed().first(where: { $0 != at && !sets[$0].isEmpty }) {
            sets[at].insert(sets[lender].removeLast(), at: place)
            if sets[lender].isEmpty { removeSet(lender) }
        } else if sets[at].isEmpty {
            removeSet(at)
        }
    }

    /// A set left empty goes; the shown one stays shown.
    private mutating func removeSet(_ at: Int) {
        sets.remove(at: at)
        if at < shown { shown -= 1 }
        if shown >= sets.count { shown = 0 }
    }
}
