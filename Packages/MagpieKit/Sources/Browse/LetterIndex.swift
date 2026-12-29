import Foundation

/// The A–Z + "#" index of a list (priority round P2): which letter a name files under, the list's runs of one letter,
/// where a tapped letter goes, and (for lists the server pages) the first offset of a letter.
///
/// A name files under its first character, folded case- and diacritic-insensitively ("Àlbum" under A, "Œuvre" under O).
/// Digits, symbols, emoji, an empty name and other scripts ("おやすみ") file under "#". Leading articles count unless
/// the caller passes the articles its list's sort drops: Navidrome sorts song titles with them ("The Cat" under T) but
/// artists and albums without its default articles (`navidromeArticles`), verified on the dev stack.
public enum LetterIndex {
    /// "#", then A to Z: the index as shown.
    public static let letters: [String] = ["#"] + (UInt8(ascii: "A")...UInt8(ascii: "Z")).map { String(UnicodeScalar($0)) }

    /// Round 47 A1 (owner, 2026-12-29; D718, D723): the bar's marks on iPhone, iPad, Apple TV (and the web's alike):
    /// "#", A to Z, then "~" for names in other alphabets (Cyrillic, Chinese, Japanese, Korean, Greek, emoji), which
    /// sort after Z in the server's order and had no mark of their own. The bar draws "~" as a globe, read "Other
    /// alphabets". The car keeps `letters` (D64, D65).
    public static let barLetters: [String] = letters + [otherAlphabets]

    /// The bar's mark for what sorts after Z (`rank` 27).
    public static let otherAlphabets = "~"

    /// Navidrome's default `IgnoredArticles`, dropped from artist and album names when it sorts them.
    public static let navidromeArticles = ["The", "El", "La", "Los", "Las", "Le", "Les", "Os", "As", "O", "A"]

    /// The letter `name` files under: "A"…"Z" or "#".
    public static func key(_ name: String, ignoringArticles articles: [String] = []) -> String {
        guard let scalar = firstFolded(name, articles), let i = letterIndex(scalar) else { return "#" }
        return letters[i]
    }

    /// Round 47 A1 (D718): the bar's mark `name` files under: "#" (digits, symbols before A), "A"…"Z", or "~" (what sorts
    /// after Z: other alphabets, emoji). `key` is unchanged for the car (D723).
    public static func barKey(_ name: String, ignoringArticles articles: [String] = []) -> String {
        barLetters[rank(name, articles)]
    }

    /// `name` without a leading article from `articles` (a whole word followed by a space, never the whole name).
    public static func sortName(_ name: String, ignoringArticles articles: [String]) -> Substring {
        let trimmed = name.drop(while: \.isWhitespace)
        for article in articles {
            guard trimmed.count > article.count + 1,
                  trimmed.prefix(article.count).compare(article, options: .caseInsensitive) == .orderedSame,
                  let after = trimmed.dropFirst(article.count).first, after == " " else { continue }
            return trimmed.dropFirst(article.count).drop(while: \.isWhitespace)
        }
        return trimmed
    }

    /// One run of neighbouring items under the same letter.
    public struct Section: Sendable, Hashable {
        public var key: String
        /// The items' positions in the list.
        public var range: Range<Int>
        /// False when an earlier run has the same key (other scripts file under "#" but sort after Z): only the first
        /// run of a key is the index's target and carries its label.
        public var isFirstOfKey: Bool
    }

    /// The list's runs of one letter, in list order. Linear; one fold per item.
    ///
    /// Round 47 A1 (D718, D723): `splitPastZ` (the bar's lists) files the list's bottom run of names that sort after Z
    /// under "~", with its own label, so "Other alphabets" has a target and a header. Only the bottom run: a name of rank
    /// 27 with a letter's name after it is one of the server's sort-tag stragglers ("¡Viva!" among the V's, D425) and
    /// stays an unlabelled "#" row, as before. `false` (the car) is exactly the sections before round 47.
    public static func sections<Item>(_ items: [Item], ignoringArticles articles: [String] = [], splitPastZ: Bool = false,
                                      name: (Item) -> String) -> [Section] {
        var out: [Section] = []
        var seen = Set<String>()
        var ranks = items.map { rank(name($0), articles) }
        if splitPastZ, let lastLetter = ranks.lastIndex(where: { (1...26).contains($0) }) {
            for i in ranks.indices where i < lastLetter && ranks[i] == 27 { ranks[i] = 0 }
        }
        for (i, r) in ranks.enumerated() {
            let k = splitPastZ ? barLetters[r] : letters[r == 27 ? 0 : r]
            if let last = out.last, last.key == k {
                out[out.count - 1].range = last.range.lowerBound..<(i + 1)
            } else {
                out.append(Section(key: k, range: i..<(i + 1), isFirstOfKey: seen.insert(k).inserted))
            }
        }
        return out
    }

