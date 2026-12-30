import Foundation
import MagpieCore
import Search

// Round 12 item 2 (Y2): the car's long lists (Artists, Albums, Playlists) in A–Z. A list is one section per letter ("#",
// then A–Z) with CarPlay's letter scrubber (`indexTitle`). Round 48 (owner, 2026-12-30; D745, D746): Playlists are always
// that whole list (paged with "More…" past the car's item maximum, D231); Artists and Albums too while they fit it, and
// otherwise open a letters screen with one row per letter that has something ("S", "312 artists"), the smallest
// neighbours merged into ranges ("X–Z") only while the screen wouldn't fit. A letter is never split into pages here:
// it opens its whole list, which the pager cuts (D231). Letter sections beyond the car's section limit merge too
// (D747), so the section limit never cuts a page short of the item maximum.

/// What a lettered list holds, for the letters screen's counts.
public enum CPLetterKind: Sendable, Hashable {
    case artists, albums, playlists
    /// Round 13: Songs' letter groups.
    case songs

    func count(_ n: Int) -> String {
        "\(n) \(n == 1 ? singular : plural)"
    }

    /// Round 13: an empty letter group's line ("No artists").
    var none: String { "No \(plural)" }

    private var singular: String {
        switch self {
        case .artists: "artist"
        case .albums: "album"
        case .playlists: "playlist"
        case .songs: "song"
        }
    }

    private var plural: String { singular + "s" }
}

/// One row of the letters screen: a run of the sorted list.
public struct CPLetterGroup: Sendable, Hashable {
    public var firstKey: String
    public var lastKey: String
    /// Positions in the sorted list.
    public var range: Range<Int>

    /// "A" or "X–Z".
    public var title: String { firstKey == lastKey ? firstKey : "\(firstKey)\u{2013}\(lastKey)" }

    /// Stable across reloads, distinct within the screen.
    var id: String { "letters.\(firstKey)-\(lastKey)" }
}

/// One item of a lettered list and the letter it files under.
struct CPLetterEntry: Sendable {
    var key: String
    var sortName: String
    var row: CPRowModel
}

extension CarPlayRows {
    /// The letters screen's groups for `runs` (each letter's count, in list order) within `maxItems` rows. Letters
    /// stay apart while they fit; otherwise the smallest neighbouring pair merges first (leftmost on a tie), until the
    /// screen fits. A letter is never split, however long (D746).
    public static func letterGroups(_ runs: [(String, Int)], maxItems: Int) -> [CPLetterGroup] {
        var groups: [CPLetterGroup] = []
        var offset = 0
        for (key, count) in runs where count > 0 {
            groups.append(CPLetterGroup(firstKey: key, lastKey: key, range: offset..<(offset + count)))
            offset += count
        }
        let limit = max(1, maxItems)
        while groups.count > limit, let i = smallestPair(groups.map(\.range.count)) {
            groups[i] = CPLetterGroup(firstKey: groups[i].firstKey, lastKey: groups[i + 1].lastKey,
                                      range: groups[i].range.lowerBound..<groups[i + 1].range.upperBound)
            groups.remove(at: i + 1)
        }
        return groups
    }

    /// Where the neighbouring pair with the fewest items together starts (leftmost on a tie); nil with fewer than two.
    private static func smallestPair(_ sizes: [Int]) -> Int? {
        sizes.indices.dropLast().min { sizes[$0] + sizes[$0 + 1] < sizes[$1] + sizes[$1 + 1] ||
            (sizes[$0] + sizes[$0 + 1] == sizes[$1] + sizes[$1 + 1] && $0 < $1) }
    }

    /// Round 48 (D747): `sections` within `limit` sections. The smallest neighbouring sections merge (header "A–C",
    /// index title the first letter's; order and rows kept) so a page is never cut short of the item maximum by the
    /// car's section limit.
    static func fitSections(_ sections: [CPSectionModel], limit: Int) -> [CPSectionModel] {
        var sections = sections
        let limit = max(1, limit)
        while sections.count > limit, let i = smallestPair(sections.map(\.rows.count)) {
            let (a, b) = (sections[i], sections[i + 1])
            let dash = "\u{2013}"
            let first = a.header?.components(separatedBy: dash).first
            let last = b.header?.components(separatedBy: dash).last
            let header = [first, last].compactMap { $0 }.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
            sections[i] = CPSectionModel(header: header.isEmpty ? nil : header.joined(separator: dash),
                                         rows: a.rows + b.rows, indexTitle: a.indexTitle)
            sections.remove(at: i + 1)
        }
        return sections
    }

