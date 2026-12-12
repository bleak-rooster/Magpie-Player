import AurralKit
import Foundation
import MagpieCore

/// Round 33 A1 (owner, 2026-12-08): one tile of the TV's Discover: one of the signed-in user's Aurral flows or Aurral
/// playlists, with the Navidrome playlist Aurral made for it when there is one (D515). Flows and playlists sit together
/// in one grid ("Aurral playlists and flows are combined together"), each saying which it is in words.
public struct TVDiscoverItem: Sendable, Equatable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable { case flow, playlist }

    /// Aurral's id for the flow or playlist (unique among the user's items).
    public var id: String
    public var name: String
    public var kind: Kind
    /// The Navidrome playlist Aurral made for it (D181's names, D202's claims); nil while it is still being made (D271).
    public var playlist: Playlist?
    /// How far a run has got, while one is under way and Aurral counts it.
    public var progress: AurralProgress?
    /// Round 34 D1: another user's item's owner (Aurral's username), shown quietly under the line; nil for the user's own
    /// and for a playlist no item could claim (no owner is guessed, D205).
    public var owner: String?

    public init(id: String, name: String, kind: Kind, playlist: Playlist?, progress: AurralProgress? = nil,
                owner: String? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.playlist = playlist; self.progress = progress
        self.owner = owner
    }

    /// A page's route: by Aurral's id and the playlist (consistent with `==`; `AurralProgress` isn't hashable).
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(playlist?.id)
    }

    /// Under the tile: "Flow · 25 songs", "Playlist · 12 songs"; still being made: "Getting songs: 3 of 10", else
    /// "Not ready yet. Check back later." (the phone's D271 words; never "Downloading": the TV starts nothing).
    public var line: String {
        if let playlist { return TVDiscoverCopy.itemLine(kind, songs: playlist.songCount) }
        if let progress { return TVDiscoverCopy.progress(progress) }
        return TVDiscoverCopy.notReady
    }

    /// Fix round 1 (task review M6): what VoiceOver reads, the kind first: "Flow, Weekly Flow, 25 songs", "Flow, Fresh
    /// Finds, Not ready yet. Check back later."
    /// Round 34 D1: another user's ends with D205's "made by sam".
    public var accessibilityLabel: String {
        let detail = playlist.map { TVBrowseCopy.songCount($0.songCount) } ?? line
        let label = "\(TVDiscoverCopy.kindName(kind)), \(name), \(detail)"
        return owner.map { "\(label), \(TVDiscoverCopy.madeBy($0))" } ?? label
    }

    /// The line's symbol (state is text plus a symbol, never a shape alone).
    public var symbol: String {
        if playlist != nil { return kind == .flow ? "sparkles" : "music.note.list" }
        return progress != nil ? "clock" : "hourglass"
    }
}

