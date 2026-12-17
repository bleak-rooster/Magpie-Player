import AurralKit
import Foundation
import MagpieCore
import NavidromeKit

/// Round 29 E2: one read of Aurral's own list in Aurral only (D384): Discover's playlists, which of them are another
/// user's, and those users' names for the caption (D205).
struct AurralOnlyDiscoverRead: Equatable {
    var playlists: [DiscoverPlaylist] = []
    var others: Set<String> = []
    var owners: [String: String] = [:]
    /// Fix round 1 (I2): the user's own hand-made static playlists this read classified (editable, D385).
    var ownPlaylists: Set<String> = []
}

/// Round 29 E2 (owner, 2026-11-23, item 1 "do everything through Aurral", item 3 "I want to only see it once based on
/// whoever the flow/playlist belongs to"; plan §2.2, §3 h, i; D384, D385).
///
/// In Aurral only, Discover is Aurral's own `getPlaylists` list through the library session (`/rest`): its flows
/// (`flow:<id>`) and static playlists (`shared:<id>`), each with its owner's Aurral username. So:
/// - one row per item, by its Aurral id: no Navidrome playlist is read, nothing is matched by name, songs or file path,
///   and no library copy is swapped in (D59: Aurral already resolves an item's songs to library songs);
/// - whose it is is Aurral's `owner` against the signed-in Aurral username (D189, D190; D205's caption);
/// - Refresh Flow, Search again, Delete and Download songs keep their JSON routes by the item's Aurral id (the status
///   item the row carries); another user's item carries none (D184: read-only);
/// - the user's own hand-made static playlist (its status item has no `importSource`, no `sourceFlowId`, and a
///   `sourceName` other than "Charts"; or the status doesn't list it yet: made since, by Magpie's New playlist) is not
///   Discover's at all: it is one of the user's playlists, listed and edited in Playlists (D385, amends D183 here). The
///   user's imports follow Settings › Aurral › Aurral playlists (C's D366); another user's never enter Playlists.
/// - B's non-admin hint never shows here (`aurralOnlyCanBeChosenNow` is false in Aurral only).
extension AppModel {
    /// The Aurral-only read, from `performDiscoverRead`'s early branch (one read at a time, as there).
    func performAurralOnlyDiscoverRead(client: AurralClient, scope: String, force: Bool) async {
        if !force, let at = discover.statusReadAt, discover.now().timeIntervalSince(at) < 30, !discover.playlists.isEmpty { return }
        let account = discover.connection?.account
        let status: AurralStatus
        do { status = try await client.status() } catch {
            if case AurralError.notPermitted? = error as? AurralError { discover.flowsNotPermitted = true }
            noteAurralError(error)
            return
        }
        discover.flowsNotPermitted = false
        guard let all = try? await request({ try await $0.playlists() }) else { return }
        let jobs = (try? await client.jobs()) ?? nil
        guard isAurralOnly, navidromeScope == scope, discover.connection?.account == account else { return }
        noteStatus(status)
        autoDownloadNewFlows(status)   // D186: a new flow's songs start by themselves, as with Navidrome
        afterLiveChartStatusRead(status)   // Round 40 A2 (D589, D592): live charts kept up, old ones made live
        let mine = status.flows + status.sharedPlaylists
        let ids = Set(mine.map(\.id))
        if let jobs { discover.jobs = jobs.filter { $0.flowId.map(ids.contains) ?? false } }
        let before = discoverPlaylistIds
        let read = Self.aurralOnlyDiscover(all, status: status, username: discover.connection?.username ?? "")
        discover.itemRows = []   // every item is a row of its own (B's item rows are for Navidrome's copies)
        discover.hiddenPlaylistIds = []
        discover.hiddenRead = true
        discover.playlistOwners = read.owners
        noteOthersPlaylists(read.others, scope: scope)
        saveAurralOnlyOwnPlaylists(read.ownPlaylists, scope: scope)   // fix round 1 (I2): classified, for edits
        discover.playlists = read.playlists
        appDefaults.set(read.playlists.map(\.playlist.id), forKey: Self.discoverPlaylistsKey(scope))
        let idsChanged = Set(read.playlists.map(\.playlist.id)) != before
        if idsChanged {
            libraryEdits.playlistsRevision += 1   // Playlists read again
            homeFeedSlot?.sectionsChanged([.discover, .playlists])
        }
        saveDiscoverRows(announced: idsChanged)   // D283: saved for the next launch and offline (O2)
    }