    /// Where tapping `letter` goes: the first run of that letter; else the first run of the nearest letter after it;
    /// else the nearest before it. Works on unsorted lists too (the curated genre groups). Round 47 A1 (D720): over
    /// `barLetters`, so "~" (after Z) is a target, and a letter after Z with nothing goes to "~" when the list has it.
    public static func target(_ letter: String, in sections: [Section]) -> Section? {
        guard let wanted = barLetters.firstIndex(of: letter) else { return nil }
        let firsts = sections.filter(\.isFirstOfKey)
        if let exact = firsts.first(where: { $0.key == letter }) { return exact }
        let rank = { (s: Section) in barLetters.firstIndex(of: s.key) ?? 0 }
        if let after = firsts.filter({ rank($0) > wanted }).min(by: { rank($0) < rank($1) }) { return after }
        return firsts.filter { rank($0) < wanted }.max { rank($0) < rank($1) }
    }

    /// The first offset of a server-paged list (sorted by the server) whose name files at or after `letter`, by
    /// binary search over single-item reads (`nameAt` gives nil past the end). Without `total` it gallops first.
    /// About 2·log2(count) probes, `maxProbes` at most (round 30 F fix round 1: a probe may read up to 4 names ahead,
    /// D425). Returns the list's end when every name sorts before
    /// the letter.
    ///
    /// The server sorts on folded names: "#" names below "a" (digits, most symbols) come first, other scripts and
    /// emoji after "z". Those rank 0 and 27 here so the order stays monotone.
    public static func seek(_ letter: String, total: Int?, ignoringArticles articles: [String] = [],
                            maxProbes: Int = 64, nameAt: @Sendable (Int) async throws -> String?) async throws -> Int {
        try await seek(rank: letters.firstIndex(of: letter) ?? 0, total: total, ignoringArticles: articles,
                       maxProbes: maxProbes, nameAt: nameAt)
    }

    /// Round 13: the first offset whose name sorts after "z" (other scripts, emoji; `rank` 27), as `seek` finds a
    /// letter's: the car's "#" songs that come last in the server's order.
    /// Round 44 L1 (D697): `articles` for lists whose sort drops them (albums), as `seek` takes them.
    public static func seekPastZ(total: Int?, ignoringArticles articles: [String] = [], maxProbes: Int = 64,
                                 nameAt: @Sendable (Int) async throws -> String?) async throws -> Int {
        try await seek(rank: 27, total: total, ignoringArticles: articles, maxProbes: maxProbes, nameAt: nameAt)
    }

    private static func seek(rank wanted: Int, total: Int?, ignoringArticles articles: [String],
                             maxProbes: Int, nameAt: @Sendable (Int) async throws -> String?) async throws -> Int {
        guard wanted > 0 else { return 0 }
        var probes = 0
        func name(_ offset: Int) async throws -> String? {
            try Task.checkCancellation()   // the screen went away: stop reading
            return try await nameAt(offset)
        }
        // Round 30 F fix round 1 (owner item 13, 2026-11-30; D425): the server's order is its own sort name (sort tag,
        // leading quotes, brackets and "¡" "¿" dropped), so a few names sit out of our rank's order: "¡Forward, Russia!"
        // (ours "#", rank 27) among the F's, "(What's the Story)" (rank 0) among the W's, an album whose sort tag files
        // it under another letter. A probe that trusted such a name sent the jump to the wrong place, often a "#" album.
        // For a letter, a probe is decided by names filed under letters, checked against the next one: a name filed
        // under "#" defers to the next letter name (within `lookahead`), and a letter name that reaches the letter
        // must be followed by one that does too.
        let lettersOnly = (1...26).contains(wanted)
        let lookahead = 4
        /// The rank of the first name filed under a letter after `offset` (27 at the list's end); nil if none is near.
        func letterRank(after offset: Int) async throws -> Int? {
            for i in (offset + 1)...(offset + lookahead) {
                guard let n = try await name(i) else { return 27 }
                let r = rank(n, articles)
                if (1...26).contains(r) { return r }
            }
            return nil
        }
        func reaches(_ offset: Int) async throws -> Bool {
            probes += 1   // a decision; its look-ahead reads (at most `lookahead` more) don't spend the budget
            guard let first = try await name(offset) else { return true }   // past the end
            let r = rank(first, articles)
            guard lettersOnly else { return r >= wanted }
            if (1...26).contains(r) {
                guard r >= wanted else { return false }
                return try await letterRank(after: offset).map { $0 >= wanted } ?? true
            }
            return try await letterRank(after: offset).map { $0 >= wanted } ?? (r >= wanted)
        }
        var lo = 0, hi: Int
        if let total {
            // Round 32 TV security fix round (M1; D454): a hostile total (`X-Total-Count: 9223372036854775807`) can't
            // push an offset near `Int.max`, where the look-ahead's `offset + lookahead` would trap.
            hi = min(max(total, 0), Int.max / 4)
        } else if try await reaches(0) {
            hi = 0
        } else {
            var probe = 1
            var bounded = true
            while try await !reaches(probe) {
                lo = probe + 1
                guard probes < maxProbes / 2, probe < Int.max / 4 else { bounded = false; break }
                probe *= 2
            }
            hi = bounded ? probe : lo
        }
        while lo < hi, probes < maxProbes {
            let mid = lo + (hi - lo) / 2
            if try await reaches(mid) { hi = mid } else { lo = mid + 1 }
        }
        guard lettersOnly else { return lo }
        // Where the search ended on a name filed under "#", the first name filed under a letter after it, if near.
        for i in lo...(lo + lookahead) {
            guard let n = try await name(i) else { break }
            if (1...26).contains(rank(n, articles)) { return i }
        }
        return lo
    }