/// Round 33 A1 (owner, 2026-12-08, R4): which Navidrome playlists are Aurral's, and Discover, by the phone's rules with
/// what a read-only TV reads (D515–D517).
/// Round 34 D1 (owner, 2026-12-08): "ensure all of the flows and playlists that are part of Aurral are included in the
/// discover section and are not shown in the playlists section … In Discover, it should only show one version, and there
/// should be a setting to only show your own playlists/flows" (proposed D525–D529). Root cause of "only the last flow I
/// created": a name the owner's flow shared with another user's (Aurral's default flows, the same chart) claimed
/// nothing by name (D203 step 4), D272 then withheld the flow's tile, and R-M4 left its playlist in Playlists; only a
/// flow with a name nobody else used reached Discover. Now, as the phone does (`performDiscoverRead`):
/// - **Identity** (D181–D184, D202–D204, D361, D362): the playlists named as any Aurral item (anyone's, D181's forms) are
///   Aurral's; D182 without proof keeps every one of them Aurral's (the TV never reads Aurral's copies, library or jobs:
///   the phone's "can't tell"). On Aurral 3 (the bootstrap says contract 2) with Navidrome's native paths, step 0 claims
///   each item's own file copy and finds the old copies (`DiscoverIdentity.fileEvidence`, in the phone's two orders,
///   exact names for an admin); then `DiscoverIdentity.resolve` with step 0's claims and D204's saved claims (else the
///   saved ids upgraded, `migrate`), with no songs or jobs (D203 step 3 and D251 stay out). A read without the bootstrap
///   or the paths is no evidence: the saved claims and old copies stand in, and the name rules decide.
/// - **Discover, one version per name** (`TVDiscoverOneVersion`): every item, the user's and other users', its claimed
///   playlist or none yet (D271), and every unclaimed playlist with songs (D202's Q1, never an owner guessed); an item an
///   unclaimed playlist with songs carries the name of gets no tile of its own (D272: that playlist may be it). Grouped by
///   the item's own name (`DiscoverRules.versionKey`; an unclaimed playlist by the items it is named as), one tile each.
///   Old copies (D362) and empty unclaimed playlists (D273) are never tiles. All lists every name; Yours only the user's
///   own items (Aurral's owner, `AurralStatus.scoped`), still one per name.
/// - **Left out of Playlists** (supersedes R-M4 for the TV): every playlist named as any Aurral item, claimed or not, the
///   user's or another's, old copies included; under All, Discover reaches each name.
/// - **D75's stickiness** (fix round 1, task review M3): a playlist an earlier read left out (`keeping`) and no item is
///   named as now stays out, as a tile of its own under its own name (All and Yours: what it was isn't known), while the
///   music server still lists it; sign-out forgets it.
/// - Fix round 1 (security S-L5): at most `itemCap` of each of the status' lists are read.
/// - Round 37 A (owner, 2026-12-13, D570): with a status that is the known user's whole answer, D75's kept tile stays only
///   for an item Aurral still lists (by a saved claim); one Aurral no longer lists is gone: no tile, still out of Playlists.
public struct TVDiscoverSplit: Sendable, Equatable {
    /// Discover under All, A–Z (flows and playlists mixed: one grid), one tile per name.
    public private(set) var items: [TVDiscoverItem] = []
    /// Round 34 D1: Discover under Yours: the user's own, one tile per name.
    public private(set) var yours: [TVDiscoverItem] = []
    /// Aurral's Navidrome playlists: Playlists leaves these out while Aurral is signed in.
    public private(set) var aurralPlaylistIds: Set<String> = []
    /// Round 34 D1 (D204): the claims to save for the next read; nil with no items listed (nothing is reassigned).
    public private(set) var provenClaims: [String: String]?
    /// Round 34 D1 (D362): the old copies to save for the next read; nil when the contract isn't known (the saved ones
    /// stay as they are); empty on 2.13.
    public private(set) var leftovers: [String: String]?
    /// Fix round 2 (N1): the user's own plain playlists to save for the next read (nil: the paths weren't read this pass,
    /// so the saved set stays as it is).
    public private(set) var usersOwnPlainToSave: Set<String>?

    /// Nothing told apart (Aurral signed out, or not read yet and nothing saved): Playlists is unchanged.
    public static let none = TVDiscoverSplit()

    /// S-L5: the most items of each of the status' lists (flows, the user's playlists, other users') used.
    public static let itemCap = 1_000

    /// The prefix a kept playlist's tile id carries (never an Aurral id: those never contain a colon here).
    public static let keptPrefix = "kept:"
    /// Round 34 D1: the prefix of an unclaimed playlist's tile id.
    public static let playlistPrefix = "playlist:"

    init() {}

    /// D185: before Aurral answers (launch, Aurral down), the ids the last read found keep them out of Playlists.
    public init(savedAurralPlaylistIds: Set<String>) {
        aurralPlaylistIds = savedAurralPlaylistIds
    }