    /// D384, D385: Discover's playlists from Aurral's list. `all` is `getPlaylists` as Aurral answered it (flows first,
    /// then static playlists); `status` gives each of the user's items its JSON id and kind; `username` is the
    /// signed-in Aurral user (Aurral lower-cases it; compared case-insensitively).
    nonisolated static func aurralOnlyDiscover(_ all: [Playlist], status: AurralStatus, username: String) -> AurralOnlyDiscoverRead {
        let mine = status.flows + status.sharedPlaylists
        let everyone = mine + status.othersPlaylists
        var read = AurralOnlyDiscoverRead()
        var seen = Set<String>()
        for playlist in all where seen.insert(playlist.id).inserted {
            guard let item = AurralOnlyItem(subsonicId: playlist.id) else { continue }   // not one of Aurral's kinds
            let owner = playlist.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isMine = !owner.isEmpty && !username.isEmpty && owner.caseInsensitiveCompare(username) == .orderedSame
            let statusItem = everyone.first { $0.id == item.id }
            if isMine {
                if item.kind == .playlist, Self.isHandMadeAurralPlaylist(statusItem) {   // D385: the user's own
                    read.ownPlaylists.insert(playlist.id)
                    continue
                }
                let flow = mine.first { $0.id == item.id }
                    ?? AurralFlow(id: item.id, name: playlist.name, ownerUsername: owner)
                read.playlists.append(DiscoverPlaylist(flow: flow, playlist: playlist))
            } else {
                // D184, D189: another user's (or one with no owner): read-only, no Aurral id to act on, listed only
                // under everyone's, never in Playlists.
                read.playlists.append(DiscoverPlaylist(flow: AurralFlow(id: "", name: playlist.name,
                                                                        ownerUserId: statusItem?.ownerUserId,
                                                                        ownerUsername: owner.isEmpty ? nil : owner),
                                                       playlist: playlist))
                read.others.insert(playlist.id)
                if !owner.isEmpty { read.owners[playlist.id] = owner }
            }
        }
        return read
    }

    /// D385: a static playlist the user made by hand (in Magpie or Aurral), not an import, a flow's copy or a chart:
    /// no `importSource`, no `sourceFlowId`, a `sourceName` other than "Charts". One the status doesn't list (made after
    /// the status was read) counts as hand-made: Aurral's imports and charts are listed when they are made.
    nonisolated static func isHandMadeAurralPlaylist(_ item: AurralFlow?) -> Bool {
        guard let item else { return true }
        return item.importProvider == nil && item.sourceFlowId == nil && item.sourceName != AurralClient.chartFlowSourceName
    }
}

/// Round 29 E2 (plan §2.2): an Aurral library playlist id, `<kind>:<percent-encoded key>`; only flows and static
/// playlists are Discover's.
struct AurralOnlyItem: Equatable {
    enum Kind: Equatable { case flow, playlist }
    var kind: Kind
    /// The item's id as Aurral's JSON API names it (the key, percent-decoded).
    var id: String

    init?(subsonicId: String) {
        let kind: Kind, key: Substring
        if subsonicId.hasPrefix("flow:") { kind = .flow; key = subsonicId.dropFirst(5) }
        else if subsonicId.hasPrefix("shared:") { kind = .playlist; key = subsonicId.dropFirst(7) }
        else { return nil }
        let decoded = String(key).removingPercentEncoding ?? String(key)
        guard !decoded.isEmpty else { return nil }
        self.kind = kind
        self.id = decoded
    }
}
