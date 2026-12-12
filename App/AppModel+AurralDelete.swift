import AurralKit
import Foundation
import MagpieCore
import NavidromeKit

/// Round 24 C: what a Discover page's Delete removes in Aurral: one of the user's flows or Aurral playlists.
enum AurralItemKind: Sendable, Equatable { case flow, playlist }

/// Round 24 C (D212): the user's own flow or Aurral playlist a Discover page may delete.
struct AurralItemToDelete: Sendable, Equatable {
    /// Aurral's id for it (the flow's or the shared playlist's).
    var id: String
    var name: String
    var kind: AurralItemKind
    /// Round 29 A (owner, 2026-11-23, D358): a playlist's delete keeps its songs in the library (Aurral 3).
    var songsStayInLibrary = false
}

/// Round 24 C (D212): a delete Aurral queued: what was asked, the Discover playlists that are its, and when.
struct AurralRemoval: Sendable, Equatable {
    var item: AurralItemToDelete
    var playlistIds: Set<String>
    var startedAt: Date
}

/// Round 24 C (D212): where a delete is: Aurral hasn't run it yet; still hasn't after `aurralRemovalLimit` (the record
/// then goes); done. Fix round 1: `alreadyGone`, Aurral's 404, which 2.13 answers alike for "gone" and "not yours" (B-L1:
/// never claimed as Magpie's delete); `unheard`, the answer was lost, so Magpie checks as for a queued delete (I1).
enum AurralRemovalState: Sendable, Equatable { case removing, stillRemoving, deleted, alreadyGone, unheard }

/// Round 24 C fix round 1 (I6): the page's link changed between the confirmation and the send: nothing is sent.
enum AurralDeleteRefusal: Error, Equatable { case changed }

/// Round 24 C (owner, 2026-11-08: "Delete Aurral playlists and flows", item 5; D212; ruling Q4).
///
/// - Offered in a Discover page's More menu, on the user's **own** flow ("Delete flow") or Aurral playlist ("Delete
///   playlist") only: never another user's, even for an Aurral admin (Aurral would let an admin, but D190 keeps everyone
///   else's read only), never a playlist kept without a known flow. Hidden without `AurralCapabilities.canManage`
///   (2.13's routes and the user's accessFlow) and offline.
/// - After the confirmation, B's `deleteFlow` / `deleteSharedPlaylist` (D207, D208): sent once, never again by itself.
///   Marked as removing before it is sent, so a second tap can't send it twice.
/// - Fix round 1 (I6): what is sent is what was confirmed; if the page's link changed meanwhile, nothing is sent.
/// - Fix round 1 (M8, ruling): never on an item with no owner (from before Aurral had users), even for an admin.
/// - Aurral queues the delete: "Aurral is removing it…" until a status read no longer lists it. After
///   `aurralRemovalLimit` still listed: "Aurral is still removing it.", the record goes and Delete is offered again. A
///   404 is "It's no longer in Aurral." (B-L1). A lost answer (no HTTP answer at all) keeps the record: "Magpie couldn't
///   hear back from Aurral. It will check whether it's gone." and the same checks run (I1); only an answer Aurral gave
///   (403, 409, 500…) clears it: "Aurral couldn't delete it. Nothing was changed."
/// - Then Discover's saved ids for its playlists are forgotten (Workstream A's per-item map hasn't landed: the
///   per-account sets in `AppModel+Discover`, `+DiscoverEveryone`). Aurral removes its own Navidrome copy; Magpie never
///   deletes or changes a Navidrome playlist. One still listed is kept as Discover's, with no flow (so no Refresh Flow,
///   Search again or Delete), and stays out of Playlists: when in doubt, leave out; the next read settles it (D75).
extension AppModel {
    /// How long a queued delete shows "Aurral is removing it…" before "Aurral is still removing it.".
    nonisolated static let aurralRemovalLimit: TimeInterval = 120

    /// The user may manage their own Aurral items here: this Aurral has the routes, the user accessFlow, and Magpie is
    /// online.
    var aurralMayManage: Bool {
        !isOffline && aurralCapabilities.canManage(as: discover.bootstrap?.user)
    }

    /// The user's own flow or Aurral playlist with Aurral's id `id`, as last read (nil: another user's, or unknown).
    func ownAurralItem(id: String) -> (item: AurralFlow, kind: AurralItemKind)? {
        guard !id.isEmpty, let user = discover.bootstrap?.user, let status = discover.status else { return nil }
        if let flow = status.flows.first(where: { $0.id == id }), flow.belongs(to: user) { return (flow, .flow) }
        if let playlist = status.sharedPlaylists.first(where: { $0.id == id }), playlist.belongs(to: user) {
            return (playlist, .playlist)
        }
        return nil
    }

