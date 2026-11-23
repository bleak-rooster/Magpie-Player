import AurralKit
import Foundation
import MagpieCore
import NavidromeKit

/// Round 29 B (owner, 2026-11-23, item 3): "The ability to split playlists and flows based on the user is lost. Right
/// now every flow comes up twice since I can see everyone's flows and playlists when I want to only see it once based on
/// whoever the flow/playlist belongs to." Q6: "When off, I don't see any flows in Discover but I see all playlists within
/// Playlists." (D359–D364.)
///
/// Root cause (reproduced in `OneRowPerFlowAppTests`): on Aurral 3 each flow has two Navidrome copies with the same songs
/// (Aurral 3's `_playlists/<name>.m3u` file and an older one: a 2.13 copy Aurral couldn't delete, or 2.13's file at its
/// old folder), so D203 met a tie and claimed neither (H1): both waited under everyone's (two rows per flow) and, by
/// D272, held back the flow's own row (none with the switch off). And `staticPlaylists` went unread (H3, D352), so every
/// Aurral playlist's copy was an ordinary playlist.
///
/// On an Aurral 3 read (app contract 2) only:
/// - Navidrome's native playlist list is read (`nativePlaylists`, read only) for each playlist's file path; a failure or
///   a missing path is no evidence, and D203 decides as before (D360).
/// - Step 0: a playlist at `…/_playlists/<file>.m3u`, `<file>` an item's Aurral file name (`AurralPlaylistFiles`), is
///   that item's, saved like a proven claim (D361).
/// - On a read that found an item's file copy, a playlist named as one of Aurral's that D182 keeps as Aurral's but that
///   isn't at a current `_playlists` path is an **old copy**: Aurral's (out of every Playlists list), never a Discover
///   row, never claimed, never read for songs again; saved per account (`magpie.discoverLeftovers.<scope>`, forgotten with
///   the Discover keys and at sign-out) and counted for Settings › Aurral (`discoverLeftoverCount`, C's line). Nothing is
///   sent to Navidrome or Aurral about them: **Magpie never deletes an old copy** (D362).
/// 2.13 (contract 1) is unchanged: none of this runs, and nothing is asked of Navidrome's native list.
extension AppModel {
    nonisolated static let discoverLeftoversKeyPrefix = "magpie.discoverLeftovers."
    nonisolated static func discoverLeftoversKey(_ scope: String) -> String { discoverLeftoversKeyPrefix + scope }
    /// Fix round 1 (M7): the old copies left out of Settings' count (no file, owned by the signed-in Navidrome user).
    nonisolated static let discoverLeftoversUncountedKeyPrefix = "magpie.discoverLeftoversUncounted."
    nonisolated static func discoverLeftoversUncountedKey(_ scope: String) -> String {
        discoverLeftoversUncountedKeyPrefix + scope
    }

    /// D362: the old copies as last saved for the account, `[playlistId: aurralItemId]` (the item they are named as; ""
    /// when unknown). None without Aurral.
    var discoverLeftovers: [String: String] {
        guard aurralSetUp, let scope = navidromeScope else { return [:] }
        return appDefaults.dictionary(forKey: Self.discoverLeftoversKey(scope)) as? [String: String] ?? [:]
    }

    var discoverLeftoverIds: Set<String> { Set(discoverLeftovers.keys) }

    /// What Settings › Aurral › Aurral playlists' footer counts (C renders it, plan §8): every old copy, anyone's, except
    /// one without a file that the signed-in Navidrome user owns: it may be their own playlist, so "you can delete it in
    /// Navidrome" never points at it (fix round 1, M7). It stays hidden all the same.
    var discoverLeftoverCount: Int {
        guard aurralSetUp, let scope = navidromeScope else { return 0 }
        let uncounted = Set(appDefaults.stringArray(forKey: Self.discoverLeftoversUncountedKey(scope)) ?? [])
        return discoverLeftoverIds.subtracting(uncounted).count
    }

    func isDiscoverLeftover(_ playlistId: String) -> Bool { discoverLeftovers[playlistId] != nil }

    /// Whether the signed-in Aurral speaks app contract 2 (Aurral 3), as last read: nil before the bootstrap is read.
    /// Round 29 A's `AurralCapabilities.contract` (D352).
    var discoverOnAurral3: Bool? {
        guard aurralSetUp, let bootstrap = discover.bootstrap else { return nil }
        return bootstrap.capabilities.contract == .v2_3x
    }

    /// Fix round 1 (I1 (a)): every Aurral item in Aurral's own order as far as the status Magpie keeps shows it: flows,
    /// then static playlists (`playlistManager._playlistEntities`), each kind in the order listed. The client keeps the
    /// user's own apart from other users' (`AurralStatus.scoped`), so within a kind the user's come before other users';
    /// where that guess and an equal `createdAt` meet, step 0's guard (D361) claims nothing rather than guess.
    /// Fix round 3 (m1): `othersFirst`: the other users' items first within each kind, the second order step 0 checks
    /// every prediction against (an item is claimed only when both orders name the same file).
    nonisolated static func aurralListedOrder(_ status: AurralStatus, othersFirst: Bool = false) -> [AurralFlow] {
        let othersFlows = status.othersPlaylists.filter { $0.recipe != nil }   // a recipe is decoded for flows only
        let othersStatic = status.othersPlaylists.filter { $0.recipe == nil }
        return othersFirst ? othersFlows + status.flows + othersStatic + status.sharedPlaylists
            : status.flows + othersFlows + status.sharedPlaylists + othersStatic
    }