    /// Sorts `entries` by letter ("#" first, as the phone's index) then name (or as given, `byName: false`), and lays
    /// them out for the car's limits (D744): the whole list in letter sections, with CarPlay's letter strip, when it
    /// fits `maxItems` (or always, `whole`: Playlists, D745, paged past the maximum); otherwise the letters screen, one
    /// row per letter (D746).
    /// - Parameter lead: a first row that isn't an entry (Albums' Newest); it counts among the items, in a headerless
    ///   section of its own when the list is whole.
    /// - Parameter note: a last row saying the list is incomplete ("Showing 5000 of 6100"); it counts among the items.
    static func lettered(_ entries: [CPLetterEntry], kind: CPLetterKind, maxItems: Int, maxSections: Int,
                         note: String? = nil, lead: CPRowModel? = nil, byName: Bool = true,
                         whole: Bool = false) -> [CPSectionModel] {
        guard !entries.isEmpty else { return state(.empty) }
        let noteRow = note.map { CPRowModel(id: "az.more", title: $0, action: .none) }
        let extras = (lead == nil ? 0 : 1) + (noteRow == nil ? 0 : 1)
        let maxItems = max(1, maxItems), maxSections = max(1, maxSections)
        let order = Dictionary(uniqueKeysWithValues: LetterIndex.letters.enumerated().map { ($1, $0) })
        let sorted = entries.enumerated().sorted { l, r in
            let (a, b) = (l.element, r.element)
            if a.key != b.key { return (order[a.key] ?? 0) < (order[b.key] ?? 0) }
            if byName {
                let byName = a.sortName.localizedStandardCompare(b.sortName)
                if byName != .orderedSame { return byName == .orderedAscending }
            }
            return l.offset < r.offset
        }.map(\.element)
        let paged = sorted.count + extras > maxItems
        if whole || !paged {
            let own = (lead == nil ? 0 : 1) + (noteRow == nil ? 0 : 1)
            let letters = fitSections(letterSections(sorted), limit: maxSections - own - navigationSections(paged, maxSections))
            return (lead.map { [CPSectionModel(header: nil, rows: [$0])] } ?? []) + letters
                + (noteRow.map { [CPSectionModel(header: nil, rows: [$0])] } ?? [])
        }
        var runs: [(String, Int)] = []
        for entry in sorted {
            if let last = runs.last, last.0 == entry.key { runs[runs.count - 1].1 += 1 } else { runs.append((entry.key, 1)) }
        }
        let rows = letterGroups(runs, maxItems: maxItems - extras).map { group -> CPRowModel in
            let members = Array(sorted[group.range])
            let inside = fitSections(letterSections(members),
                                     limit: maxSections - navigationSections(members.count > maxItems, maxSections))
            return CPRowModel(id: group.id, title: group.title, detail: kind.count(members.count),
                              action: .open(.letterGroup(title: group.title, sections: inside)))
        }
        return [CPSectionModel(header: nil, rows: (lead.map { [$0] } ?? []) + rows + (noteRow.map { [$0] } ?? []))]
    }

    /// The sections "More…" and "Previous…" may take of their own on a page of a list that is paged (D231).
    private static func navigationSections(_ paged: Bool, _ maxSections: Int) -> Int {
        paged && CPPager.ownSections(maxSections: maxSections) ? 2 : 0
    }

    /// One section per letter, headed and indexed by it.
    static func letterSections(_ entries: [CPLetterEntry]) -> [CPSectionModel] {
        var sections: [CPSectionModel] = []
        for entry in entries {
            if sections.last?.header == entry.key {
                sections[sections.count - 1].rows.append(entry.row)
            } else {
                sections.append(CPSectionModel(header: entry.key, rows: [entry.row], indexTitle: entry.key))
            }
        }
        return sections
    }

    static func letterEntry(name: String, articles: [String], row: CPRowModel) -> CPLetterEntry {
        CPLetterEntry(key: LetterIndex.key(name, ignoringArticles: articles),
                      sortName: String(LetterIndex.sortName(name, ignoringArticles: articles)), row: row)
    }
}
