import AurralKit
import Foundation
import MagpieCore
import NavidromeKit

/// Round 37 A (owner, 2026-12-13): "Old and deleted aurral playlists/flows are still visible and can be clicked. It
/// should match aurral for that user and not persist old playlists/flows", and "In the home screen, even deleted
/// playlists are visible but show an error when clicked. Make sure these are updated and shown only if they exist"
/// (D570–D573).
///
/// Root causes (reproduced in `R37AStaleAurralTests`):
/// 1. D75's orphan rule (`keptDiscoverPlaylists`): a known Discover playlist no Aurral item is named as now stayed
///    Discover's while the server listed it, with the flow it had **even when Aurral no longer listed that flow**
///    (`flows.first { $0.id == old.id } ?? old`), so a flow deleted in Aurral whose Navidrome playlist lingered (Aurral 3
///    leaves its imported copy; 2.13 may be slow to remove it) stayed a row in Library › Discover, Home's Your flows and
///    the car, opened, and even offered Refresh Flow. A status listing nothing changed nothing at all.
/// 2. Quick access's history (`QuickAccessStore`) and the flow plays were never checked against the server, and Home
///    never heard of a playlist change (`playlistsChanged` bumped only Library's revision), so a playlist deleted here or
///    elsewhere stayed on Home and its page said "Something went wrong" (Navidrome's error 70).
///
/// Now:
/// - With a status for a known user (`AurralStatus.userKnown`), a kept playlist whose item Aurral no longer lists is
///   **gone**: kept out of Playlists while the server lists it (when in doubt, leave out), but hidden from every list
///   (D273's hidden set, saved, so the saved rows never bring it back), with no flow (no Refresh Flow, no Delete). A
///   flow renamed before its playlist keeps it (the flow is still listed). Unknown user: nothing changes (Z1).
/// - Each Discover read and each Home read of the playlists drops from Quick access and the flow plays every playlist
///   the server no longer lists or Discover hides. A read that failed changes nothing and shows nothing as current.
/// - A page that hears "not found" says the playlist is gone (`PlaylistGoneCopy`), never a raw error, and drops it
///   from Quick access, the flow plays and the lists, once.
extension AppModel {
    /// D570: the kept playlists no item this read named whose item Aurral no longer lists (the user's or anyone's), when
    /// the status is the known user's whole answer. Their flow is cleared in `matched`.
    func goneDiscoverPlaylists(_ matched: inout [DiscoverPlaylist], candidates: [DiscoverPlaylist],
                               status: AurralStatus) -> Set<String> {
        guard status.userKnown else { return [] }
        let gone = Self.goneOrphans(matched, named: Set(candidates.map(\.playlist.id)),
                                    listed: Set((status.flows + status.sharedPlaylists + status.othersPlaylists).map(\.id)))
        matched = matched.map { entry in
            gone.contains(entry.playlist.id) ? DiscoverPlaylist(flow: AurralFlow(id: "", name: entry.playlist.name),
                                                                playlist: entry.playlist) : entry
        }
        return gone
    }

    /// D570: of `matched`, those named as no item this read whose flow isn't one Aurral lists (a deleted flow's id, or
    /// none at all). A candidate (named as a listed item) is never gone.
    nonisolated static func goneOrphans(_ matched: [DiscoverPlaylist], named: Set<String>, listed: Set<String>) -> Set<String> {
        Set(matched.filter { !named.contains($0.playlist.id) && !listed.contains($0.flow.id) }.map(\.playlist.id))
    }

    /// D571: Quick access and the flow plays without the playlists the server no longer lists (`listed`, one read's
    /// whole list) or Discover hides (`hidden`). Albums are left alone.
    func forgetGonePlays(listed: Set<String>, hidden allHidden: Set<String>) {
        let hidden = allHidden.subtracting(removingDiscoverPlaylistIds)   // fix round 1 (M2): not before a delete completes
        let gone = Set(homeFeed.recentPlays.filter { $0.kind == .playlist && (!listed.contains($0.itemId) || hidden.contains($0.itemId)) }
            .map(\.itemId))
            .union(flowPlays.keys.filter { !listed.contains($0) || hidden.contains($0) })
        forgetPlays(gone)
    }

    /// D571: Home's read of the server's playlists (its Playlists shelf, or the quick grid's check). Not in Aurral only,
    /// whose flows Aurral lists apart from the playlists (D384): there a page's "not found" drops a tile (D573).
    func forgetGoneHomePlays(_ all: [Playlist]) {
        guard !isAurralOnly else { return }
        forgetGonePlays(listed: Set(all.map(\.id)), hidden: hiddenDiscoverPlaylistIds)
    }

    /// D571, D573: `ids` leave Quick access and the flow plays (saved).
    func forgetPlays(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        homeFeed.forgetPlaylists(ids)
        forgetFlowPlays(ids)
    }

    /// D572: a playlist changed here (made, renamed, deleted, a song in or out): Home's Playlists and Your flows read
    /// again too, not only Library's lists.
    func playlistsChangedOnHome() {
        homeFeedSlot?.sectionsChanged([.playlists, .discover])
    }

    /// D573: the music server said `playlistId` isn't there (deleted elsewhere, or just now). It leaves Quick access, the
    /// flow plays and (Library's lists and Home reading again) every list, once; Discover reads again behind it. Only on
    /// the server's own "not found" (`NavidromeError.isGone`): a failure that isn't one drops nothing.
    func notePlaylistGone(_ playlistId: String) {
        guard libraryEdits.gonePlaylistIds.insert(playlistId).inserted else { return }   // once: a page reloading never loops
        forgetPlays([playlistId])
        libraryEdits.playlistsRevision += 1
        playlistsChangedOnHome()
        if aurralSetUp { Task { [weak self] in await self?.refreshDiscover(force: true) } }
    }
}

/// D573: what a page says for a playlist the music server says isn't there.
enum PlaylistGoneCopy {
    static let title = "Not there any more"
    static let message = "This playlist isn\u{2019}t there any more. It may have been deleted."
    static let symbol = "questionmark.folder"
}