    /// `status`: Aurral's `/api/playlists/status`, already scoped to the signed-in user (`AurralStatus.scoped(to:)`,
    /// which `AurralClient.status()` does: no user, no items). `playlists`: every Navidrome playlist the account sees.
    /// `keeping`: the ids an earlier read left out of Playlists (M3). `evidence`: the bootstrap, the native paths and what
    /// earlier reads saved (Round 34 D1).
    public init(status: AurralStatus, playlists: [Playlist], keeping: Set<String> = [], evidence: TVDiscoverEvidence = .none) {
        var seen = Set<String>()
        // R37A fix round 1 (M4): the known user's whole answer, and none of it cut at `itemCap` here either.
        let whole = status.userKnown
            && [status.flows, status.sharedPlaylists, status.othersPlaylists].allSatisfy { $0.count <= Self.itemCap }
        let flows = status.flows.prefix(Self.itemCap).map { ($0, TVDiscoverItem.Kind.flow) }
        let shared = status.sharedPlaylists.prefix(Self.itemCap).map { ($0, TVDiscoverItem.Kind.playlist) }
        let mine: [(flow: AurralFlow, kind: TVDiscoverItem.Kind)] =
            (flows + shared).filter { !$0.0.id.isEmpty && seen.insert($0.0.id).inserted }
        let others = status.othersPlaylists.prefix(Self.itemCap).filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        let every = mine.map(\.flow) + others
        // D181, D184: named as anyone's item (in the playlists' order; a blank name matches nothing). D182 without proof:
        // every one is Aurral's.
        // Fix round 1 (F2): the user's own plain playlist named only as other users' items is theirs (D182's "the owner's
        // own same-named playlist"), never Aurral's: never claimed, never an old copy, never out of Playlists.
        let anyNamed = DiscoverRules.flowPlaylists(flows: every, playlists: playlists).map(\.playlist)
        let ownPlain = Self.usersOwnPlain(anyNamed, mine: Set(mine.map(\.flow.id)), every: every, evidence: evidence)
        if evidence.paths != nil { usersOwnPlainToSave = ownPlain }   // fix round 2 (N1): proven this pass
        let named = anyNamed.filter { !ownPlain.contains($0.id) }
        let namedIds = Set(named.map(\.id))
        // D360–D362: step 0's claims and the old copies, on Aurral 3 only.
        let files = Self.fileEvidence(status: status, every: every, named: named, evidence: evidence)
        let old: [String: String]
        switch evidence.bootstrap.map(\.isAurral3) {
        case false?: old = [:]; leftovers = [:]   // 2.13 (or a contract the phone doesn't vouch for): no old copies
        case nil: old = evidence.savedLeftovers.filter { namedIds.contains($0.key) }   // not read: the saved ones
        case true?:
            old = (files?.leftovers ?? evidence.savedLeftovers).filter { namedIds.contains($0.key) }
            leftovers = old
        }
        let current = named.filter { old[$0.id] == nil }
        // D203 with step 0's claims and D204's saved claims (else the saved ids upgraded, as the phone's first read).
        let saved = evidence.savedClaims ?? DiscoverIdentity.migrate(oldIds: keeping, aurralItems: every, playlists: named)
        let assignment = DiscoverIdentity.resolve(aurralItems: every, playlists: current, jobs: [], saved: saved, entries: [:],
                                                  fileClaims: files?.claims ?? [:])
        // Z1: with no items listed nothing is reassigned. Round 37 A (D570): unless the status is the known user's whole
        // answer: then the claims of items Aurral no longer lists go too.
        if !every.isEmpty || whole { provenClaims = assignment.proven }
        let candidates = Self.candidates(status: status, mine: mine, others: others, current: current,
                                         claims: assignment.claims, playlists: playlists)
        // M3 (D75): what was left out and no item is named as now stays out, as a tile of its own. Fix round 1 (F7): under
        // Yours only when the music server says the signed-in user owns it.
        // Round 37 A (owner, 2026-12-13, D570): once Aurral has answered for a known user, a kept playlist is a tile only
        // while a saved claim (D204) ties it to an item Aurral still lists (a flow renamed before its playlist); any other
        // is gone (deleted in Aurral): out of Playlists while the server lists it, never a tile.
        let listedIds = Set(every.map(\.id))
        let stillClaimed = Set((evidence.savedClaims ?? [:]).filter { listedIds.contains($0.key) }.values)
        var kept: [TVDiscoverCandidate] = []
        var keptIds = Set<String>()
        for playlist in playlists where keeping.contains(playlist.id) && !namedIds.contains(playlist.id)
            && !ownPlain.contains(playlist.id) && keptIds.insert(playlist.id).inserted {
            guard !whole || stillClaimed.contains(playlist.id) else { continue }   // Round 37 A: gone
            let key = DiscoverRules.versionKey(playlist.name)
            kept.append(TVDiscoverCandidate(
                item: TVDiscoverItem(id: Self.keptPrefix + playlist.id, name: playlist.name, kind: .playlist, playlist: playlist),
                rank: .unclaimedWithSongs, createdAt: nil, group: key.isEmpty ? Self.keptPrefix + playlist.id : key,
                yours: Self.owns(playlist, evidence.navidromeUsername)))
        }
        aurralPlaylistIds = namedIds.union(keptIds)
        items = TVDiscoverOneVersion.choose(candidates + kept, yoursOnly: false)
        yours = TVDiscoverOneVersion.choose(candidates + kept, yoursOnly: true)
    }

