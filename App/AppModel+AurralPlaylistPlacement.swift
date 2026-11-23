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

    /// What `playlist` is, for placing it; nil when it isn't one of Discover's (an ordinary playlist).
    func aurralPlacementItem(_ playlist: Playlist, own: Set<String>? = nil) -> AurralPlaylistPlacement.Item? {
        guard isDiscoverPlaylist(playlist) else { return nil }
        if isOthersDiscoverPlaylist(playlist) { return .others }
        return (own ?? ownAurralPlaylistIds).contains(playlist.id) ? .ownPlaylist : .flow
    }

    // MARK: - The lists

    /// Whether Discover lists `playlist` by the choice (Home's Your flows, Library › Discover, the car's Discover):
    /// everything but the user's own Aurral playlists with In Playlists. Hook from `isShownInDiscover`.
    func placementListsInDiscover(_ playlist: Playlist) -> Bool {
        aurralPlaylistPlacement != .inPlaylists || !isOwnAurralPlaylist(id: playlist.id)
    }

    /// D188, D366: whether Library › Playlists (All) and the car's Playlists leave `playlist` out: one of Discover's,
    /// unless the choice lists it there too. Another user's always (D189). Moved from `AppModel+AurralAutoDownload.swift`.
    func leavesOutOfPlaylists(_ playlist: Playlist) -> Bool {
        guard let item = aurralPlacementItem(playlist) else { return false }
        return !aurralPlaylistPlacement.listsInPlaylistsAll(item)
    }

    /// D366: whether Library › Playlists (Yours) leaves `playlist` out: one of Discover's, unless it is the user's own
    /// Aurral playlist and the choice is In Playlists.
    func leavesOutOfYours(_ playlist: Playlist) -> Bool {
        guard let item = aurralPlacementItem(playlist) else { return false }
        return !aurralPlaylistPlacement.listsInYours(item)
    }

    /// D366: whether Home's Playlists shelf leaves `playlist` out (as Yours).
    func leavesOutOfHomePlaylists(_ playlist: Playlist) -> Bool {
        guard let item = aurralPlacementItem(playlist) else { return false }
        return !aurralPlaylistPlacement.listsOnHomePlaylists(item)
    }

    /// D366: one of the user's own Aurral playlists Yours lists whoever Navidrome names as its owner (Aurral's imports
    /// belong to Navidrome's first admin; it is the user's by Aurral's item, D189).
    func isYoursByPlacement(_ playlist: Playlist) -> Bool {
        aurralPlacementItem(playlist).map(aurralPlaylistPlacement.listsInYours) ?? false
    }

    // MARK: - Offline (D367)

    /// Offline Playlists (Library › Playlists, Home's shelf with `home`, the car's): the playlists on the phone as
    /// Playlists lists them, and the flows on the phone (O2's saved Discover file) the choice moves there: the user's
    /// own Aurral playlists with In Playlists; with In both, the user's own flows too (Home's shelf: In Playlists only).
    func offlinePlaylistsShown(home: Bool = false) async -> [Playlist] {
        let onPhone = await offlineCatalog.playlists(includingRecorded: true)
        let placement = aurralPlaylistPlacement, own = ownAurralPlaylistIds
        let listed = onPhone.filter { playlist in
            guard let item = aurralPlacementItem(playlist, own: own) else { return true }
            return home ? placement.listsOnHomePlaylists(item) : placement.listsInPlaylistsAll(item)
        }
        guard aurralSetUp, placement != .inDiscover else { return listed }
        let others = othersDiscoverPlaylistIds
        let moved = await offlineFlows().filter { flow in
            let item: AurralPlaylistPlacement.Item = others.contains(flow.id) ? .others : own.contains(flow.id) ? .ownPlaylist : .flow
            return home ? placement.listsOnHomePlaylists(item) : placement.listsInPlaylistsAll(item)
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

    /// The old copies of flows Discover hides, for the picker's footer. Round 29 B produces `discoverLeftoverCount`;
    /// until it is merged this reads none (the line stays hidden).
    var placementOldCopiesCount: Int { 0 }
}
