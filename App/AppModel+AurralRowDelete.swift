import AurralKit
import Foundation
import MagpieCore

/// Round 37 A (owner, 2026-12-13): "Aurral playlists/flows should be able to be deleted with the swipe options" (D574–
/// D576). Library › Discover's rows offer Delete flow / Delete playlist on a swipe and a long press, exactly where the
/// page's ⋯ menu offers it (D212's `deletableAurralItem`: the user's own, as Aurral last listed it, online, with Aurral's
/// manage routes and permission; never another user's, never an ownerless one), with D212's confirmation words and
/// D212's one send (`deleteFlow` / `deleteSharedPlaylist`, already on the allow-list: no new route or write shape).
/// A recipe flow's row keeps round 16's own Delete flow (`deleteRecipeFlow`, the same send). The TV never offers it.
extension AppModel {
    /// What a row's Delete would remove, or nil when it isn't offered: a playlist row by its item, an item row of its own
    /// (D271) by its Aurral id and only when it is the user's.
    func deletableAurralItem(row: DiscoverRow) -> AurralItemToDelete? {
        switch row.link {
        case .playlist(let playlist): deletableAurralItem(playlistId: playlist.id)
        case .item(let item, let mine): mine ? deletableAurralItem(itemId: item.id) : nil
        }
    }

    /// R37A fix round 1 (M10, ruled): Home's Your flows tile offers the page's Delete (`deletableAurralItem(playlistId:)`);
    /// no other shelf does.
    func homeTileDelete(_ item: HomeShelf.Item, in section: HomeSection) -> AurralItemToDelete? {
        guard section == .discover, case .playlist(let playlist) = item else { return nil }
        return deletableAurralItem(playlistId: playlist.id)
    }

    /// The row's Delete, after the confirmation: D212's delete, sent once; the row leaves every list at once (D575).
    func deleteAurralItem(row: DiscoverRow, confirmed: AurralItemToDelete) async throws -> AurralRemovalState {
        switch row.link {
        case .playlist(let playlist): try await deleteAurralItem(playlistId: playlist.id, confirmed: confirmed)
        case .item(let item, _): try await deleteAurralItem(itemId: item.id, confirmed: confirmed)
        }
    }
}
