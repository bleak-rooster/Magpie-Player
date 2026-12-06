import Foundation
import MagpieCore
import Playback

/// Round 30 C (owner, 2026-11-30, item 6: "When you open up the Downloads section, there should be a toggle in the
/// "Albums" section to show only albums that have all of the songs downloaded"): Downloads › Albums' "Only complete
/// albums", off by default, remembered on this phone; the car's Downloads albums follow the same switch (D412).
///
/// Complete: the album's downloaded songs number at least its known count (its page's record, else the count saved with
/// its songs when downloaded as an album); count unknown: downloaded as an album with none of its songs only cached
/// (`DownloadIndex.listMark`'s rule). Cached songs never count.
extension AppModel {
    static let completeAlbumsOnlyKey = "magpie.downloads.completeAlbumsOnly"

    /// The switch, on this phone (not synced, not per account).
    var downloadsCompleteAlbumsOnly: Bool {
        get { appDefaults.bool(forKey: Self.completeAlbumsOnlyKey) }
        set { appDefaults.set(newValue, forKey: Self.completeAlbumsOnlyKey) }
    }

    /// The downloaded albums the switch shows: all of them, or only the complete ones.
    func downloadedAlbums(in catalog: OfflineCatalog, completeOnly: Bool) -> [Album] {
        let albums = catalog.albums()
        guard completeOnly else { return albums }
        let index = downloadIndex
        return albums.filter { index.isComplete(albumId: $0.id, knownCount: catalog.albumPage(id: $0.id)?.total) }
    }
}

/// Round 30 C (D412): the switch's words (plan §5.5, final).
enum DownloadsFilterCopy {
    static let completeOnly = "Only complete albums"
    static let completeOnlyHint = "Shows albums with every song on \(DeviceCopy.thisIPhone)"
    static let noneComplete = "No complete albums yet"
    static let noneCompleteDetail = "Albums show here once every song is on \(DeviceCopy.thisIPhone)."
}