    /// Discover under the shared All / Yours choice (Round 34 D1: one setting for Playlists and Discover).
    public func items(for show: TVPlaylistShow) -> [TVDiscoverItem] { show == .all ? items : yours }

    /// Playlists without Aurral's (the phone's rule, D185, D189; Round 34 D1: everything named as Aurral's).
    public func playlistsShown(_ playlists: [Playlist]) -> [Playlist] {
        aurralPlaylistIds.isEmpty ? playlists : playlists.filter { !aurralPlaylistIds.contains($0.id) }
    }

    // MARK: - Round 34 D1 pieces

    /// The phone's `readDiscoverFiles`: nil unless the bootstrap says Aurral 3 and Navidrome's paths were read, with
    /// items listed and playlists named (no evidence otherwise). Exact names only from a bootstrap read in this pass that
    /// names an admin (fix round 1, F5), in both orders Aurral may have used (`listedOrder`).
    static func fileEvidence(status: AurralStatus, every: [AurralFlow], named: [Playlist],
                             evidence: TVDiscoverEvidence) -> DiscoverIdentity.FileEvidence? {
        guard evidence.bootstrap?.isAurral3 == true, let paths = evidence.paths, !every.isEmpty, !named.isEmpty else { return nil }
        return DiscoverIdentity.fileEvidence(bootstrap: evidence.bootstrap, items: listedOrder(status, othersFirst: false),
                                             playlists: named, paths: paths, exactNames: evidence.exactNames,
                                             alternativeOrder: listedOrder(status, othersFirst: true))
    }

    /// The phone's `AppModel.aurralListedOrder` (fix round 1 I1 (a), fix round 3 m1), line for line from the raw status
    /// lists (fix round 1, F11): flows, then static playlists, each kind the user's before other users' (or other users'
    /// first, the second order step 0 checks). Another user's item is a flow when Aurral sent its recipe.
    static func listedOrder(_ status: AurralStatus, othersFirst: Bool) -> [AurralFlow] {
        let othersFlows = status.othersPlaylists.filter { $0.recipe != nil }   // a recipe is decoded for flows only
        let othersStatic = status.othersPlaylists.filter { $0.recipe == nil }
        return othersFirst ? othersFlows + status.flows + othersStatic + status.sharedPlaylists
            : status.flows + othersFlows + status.sharedPlaylists + othersStatic
    }

    /// Fix round 1 (F2; the phone's D182, and its M7 rule for what "may be their own playlist", `ownFileless`): of the
    /// named playlists, the ones the music server says the signed-in user owns, under an item's plain name, named as no
    /// item of the user's own (F1 wins then: still Aurral's).
    /// Fix round 2 (N1, N2; controller ruling): only on positive evidence, as the phone's M7 rule: Navidrome's native list
    /// read in this pass gave it an empty path (no file). A playlist the list left out, or a pass with no paths (2.13, a
    /// failed native read, no bootstrap), is unknown: D182 without proof keeps it Aurral's, except the ones an earlier
    /// pass proved (`savedUsersOwnPlain`, reused as the phone reuses `discoverLeftoversUncounted`). Aurral publishes
    /// through one Navidrome account, maybe the user's, with the bare name whenever names don't collide, so the owner and
    /// the name alone never prove it.
    static func usersOwnPlain(_ named: [Playlist], mine: Set<String>, every: [AurralFlow],
                              evidence: TVDiscoverEvidence) -> Set<String> {
        guard let username = evidence.navidromeUsername, !username.isEmpty else { return [] }
        let index = DiscoverRules.SameNameIndex(items: every)
        return Set(named.filter { playlist in
            guard owns(playlist, username) else { return false }
            if let paths = evidence.paths {
                guard paths[playlist.id] == "" else { return false }   // a file, or left out of the list: not proven
            } else if !evidence.savedUsersOwnPlain.contains(playlist.id) {
                return false   // no path known this pass and never proven: Aurral's
            }
            let items = index.itemIds(named: playlist.name)
            guard items.isDisjoint(with: mine) else { return false }
            // Only the plain name: Aurral's own forms ("sam - Road Trip", "[A] …", " (2)") are Aurral's even when
            // Navidrome names the user the owner (Aurral publishes through one Navidrome account, maybe theirs).
            let name = DiscoverRules.normalised(playlist.name)
            return every.contains { items.contains($0.id) && DiscoverRules.normalised($0.name) == name }
        }.map(\.id))
    }