    /// What a Discover page's Delete would remove, or nil when it isn't offered (D212).
    func deletableAurralItem(playlistId: String) -> AurralItemToDelete? {
        guard let flow = discover.playlists.first(where: { $0.playlist.id == playlistId })?.flow.nonEmpty else { return nil }
        return deletableAurralItem(itemId: flow.id)
    }

    /// Round 37 A (D574): the same rule by Aurral's id (an item row of its own, D271, has no playlist): the user's own
    /// item as Aurral last listed it, never another user's or an ownerless one, not while its delete is under way.
    func deletableAurralItem(itemId: String) -> AurralItemToDelete? {
        guard aurralMayManage, discover.removing[itemId] == nil, let own = ownAurralItem(id: itemId),
              own.item.ownerUserId != nil || own.item.ownerUsername != nil else { return nil }   // M8: never ownerless
        return AurralItemToDelete(id: own.item.id, name: own.item.name, kind: own.kind,
                                  songsStayInLibrary: own.kind == .playlist && aurralPlaylistDeleteKeepsSongs)   // D358
    }

    /// The delete under way for a Discover playlist, if any.
    func aurralRemoval(playlistId: String) -> AurralRemoval? {
        discover.removing.values.first { $0.playlistIds.contains(playlistId) }
    }

    /// Delete flow / Delete playlist, after the owner confirmed `confirmed`: sent once. `.removing` while Aurral's queued
    /// delete hasn't run; `.alreadyGone` when Aurral answers 404; `.unheard` when no answer came back (it may have gone
    /// through: the record stays and is checked). Throws (nothing marked, nothing changed) when Aurral answered with a
    /// refusal; `notPermitted` when it isn't offered; `AurralDeleteRefusal.changed` when the page now names another item.
    func deleteAurralItem(playlistId: String, confirmed: AurralItemToDelete) async throws -> AurralRemovalState {
        try await deleteAurralItem(confirmed: confirmed) { $0.deletableAurralItem(playlistId: playlistId) }
    }

    /// Round 37 A (D574): Delete from a row's swipe (or its menu): the page's delete, by the row's link.
    func deleteAurralItem(itemId: String, confirmed: AurralItemToDelete) async throws -> AurralRemovalState {
        try await deleteAurralItem(confirmed: confirmed) { $0.deletableAurralItem(itemId: itemId) }
    }

    /// The one delete (D212): `offered` says what the link offers now, read before and after the session's contract.
    private func deleteAurralItem(confirmed: AurralItemToDelete,
                                  offered: (AppModel) -> AurralItemToDelete?) async throws -> AurralRemovalState {
        guard !isOffline else { throw Self.forcedOfflineError }
        guard let item = offered(self), let client = aurralClient else {
            throw AurralError.notPermitted
        }
        // Round 29 A fix round 1 (security L2): exactly what was confirmed, its words included.
        guard item == confirmed else { throw AurralDeleteRefusal.changed }
        // Fix round 2 (m1): the session must spell for the Aurral whose words were confirmed.
        guard await client.contract == aurralContract, offered(self) == confirmed else {
            throw AurralDeleteRefusal.changed
        }
        let ids = Set(discover.playlists.filter { $0.flow.id == item.id }.map(\.playlist.id))
        discover.removing[item.id] = AurralRemoval(item: item, playlistIds: ids, startedAt: discover.now())   // before sending
        let result: AurralDeleteResult
        do {
            result = item.kind == .flow ? try await client.deleteFlow(item.id) : try await client.deleteSharedPlaylist(item.id)
        } catch {
            guard Self.isDefiniteRefusal(error) else {
                removalStarted(ids)   // Round 37 A (D575)
                return .unheard   // no answer, or one that doesn't say no: it may have gone through, so it is checked
            }
            discover.removing[item.id] = nil   // Aurral said no (or nothing was sent): nothing changed
            discover.rowsRevision += 1   // R37A fix round 1 (M3): every list shows it again at once
            homeFeedSlot?.sectionsChanged([.discover, .playlists])
            noteAurralError(error)
            await noteAurralChanged(error)   // round 29 A fix round 2 (m1): read the bootstrap again
            throw error
        }
        guard result != .alreadyGone else {
            await forgetRemovedAurralItem(item.id)
            return .alreadyGone
        }
        removalStarted(ids)   // Round 37 A (D575)
        return .removing
    }