    // MARK: - Server-paged lists

    /// Where `letter` is among the items loaded so far, without asking the server; nil when only the server can say.
    /// `windowStart`: the server offset of the first loaded item (a jump far ahead loads from there, so the run it
    /// starts in may have begun earlier and isn't trusted). `complete`: everything from `windowStart` to the end is
    /// loaded, so a missing letter goes to the nearest one.
    ///
    /// Round 30 F fix round 1 (D425): the server's order can put a letter's name out of place (a sort tag files "Magical
    /// Mystery Tour" among the B's), so a letter's run counts only where the next run filed under a letter doesn't go
    /// back before it (or there is none).
    public static func loadedTarget(_ letter: String, sections: [Section], windowStart: Int, complete: Bool) -> Int? {
        let runs = sections.indices.filter { i in
            let s = sections[i]
            guard s.key == letter, windowStart == 0 || s.range.lowerBound > 0 else { return false }
            return letter == "#" ? s.isFirstOfKey : inOrder(i, sections)
        }
        if let first = runs.first { return sections[first].range.lowerBound }
        guard windowStart == 0 else { return nil }
        return complete ? target(letter, in: sections)?.range.lowerBound : nil
    }

    /// The letter run at `i` is in the server's order: the next run filed under a letter is at or after its letter.
    private static func inOrder(_ i: Int, _ sections: [Section]) -> Bool {
        let own = letters.firstIndex(of: sections[i].key) ?? 0
        guard let next = sections[(i + 1)...].first(where: { $0.key != "#" }) else { return true }
        return (letters.firstIndex(of: next.key) ?? 0) >= own
    }

    /// How a paged list reaches the server offset a seek found.
    public enum WindowMove: Sendable, Equatable {
        /// Loaded already: this many items into the window.
        case scroll(Int)
        /// A few pages ahead: read on until the offset is loaded.
        case pageForward(untilOffset: Int)
        /// Far ahead, or before the window: load from the offset instead.
        case restart(at: Int)
    }

    /// `windowStart..<windowEnd`: the server offsets loaded. Ahead by at most `forwardLimit`: page forward.
    public static func move(toOffset offset: Int, windowStart: Int, windowEnd: Int, forwardLimit: Int) -> WindowMove {
        let offset = max(offset, 0)
        if offset < windowStart { return .restart(at: offset) }
        if offset < windowEnd { return .scroll(offset - windowStart) }
        return offset - windowEnd <= forwardLimit ? .pageForward(untilOffset: offset) : .restart(at: offset)
    }

    // MARK: - Folding

    /// 0: files under "#" and sorts before "a"; 1–26: A–Z; 27: other scripts, emoji and symbols after "z". Round 13:
    /// public, so the car can put the phone's songs in the server's order offline.
    public static func rank(_ name: String, _ articles: [String] = []) -> Int {
        guard let scalar = firstFolded(name, articles) else { return 0 }
        if let i = letterIndex(scalar) { return i }
        return scalar.value < 0x61 ? 0 : 27
    }

    private static func letterIndex(_ s: Unicode.Scalar) -> Int? {
        (0x61...0x7A).contains(s.value) ? Int(s.value - 0x61) + 1 : nil
    }

    /// Letters that don't decompose, so diacritic folding leaves them: folded by hand, as Navidrome's sort does.
    private static let ligatures: [Character: Unicode.Scalar] = [
        "œ": "o", "Œ": "o", "æ": "a", "Æ": "a", "ø": "o", "Ø": "o", "ß": "s", "ẞ": "s", "ł": "l", "Ł": "l",
        "đ": "d", "Đ": "d", "þ": "t", "Þ": "t", "ð": "d", "Ð": "d", "ı": "i",
    ]

    /// The first character of the (article-free) name, folded to one scalar. Nil for an empty or blank name.
    private static func firstFolded(_ name: String, _ articles: [String]) -> Unicode.Scalar? {
        let base = articles.isEmpty ? name.drop(while: \.isWhitespace) : sortName(name, ignoringArticles: articles)
        guard let first = base.first else { return nil }
        if let mapped = ligatures[first] { return mapped }
        return String(first).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.first
    }
}