    /// One read of Navidrome's playlist paths: step 0's evidence, and the playlists listed without a file that the
    /// signed-in Navidrome user owns (M7).
    struct DiscoverFileRead {
        var evidence: DiscoverIdentity.FileEvidence
        var ownFileless: Set<String>
    }

    /// Hook from `performDiscoverRead`, once the playlists named as Aurral's are known and before their songs are read.
    /// `items`: every Aurral item listed, in Aurral's order (`aurralListedOrder`); `named`: the Navidrome playlists named
    /// as one. Nil when there is nothing to go by (2.13; the bootstrap not read yet, when the saved claims (D204) and old
    /// copies stand in; Navidrome's native list unreadable). Nothing is sent for it but the one native read.
    /// `alternativeOrder`: the same items with other users' first (m1).
    func readDiscoverFiles(items: [AurralFlow], alternativeOrder: [AurralFlow]? = nil, named: [Playlist],
                           scope: String) async -> DiscoverFileRead? {
        guard let aurral3 = discoverOnAurral3 else { return nil }
        guard aurral3 else {
            appDefaults.removeObject(forKey: Self.discoverLeftoversKey(scope))   // 2.13: no old copies (D362 is v2 only)
            appDefaults.removeObject(forKey: Self.discoverLeftoversUncountedKey(scope))
            return nil
        }
        guard !items.isEmpty, !named.isEmpty,
              let natives = try? await request({ try await $0.nativePlaylists() }), navidromeScope == scope else { return nil }
        // M2: only what the native list gave is evidence ("" for no file); a playlist it didn't give is unknown.
        var paths: [String: String] = [:]
        for row in natives { if let path = row.path { paths[row.id] = path } }
        let me = session?.username ?? ""
        let ownFileless = Set(natives.filter { row in
            row.hasNoFile && !me.isEmpty && row.ownerName?.caseInsensitiveCompare(me) == .orderedSame
        }.map(\.id))
        let exact = discover.bootstrap?.user?.isAdmin == true   // an admin is shown every user's items
        guard let evidence = DiscoverIdentity.fileEvidence(bootstrap: discover.bootstrap, items: items, playlists: named,
                                                           paths: paths, exactNames: exact,
                                                           alternativeOrder: alternativeOrder) else { return nil }
        return DiscoverFileRead(evidence: evidence, ownFileless: ownFileless)
    }

    /// Hook from `performDiscoverRead`, once D182 decided which playlists are Aurral's (`kept`): the old copies to hide
    /// and save. A read with file evidence replaces the saved ones (only those D182 keeps as Aurral's: the owner's own
    /// same-named playlist is never one); without (Navidrome's list unreadable), the saved ones stand while the server
    /// still has them and they are still Aurral's. With the contract unknown (the bootstrap unreadable) the saved ones
    /// are used as they are; on 2.13 there are none. Returns the old copies' ids.
    func noteDiscoverLeftovers(_ read: DiscoverFileRead?, kept: [DiscoverPlaylist], scope: String) -> Set<String> {
        let keptIds = Set(kept.map(\.playlist.id))
        switch discoverOnAurral3 {
        case false?: return []
        case nil: return discoverLeftoverIds.intersection(keptIds)
        case true?: break
        }
        let leftovers = (read?.evidence.leftovers ?? discoverLeftovers).filter { keptIds.contains($0.key) }
        let savedUncounted = Set(appDefaults.stringArray(forKey: Self.discoverLeftoversUncountedKey(scope)) ?? [])
        let uncounted = (read?.ownFileless ?? savedUncounted).intersection(leftovers.keys)
        if leftovers.isEmpty { appDefaults.removeObject(forKey: Self.discoverLeftoversKey(scope)) }
        else { appDefaults.set(leftovers, forKey: Self.discoverLeftoversKey(scope)) }
        if uncounted.isEmpty { appDefaults.removeObject(forKey: Self.discoverLeftoversUncountedKey(scope)) }
        else { appDefaults.set(uncounted.sorted(), forKey: Self.discoverLeftoversUncountedKey(scope)) }
        return Set(leftovers.keys)
    }

    // MARK: - D364: the non-admin hint

    /// Round 29 B (owner Q7): whether playing the library from Aurral only can be chosen in Settings (round 29 E1's
    /// switch): Aurral 3 is signed in and Aurral only isn't on already (E1 wires it, D376; no dead pointers).
    var aurralOnlyCanBeChosen: Bool { aurralOnlyCanBeChosenNow }   // Round 29 E1

    /// D364 (Q7): the line under a user's own Aurral 3 item no Navidrome copy is known to be (none visible, none at its
    /// file path: Aurral 3's copies belong to Navidrome's admin and are private), while Aurral only can be chosen and
    /// isn't on. Nil otherwise.
    func discoverItemHint(_ item: AurralFlow, mine: Bool) -> String? {
        guard mine, discoverOnAurral3 == true, aurralOnlyCanBeChosen else { return nil }
        return DiscoverLeftoversCopy.aurralOnlyHint
    }
}

/// Round 29 B: the words (plan §8, final; British).
enum DiscoverLeftoversCopy {
    /// Under a user's own flow with no copy they can see (Q7).
    static let aurralOnlyHint = "Plays when your library plays from Aurral only. You can switch in Settings \u{203A} Aurral."
}
