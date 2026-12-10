import AurralKit
import Foundation
import MagpieCore

/// Round 34 D1 (owner, 2026-12-08): "there should be no double up of playlists and flows based on who the playlists/flow
/// is named under. In Discover, it should only show one version" (proposed D526). One possible tile for a name: an Aurral
/// item (with its claimed playlist, or with none yet), an unclaimed Aurral playlist with songs, or a playlist an earlier
/// read left out (D75).
struct TVDiscoverCandidate: Equatable {
    /// Which version wins a name, best first.
    enum Rank: Int, Comparable {
        /// The user's own item, with the playlist it claimed.
        case mineClaimed
        /// The user's own item, no playlist known yet (D271's "Not ready yet").
        case mine
        /// Fix round 1 (F1, controller ruling): a playlist no item could claim that carries the name of one of the
        /// user's own items (the one D272 withholds that item for), with songs: the user's own flow never loses its name
        /// to another user's copy, nor vanishes under Yours, when step 0 has no evidence. Listed under Yours, no caption.
        case mineUnclaimed
        /// Another user's item, with the playlist it claimed.
        case othersClaimed
        /// A playlist named as Aurral's that no item could claim, with songs (D202's Q1: no owner guessed); and a
        /// playlist an earlier read left out (D75).
        case unclaimedWithSongs
        /// Another user's item, no playlist known.
        case others

        static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }
    }

    var item: TVDiscoverItem
    var rank: Rank
    /// Aurral's `createdAt` for an item (the oldest wins a tie); nil for a playlist with no item, which comes after.
    var createdAt: Date?
    /// The name it stands for (`DiscoverRules.versionKey`).
    var group: String
    /// Listed under Yours: the user's own items (Aurral's owner, `AurralStatus.scoped`), and D75's kept playlists.
    var yours: Bool
}

enum TVDiscoverOneVersion {
    /// One tile per group: the best rank, then the oldest `createdAt` (none last), then the tile id. `yoursOnly` chooses
    /// among the `yours` candidates only (Yours: still one per name). A–Z by name, then id.
    static func choose(_ candidates: [TVDiscoverCandidate], yoursOnly: Bool) -> [TVDiscoverItem] {
        var best: [String: TVDiscoverCandidate] = [:]
        for candidate in candidates where !yoursOnly || candidate.yours {
            if let current = best[candidate.group], !precedes(candidate, current) { continue }
            best[candidate.group] = candidate
        }
        return best.values.map(\.item).sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    static func precedes(_ a: TVDiscoverCandidate, _ b: TVDiscoverCandidate) -> Bool {
        if a.rank != b.rank { return a.rank < b.rank }
        switch (a.createdAt, b.createdAt) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.item.id < b.item.id
        }
    }
}