    /// The music server names `username` the playlist's owner (case-insensitively, as Navidrome signs in).
    static func owns(_ playlist: Playlist, _ username: String?) -> Bool {
        guard let username, !username.isEmpty, let owner = playlist.owner else { return false }
        return owner.caseInsensitiveCompare(username) == .orderedSame
    }

    /// Every possible tile with its rank and name group (`TVDiscoverOneVersion`).
    static func candidates(status: AurralStatus, mine: [(flow: AurralFlow, kind: TVDiscoverItem.Kind)], others: [AurralFlow],
                           current: [Playlist], claims: [String: String], playlists: [Playlist]) -> [TVDiscoverCandidate] {
        let byId = Dictionary(playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let claimed = Set(claims.values)
        let every = mine.map(\.flow) + others
        let kinds = Dictionary(mine.map { ($0.flow.id, $0.kind) } + others.map { ($0.id, $0.recipe != nil ? .flow : .playlist) },
                               uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(every.map { item -> (String, String) in
            let key = DiscoverRules.versionKey(item.name)
            return (item.id, key.isEmpty ? "item:" + item.id : key)
        }, uniquingKeysWith: { first, _ in first })
        // D272: an unclaimed playlist with songs may be any item whose name it carries: those items get no tile.
        let index = DiscoverRules.SameNameIndex(items: every)
        let unclaimed = current.filter { !claimed.contains($0.id) && $0.songCount > 0 }   // D273: never an empty one
        let withheld = Set(unclaimed.flatMap { index.itemIds(named: $0.name) })
        var list: [TVDiscoverCandidate] = []
        let myIds = Set(mine.map(\.flow.id))
        for item in every {
            let isMine = myIds.contains(item.id)
            // Fix round 1 (F6): another user's with no name Aurral gave is "someone else", never left without a caption.
            let owner = isMine ? nil
                : item.ownerUsername?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? TVDiscoverCopy.someoneElse
            let kind = kinds[item.id] ?? .flow
            let group = groups[item.id] ?? "item:" + item.id
            if let id = claims[item.id], let playlist = byId[id] {
                list.append(TVDiscoverCandidate(
                    item: TVDiscoverItem(id: item.id, name: item.name, kind: kind, playlist: playlist, owner: owner),
                    rank: isMine ? .mineClaimed : .othersClaimed, createdAt: item.createdAt, group: group, yours: isMine))
            } else if !withheld.contains(item.id) {
                list.append(TVDiscoverCandidate(
                    item: TVDiscoverItem(id: item.id, name: item.name, kind: kind, playlist: nil,
                                         progress: isMine ? status.progress(flowId: item.id) : nil, owner: owner),
                    rank: isMine ? .mine : .others, createdAt: item.createdAt, group: group, yours: isMine))
            }
        }
        // D202 (Q1): a playlist named as Aurral's that no item claimed, with songs: a tile with no owner, grouped with the
        // items it is named as (the first of their groups). Fix round 1 (F1): one carrying the name of one of the user's
        // own items is that name's tile for the user (above another user's copy, under Yours too), in the own item's group.
        for playlist in unclaimed {
            let items = index.itemIds(named: playlist.name)
            let own = items.intersection(myIds)
            let group = (own.isEmpty ? items : own).compactMap { groups[$0] }.min() ?? Self.playlistPrefix + playlist.id
            let kind: TVDiscoverItem.Kind = items.contains { kinds[$0] == .flow } ? .flow : .playlist
            list.append(TVDiscoverCandidate(
                item: TVDiscoverItem(id: Self.playlistPrefix + playlist.id, name: playlist.name, kind: kind, playlist: playlist),
                rank: own.isEmpty ? .unclaimedWithSongs : .mineUnclaimed, createdAt: nil, group: group, yours: !own.isEmpty))
        }
        return list
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
