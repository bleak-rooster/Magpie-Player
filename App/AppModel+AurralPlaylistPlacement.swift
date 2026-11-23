import AurralKit
import Foundation
import MagpieCore

/// Round 29 C (owner, 2026-11-23, item 2): "The new update makes it so that Flows remain in the Discovered tab but Aurral
/// playlists live in Playlists within Magpie. There should be a setting to ensure it is all within Discover or have it as
/// it currently is" (D365–D368, supersedes D188's toggle).
///
/// - Settings › Aurral › Aurral playlists: **In Discover** (default, Q5) / **In Playlists** / **In both**, per account
///   (`magpie.aurralPlaylistPlacement.<scope>`). An account with D188's switch on reads as In both, off as In Discover;
///   the old key is then removed (D365).
/// - Flows always stay in Discover. The user's own Aurral playlists (status `sharedPlaylists` items, D189's "mine") move
///   by the choice (`AurralPlaylistPlacement`); another user's never enter Playlists (D366).
/// - Which of Discover's playlists are the user's own Aurral playlists: as last read, else from the saved Discover rows
///   (D283), so before Aurral answers and offline they are placed the same way (D185, D367). Not known: a flow (it stays
///   in Discover, as before; when in doubt, nothing moves).
/// - Read-only wherever they show: `canEdit`, `ownPlaylist` and Add/Save to playlist still refuse every Discover
///   playlist (D57, Y6), untouched here.
/// - Switching re-lists Library › Playlists, Library › Discover and Home's two shelves at once and sends nothing; the
///   car's tabs are rebuilt only while they show (`CPLayout.aurralPlaylistPlacement`, D68's rule) (D368).
extension AppModel {
    nonisolated static let aurralPlaylistPlacementKeyPrefix = "magpie.aurralPlaylistPlacement."
    /// Round 22 R22A (D188): the old switch, read once to migrate (moved here from `AppModel+AurralAutoDownload.swift`).
    nonisolated static let showDiscoverInPlaylistsKeyPrefix = "magpie.showDiscoverInPlaylists."

    /// D365: Settings › Aurral › Aurral playlists, per account; In Discover by default and when signed out.
    var aurralPlaylistPlacement: AurralPlaylistPlacement {
        get {
            _ = libraryEdits.playlistsRevision   // observed: the picker and the car follow a switch
            guard let scope = navidromeScope else { return .defaultValue }
            return migratedAurralPlaylistPlacement(scope: scope)
        }
        set {
            guard let scope = navidromeScope else { return }
            let old = migratedAurralPlaylistPlacement(scope: scope)
            appDefaults.set(newValue.rawValue, forKey: Self.aurralPlaylistPlacementKeyPrefix + scope)
            guard newValue != old else { return }
            libraryEdits.playlistsRevision += 1   // Library › Playlists reads again (and the car's tabs, D368)
            discover.everyoneRevision += 1   // Library › Discover lists again
            homeFeedSlot?.sectionsChanged([.discover, .playlists])   // and Home's two shelves
        }
    }

    /// The saved choice; D188's switch, when it is all there is, becomes the choice and is removed.
    private func migratedAurralPlaylistPlacement(scope: String) -> AurralPlaylistPlacement {
        let key = Self.aurralPlaylistPlacementKeyPrefix + scope, legacyKey = Self.showDiscoverInPlaylistsKeyPrefix + scope
        let saved = appDefaults.string(forKey: key)
        let legacy = appDefaults.object(forKey: legacyKey) as? Bool
        let placement = AurralPlaylistPlacement.resolved(saved: saved, legacyShowInPlaylists: legacy)
        if saved == nil, legacy != nil {
            appDefaults.set(placement.rawValue, forKey: key)
            appDefaults.removeObject(forKey: legacyKey)
        }
        return placement
    }

    /// Round 22 R22A (D188), kept for its callers: "Show Discover playlists in Playlists" is In both now. On sets In
    /// both; off sets In Discover.
    var showDiscoverInPlaylists: Bool {
        get { aurralPlaylistPlacement == .inBoth }
        set { aurralPlaylistPlacement = newValue ? .inBoth : .inDiscover }
    }

    // MARK: - Which are the user's own Aurral playlists

