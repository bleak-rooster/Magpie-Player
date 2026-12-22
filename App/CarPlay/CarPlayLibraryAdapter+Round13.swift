import Foundation
#if canImport(CarPlay)
import CarPlayUI
import MagpieCore

/// Round 29 E2 fix round 1 (task review I1, D388): Aurral only's songs for the car's Songs, in the car's title order, as
/// one index read read them: kept on the adapter for that account until the next index read, so a group or page opened
/// from the index reads nothing more. `capped`: the library holds more than the car reads.
struct AurralOnlyCarSongs {
    var scope: String?
    var songs: [Song]
    var capped: Bool
}

/// Round 13: the car's third tab (Settings › CarPlay) and Songs on its letter groups. Songs are read by offset from the
/// server's title order, as the phone's Library › Songs reads them (`/api/song?_sort=title`, the library chosen);
/// offline, from the phone's songs put in that order, with nothing asked of the server.
extension CarPlayLibraryAdapter {
    var carPlayTab: CarPlayTab { model.preferences.carPlay.tab(discoverSetUp: model.aurralSetUp) }

    func songIndex() async throws -> CPSongIndex {
        // Round 29 P (E2 m3, D388): read outside Aurral only (offline, or Navidrome's native index), the kept read goes.
        if model.isOffline || model.libraryOffersLetterIndex { aurralOnlySongs = nil }
        if model.isOffline { return CPSongIndex(sortedTitles: await offlineSongsByTitle().map(\.title)) }
        // Round 29 E2 (D386, D388): no native A–Z list in Aurral only: every song (capped), in title order on the phone.
        // Fix round 1 (I1): read once here and kept; a capped read says "Find more songs with Search." (Aurral gives no
        // count of the rest, so the car can't say "Showing N of M").
        if !model.libraryOffersLetterIndex {
            let read = try await readAurralOnlySongs()
            var index = CPSongIndex(sortedTitles: read.songs.map(\.title))
            index.note = read.capped ? AurralModeCopy.moreSongsInSearch : nil
            return index
        }
        let model = model
        // Round 45 LF (D710): the six boundary seeks share the list's names, read eight to a request.
        let names = model.letterNames(kind: "songs", total: nil)   // the list's length is read from the names
        let total = try await names.total()
        return try await CPSongIndex.read(total: total) { offset in try await names.name(at: offset) }
    }

    func songsByTitle(offset: Int, size: Int) async throws -> [Song] {
        guard size > 0 else { return [] }
        if model.isOffline { return Array(await offlineSongsByTitle().dropFirst(max(0, offset)).prefix(size)) }
        if !model.libraryOffersLetterIndex {   // Round 29 E2 (D388): the index read's songs (fix round 1, I1: kept)
            // Round 29 P (E2 m3): a read kept for another scope (another account or source) is dropped, never used.
            if aurralOnlySongs?.scope != model.navidromeScope { aurralOnlySongs = nil }
            let kept = aurralOnlySongs
            let songs: [Song]
            if let kept { songs = kept.songs } else { songs = try await readAurralOnlySongs().songs }
            return Array(songs.dropFirst(max(0, offset)).prefix(size))
        }
        return try await model.request { try await $0.songsPage(start: offset, end: offset + size, sort: "title") }.songs
    }

    /// Round 29 E2 (D388): Aurral only's songs (`AppModel.aurralOnlyAllSongs`, at most `aurralOnlyCarSongCap`) in the
    /// car's title order, kept for the account (fix round 1, I1).
    private func readAurralOnlySongs() async throws -> AurralOnlyCarSongs {
        let scope = model.navidromeScope
        let read = try await model.aurralOnlyAllSongs()
        let songs = CPSongIndex.titleOrder(read.songs.map { ($0, $0.title) }).map(\.0)
        let kept = AurralOnlyCarSongs(scope: scope, songs: songs, capped: read.capped)
        if model.navidromeScope == scope { aurralOnlySongs = kept }   // another account meanwhile: never kept for it
        return kept
    }

    private func offlineSongsByTitle() async -> [Song] {
        CPSongIndex.titleOrder(await model.offlineCatalog.songs().map { ($0, $0.title) }).map(\.0)
    }
}
#endif