    /// Round 37 A (owner, 2026-12-13, D575): a delete Aurral took (or may have): its playlists leave every list at once
    /// (`hiddenDiscoverPlaylistIds` holds them while it is under way; Quick access doesn't show them), and Library ›
    /// Discover and Home list again. Fix round 1 (M2): Quick access and the flow plays forget them only once the delete
    /// has completed (`forgetRemovedAurralItem`). A delete that comes back "still removing" lists them again.
    private func removalStarted(_ playlistIds: Set<String>) {
        discover.rowsRevision += 1
        homeFeedSlot?.sectionsChanged([.discover, .playlists])
    }

    /// Round 37 A (D575): each Discover read settles the deletes under way that nobody is following (a list left): one
    /// the status no longer lists is done (forgotten, as `checkAurralRemoval`); one past `aurralRemovalLimit` lists again.
    func settleAurralRemovals(after status: AurralStatus) async {
        let listed = Set((status.flows + status.sharedPlaylists + status.othersPlaylists).map(\.id))
        for removal in discover.removing.values {
            // Fix round 1 (I3): one its follower looked at lately is left to it (its "Deleted" still comes).
            if let at = discover.removalCheckedAt[removal.item.id],
               discover.now().timeIntervalSince(at) < Self.aurralRemovalFollowWindow { continue }
            if !listed.contains(removal.item.id) {
                await forgetRemovedAurralItem(removal.item.id)
            } else if discover.now().timeIntervalSince(removal.startedAt) > Self.aurralRemovalLimit,
                      discover.removing[removal.item.id] == removal {
                discover.removing[removal.item.id] = nil
                discover.rowsRevision += 1
            }
        }
    }

    /// Follow-up m1: an answer that certainly changed nothing: refused before sending, a 401/403/429 or another 4xx.
    /// A 5xx (a gateway's 504 may follow a delete Aurral queued), an answer that didn't read, or no answer at all may
    /// have gone through: checked, never "Nothing was changed".
    nonisolated static func isDefiniteRefusal(_ error: Error) -> Bool {
        switch error as? AurralError {
        case .forbidden?, .unauthorized?, .notPermitted?, .badLogin?, .signInNeeded?, .rateLimited?: true
        case .aurralChanged?: true   // round 29 A fix round 2 (R2): Aurral answered 404 and nothing was deleted
        case .http(let status)?: (400...499).contains(status)
        default: false
        }
    }

    /// One look at whether Aurral has run the delete (a fresh status read): `.deleted` (and forgotten here) once the
    /// status no longer lists it. A read that fails changes nothing. Nil: no delete under way for this playlist.
    func checkAurralRemoval(playlistId: String) async -> AurralRemovalState? {
        guard let removal = aurralRemoval(playlistId: playlistId) else { return nil }
        return await checkAurralRemoval(removal)
    }

    /// Round 37 A (D575): the same look, by Aurral's id (a swiped row's delete, followed from Library › Discover).
    func checkAurralRemoval(itemId: String) async -> AurralRemovalState? {
        guard let removal = discover.removing[itemId] else { return nil }
        return await checkAurralRemoval(removal)
    }

    /// R37A fix round 1 (I3): a follower (checking every 5 s) counts as following for this long after its last look.
    nonisolated static let aurralRemovalFollowWindow: TimeInterval = 15

    private func checkAurralRemoval(_ removal: AurralRemoval) async -> AurralRemovalState? {
        discover.removalCheckedAt[removal.item.id] = discover.now()   // fix round 1 (I3): followed
        if !isOffline, let client = aurralClient {
            do {
                let status = try await client.status()
                noteStatus(status)
                let listed = (status.flows + status.sharedPlaylists + status.othersPlaylists).contains { $0.id == removal.item.id }
                if !listed, discover.removing[removal.item.id] == removal {
                    await forgetRemovedAurralItem(removal.item.id)
                    return .deleted
                }
            } catch {
                noteAurralError(error)
            }
        }
        guard discover.now().timeIntervalSince(removal.startedAt) > Self.aurralRemovalLimit else { return .removing }
        if discover.removing[removal.item.id] == removal {
            discover.removing[removal.item.id] = nil   // Delete again
            discover.rowsRevision += 1   // Round 37 A (D575): back in the lists it left
            homeFeedSlot?.sectionsChanged([.discover, .playlists])
        }
        return .stillRemoving
    }