    /// The Navidrome ids of the user's own Aurral playlists among Discover's playlists: as last read (an item of the
    /// status' `sharedPlaylists`), else as the saved rows say (kind `playlist`); never another user's, never one Discover
    /// hides (D273). None without Aurral.
    var ownAurralPlaylistIds: Set<String> {
        guard aurralSetUp else { return [] }
        let hidden = hiddenDiscoverPlaylistIds
        if !discover.playlists.isEmpty {
            let others = discover.othersPlaylistIds
            return Set(discover.playlists.filter { entry in
                !entry.flow.id.isEmpty && isSyncedPlaylist(flowId: entry.flow.id)
            }.map(\.playlist.id)).subtracting(others).subtracting(hidden)
        }
        guard let feeds = aurralFeedsScope else { return [] }
        let snapshot = discoverSnapshots.snapshot(root: dataDirectory, scope: feeds)
        return Set(snapshot.rows.filter { $0.item.kind == .playlist }.map(\.playlist.id))
            .subtracting(snapshot.othersPlaylistIds).subtracting(snapshot.hiddenPlaylistIds).subtracting(hidden)
    }

    func isOwnAurralPlaylist(id: String) -> Bool { ownAurralPlaylistIds.contains(id) }

    // MARK: - The lists

    /// Fix round 1 (design M5, review M2): everything one list pass needs to place playlists, read once (the user's own
    /// Aurral playlists, Discover's, others', the hidden ones, the choice), so a pass over hundreds of playlists builds
    /// no set per row. The own ids are read only when the choice moves anything.
    func placementPass() -> AurralPlacementPass {
        let placement = aurralPlaylistPlacement
        // Round 29 B (D362): an old copy is another user's for placing (never in Playlists, whatever the choice) and
        // never the user's own Aurral playlist; it is hidden from Discover too (`hiddenDiscoverPlaylistIds`).
        let leftovers = discoverLeftoverIds
        let others = othersDiscoverPlaylistIds.union(leftovers)
        let own: Set<String> = placement == .inDiscover ? [] : ownAurralPlaylistIds.subtracting(leftovers)
        // Round 29 B end
        return AurralPlacementPass(placement: placement, discoverIds: discoverPlaylistIds, othersIds: others,
                                   ownIds: own, hiddenIds: hiddenDiscoverPlaylistIds, showsEveryone: showEveryonesFlows,
                                   aurralOnlyUser: isAurralOnly ? discover.connection?.username : nil)   // Round 29 E2 fix round 1 (I2)
    }

    /// D188, D366: whether Library › Playlists (All) and the car's Playlists leave `playlist` out (one playlist; a list
    /// uses `placementPass()`). Moved from `AppModel+AurralAutoDownload.swift`.
    func leavesOutOfPlaylists(_ playlist: Playlist) -> Bool { placementPass().leavesOutOfPlaylists(playlist) }

    // MARK: - Offline (D367)

    /// Offline Playlists (Library › Playlists, Home's shelf with `home`, the car's): the playlists on the phone as
    /// Playlists lists them, and the flows on the phone (D283's saved Discover rows, via O2's `offlineFlows`) the choice
    /// moves there: the user's own Aurral playlists with In Playlists and In Discover and Playlists; with the latter, the
    /// user's own flows too (never on Home's shelf).
    func offlinePlaylistsShown(home: Bool = false) async -> [Playlist] {
        let onPhone = await offlineCatalog.playlists(includingRecorded: true)
        let pass = placementPass()
        let listed = onPhone.filter { home ? !pass.leavesOutOfHomePlaylists($0) : !pass.leavesOutOfPlaylists($0) }
        guard aurralSetUp, pass.placement != .inDiscover else { return listed }
        let moved = await offlineFlows().filter { flow in
            let item = pass.item(flow, knownDiscover: true)
            return home ? pass.placement.listsOnHomePlaylists(item) : pass.placement.listsInPlaylistsAll(item)
        }
        var seen = Set<String>()
        return (listed + moved).filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Offline Discover (Home's Your flows, Library › Discover, the car's Discover): O2's flows on the phone, without the
    /// user's own Aurral playlists while the choice is In Playlists.
    func offlineDiscoverFlows() async -> [Playlist] {
        let flows = await offlineFlows()
        guard aurralPlaylistPlacement == .inPlaylists else { return flows }
        let own = ownAurralPlaylistIds
        return flows.filter { !own.contains($0.id) }
    }

    // MARK: - Round 29 B → C (D362)

    /// The old copies of flows Discover hides, for the picker's footer. Round 29 B produces `discoverLeftoverCount`.
    var placementOldCopiesCount: Int { discoverLeftoverCount }   // Round 29 B (D362)
}

/// Round 29 C fix round 1 (design M5, review M2; D366): one list pass's view of where Aurral's playlists go, read once by
/// `AppModel.placementPass()`. Every check is a set lookup.
struct AurralPlacementPass {
    let placement: AurralPlaylistPlacement
    /// Discover's playlists (D185), another user's (D189), the user's own Aurral playlists, the hidden ones (D273).
    let discoverIds: Set<String>
    let othersIds: Set<String>
    let ownIds: Set<String>
    let hiddenIds: Set<String>
    /// Settings › Aurral › Show everyone's flows (D190).
    let showsEveryone: Bool
    // Round 29 E2 fix round 1 (task review I2, D385)
    /// In Aurral only, the signed-in Aurral username: a playlist Discover hasn't read yet (or isn't Discover's) is
    /// another user's unless Aurral names exactly this user as its owner, and a flow (`flow:`) is a flow, so neither
    /// enters Playlists before the first read.
    var aurralOnlyUser: String? = nil
    // Round 29 E2 end

    /// What `playlist` is, for placing it; nil when it isn't one of Discover's (an ordinary playlist). `knownDiscover`:
    /// it is one (a flow on the phone, from the saved Discover rows).
    func item(_ playlist: Playlist) -> AurralPlaylistPlacement.Item? {
        if discoverIds.contains(playlist.id) { return item(playlist, knownDiscover: true) }
        // Round 29 E2 fix round 1 (I2): Aurral only, by Aurral's exact owner and the id's kind.
        if let user = aurralOnlyUser {
            guard let owner = playlist.owner, owner.caseInsensitiveCompare(user) == .orderedSame else { return .others }
            if playlist.id.hasPrefix("flow:") { return .flow }
        }
        // Round 29 E2 end
        return nil
    }

    func item(_ playlist: Playlist, knownDiscover: Bool) -> AurralPlaylistPlacement.Item {
        if othersIds.contains(playlist.id) { return .others }
        return ownIds.contains(playlist.id) ? .ownPlaylist : .flow
    }

    /// Whether Discover (Home's Your flows, Library › Discover, the car's Discover) lists one of its playlists: not
    /// hidden (D273), another user's only with everyone's on (D189, D190), and the user's own Aurral playlist unless the
    /// choice is In Playlists (D366).
    func isShownInDiscover(_ playlist: Playlist) -> Bool {
        !hiddenIds.contains(playlist.id) && (showsEveryone || !othersIds.contains(playlist.id))
            && placement.listsInDiscover(ownIds.contains(playlist.id) ? .ownPlaylist : .flow)
    }

    /// D188, D366: whether Library › Playlists (All) and the car's Playlists leave `playlist` out: one of Discover's,
    /// unless the choice lists it there too. Another user's always (D189).
    func leavesOutOfPlaylists(_ playlist: Playlist) -> Bool {
        item(playlist).map { !placement.listsInPlaylistsAll($0) } ?? false
    }

    /// D366: whether Library › Playlists (Yours) leaves `playlist` out: one of Discover's, unless it is the user's own
    /// Aurral playlist and the choice is In Playlists or In Discover and Playlists.
    func leavesOutOfYours(_ playlist: Playlist) -> Bool {
        item(playlist).map { !placement.listsInYours($0) } ?? false
    }

    /// D366: whether Home's Playlists shelf leaves `playlist` out (as Yours).
    func leavesOutOfHomePlaylists(_ playlist: Playlist) -> Bool {
        item(playlist).map { !placement.listsOnHomePlaylists($0) } ?? false
    }

    /// D366: the user's own Aurral playlist Yours lists whoever Navidrome names as its owner (Aurral's imports belong to
    /// Navidrome's first admin; it is the user's by Aurral's item, D189).
    func isYours(_ playlist: Playlist) -> Bool {
        item(playlist).map(placement.listsInYours) ?? false
    }
}