    /// Aurral has removed it: Discover's saved ids for its playlists go, as do this session's Search again and Refresh
    /// Flow records for it. A playlist Navidrome still lists (or that couldn't be checked) stays Discover's, with no flow.
    private func forgetRemovedAurralItem(_ itemId: String) async {
        guard let removal = discover.removing[itemId] else { return }
        let listed = (try? await request { try await $0.playlists() }).map { Set($0.map(\.id)) }
        let lingering = listed.map { removal.playlistIds.intersection($0) } ?? removal.playlistIds
        let gone = removal.playlistIds.subtracting(lingering)
        discover.playlists = discover.playlists.compactMap { entry in
            guard removal.playlistIds.contains(entry.playlist.id) else { return entry }
            if gone.contains(entry.playlist.id) { return nil }
            return DiscoverPlaylist(flow: AurralFlow(id: "", name: entry.playlist.name), playlist: entry.playlist)
        }
        // Round 37 A (D570, D575): one Navidrome still lists is gone from Aurral: hidden everywhere (out of Playlists
        // too), saved; and none of them stays in Quick access or the flow plays.
        if !lingering.isEmpty {
            discover.hiddenPlaylistIds.formUnion(lingering)
            if let scope = navidromeScope {
                appDefaults.set(discover.hiddenPlaylistIds.sorted(), forKey: Self.discoverHiddenPlaylistsKey(scope))
            }
        }
        forgetPlays(removal.playlistIds)
        if let scope = navidromeScope {
            for key in [Self.discoverPlaylistsKey(scope), Self.ownPlaylistsKey(scope), Self.othersPlaylistsKeyPrefix + scope] {
                if let saved = appDefaults.stringArray(forKey: key) {
                    appDefaults.set(saved.filter { !gone.contains($0) }, forKey: key)
                }
            }
        }
        forgetDiscoverClaim(itemId: itemId)   // R24A (D204): its saved claim goes too
        discover.othersPlaylistIds.subtract(gone)
        for id in removal.playlistIds { discover.searchAgain[id] = nil }
        discover.refreshing[itemId] = nil
        discover.removing[itemId] = nil
        discover.removalCheckedAt[itemId] = nil
        libraryEdits.playlistsRevision += 1   // Library › Discover and Playlists read again
        homeFeedSlot?.sectionsChanged([.discover, .playlists])
    }
}

/// The words for D212, the plan's exactly (§6 C).
enum AurralDeleteCopy {
    static func menuItem(_ kind: AurralItemKind) -> String { kind == .flow ? "Delete flow" : "Delete playlist" }
    static func title(_ name: String) -> String { "Delete \u{201C}\(name)\u{201D}?" }
    static func message(_ kind: AurralItemKind) -> String {
        switch kind {
        case .flow: "Aurral stops making it and removes its songs from your Aurral library unless another playlist uses them. This can\u{2019}t be undone."
        case .playlist: "Aurral removes this playlist and the songs only it was keeping. This can\u{2019}t be undone."
        }
    }
    /// Round 29 A (owner, 2026-11-23, D358): Aurral 3.0.1's static playlist delete (`deleteStaticPlaylist`) releases
    /// the playlist's library songs without deleting their files, so on Aurral 3 the chart flow's Remove and Delete
    /// playlist say the songs stay (plan §8's words).
    static let songsStay = "The playlist goes. Songs stay in your library."
    /// Round 29 A fix round 2 (R2): the delete met an Aurral that changed under Magpie; nothing was deleted.
    static let aurralChanged = "Aurral has changed since Magpie last looked. Nothing was deleted. Try again."
    /// The confirmation's message for `item` (Aurral 3's playlist: `songsStay`).
    static func message(_ item: AurralItemToDelete) -> String {
        item.songsStayInLibrary ? songsStay : message(item.kind)
    }
    // The confirmation button's word, never a request's verb (check-writes.sh allows this exact line only).
    static let confirm = "Delete"
    static let keep = "Keep it"
    static func deleted(_ name: String) -> String { "Deleted \u{201C}\(name)\u{201D}." }
    static let failed = "Aurral couldn\u{2019}t delete it. Nothing was changed."
    /// Round 37 A (D576): a delete's words from a list's swipe go out as the app's notice, each with its symbol.
    static let failedSymbol = "exclamationmark.triangle"
    static let doneSymbol = "trash"
    static let removing = "Aurral is removing it\u{2026}"
    /// Plan §3 d: a delete Aurral queued but hasn't run.
    static let stillRemoving = "Aurral is still removing it."
    /// Fix round 1 (I1): the answer was lost.
    static let unheard = "Magpie couldn\u{2019}t hear back from Aurral. It will check whether it\u{2019}s gone."
    /// Fix round 1 (B-L1): Aurral's 404, "gone" or "not yours".
    static let alreadyGone = "It\u{2019}s no longer in Aurral."
    /// Fix round 1 (I6).
    static let changed = "This page changed before it was deleted. Nothing was deleted."

    /// What a delete that threw says.
    static func message(for error: Error) -> String {
        if (error as? AurralDeleteRefusal) == .changed { return changed }
        return (error as? AurralError) == .aurralChanged ? aurralChanged : failed   // round 29 A fix round 2 (R2)
    }
}
