import AurralKit
import Foundation
import MagpieCore
import Playback

/// Round 28 O2 (owner, 2026-11-15): what's on the phone, moved here from `AppModel+Offline.swift` (plan §4).
extension AppModel {
    // MARK: - What's on the phone

    /// What's on the phone now (empty when signed out).
    var offlineCatalog: OfflineCatalog {
        get async {
            #if DEBUG
            offlineCatalogBuilds += 1
            #endif
            guard let store = downloads?.store else { return OfflineCatalog(entries: [], playlists: []) }
            return OfflineCatalog(entries: await store.entries(), playlists: await store.playlists(),
                                  records: await store.records())   // Round 28 O2: pages read online (D331)
        }
    }

    /// Where the cover saved with a download is (one per album or playlist), shown before asking the server. Not
    /// checked here: the caller reads it off the main actor, and a missing file reads as no image.
    func localCoverURL(_ coverArtId: String?) -> URL? {
        guard let coverArtId, let store = downloads?.store else { return nil }
        return store.coverPath(coverArtId: coverArtId)
    }

    /// The lock screen's artwork: offline only a cover saved on the phone (none if it isn't), online the server's.
    func nowPlayingArtworkURL(_ song: Song) -> URL? {
        isOffline ? localCoverURL(song.coverArtId) : coverArtURL(song.coverArtId, size: 600)
    }

    /// What offline pages load again on: the mode, and offline the songs on the phone (the store may only become
    /// readable after first unlock). Round 28 O2: and the records, so a page recorded meanwhile reloads (D331).
    var offlinePageKey: String {
        isOffline ? "offline|\(downloads?.localFiles.count ?? 0)|\(downloads?.recordsRevision ?? 0)" : "online"
    }
}

/// Round 28 O2 (owner, 2026-11-15, item 1: "anything that is downloaded should be cached and only updated when in
/// online mode. This should work for artists, albums, songs, playlists, flows, etc."; Q3, Q4; D331–D336).
///
/// - Records (D331, D333): each page read online (O3 calls these after a successful read, and when a download starts
///   from the page) records what it shows, only when one of its songs is a download, only when it differs, never while
///   offline (automatic or manual; a read that succeeded while only suspect may write). Songs on the page that are
///   downloads get their snapshot refreshed (D332). A download started from a page parks its record until its first
///   song lands.
/// - Flows (D335): offline, round 27's saved Discover file is read (never written) for the flows holding a download.
/// - A downloaded flow keeps in step with its flow when its page is read online (Q4).
/// - Lyrics (D336): what the pane shows for a downloaded song is kept on the phone and read offline.
extension AppModel {
    // MARK: - Records

    /// The downloads `target` may be written for now: still the signed-in account's own (fix round 1, security M3: the
    /// caller captured it before its read), signed in and online (never in automatic or manual offline).
    private func recordable(_ target: DownloadManager?) -> DownloadManager? {
        guard session != nil, !isOffline, let target, target === downloads else { return nil }
        return target
    }

    /// An album page read online with `songs` (its songs in the server's order). `target`: `downloads` as it was
    /// **before** the read (O3: `let target = model.downloads` first, then read, then
    /// `await model.recordAlbumPage(album, songs: songs, into: target)`), so a read that answers after a sign-out or
    /// another sign-in writes nothing.
    func recordAlbumPage(_ album: Album, songs: [Song], into target: DownloadManager?) async {
        guard let downloads = recordable(target) else { return }
        let record = OfflineRecords.AlbumRecord(album: album, songs: songs, savedAt: .now)
        await downloads.applyRecord(.album(record, songs: songs, albumArtist: album.artist, albumArtistId: album.artistId),
                                    isCurrent: { [weak self] in self?.recordable(downloads) != nil })
    }

    /// An artist page read online with `albums` (in the server's order). A recorded artist's picture is saved at 300 px.
    /// `target` as for `recordAlbumPage`.
    func recordArtistPage(_ artist: Artist, albums: [Album], into target: DownloadManager?) async {
        guard let downloads = recordable(target) else { return }
        let record = OfflineRecords.ArtistRecord(artist: artist, albums: albums, savedAt: .now)
        await downloads.applyRecord(.artist(record), isCurrent: { [weak self] in self?.recordable(downloads) != nil })
    }

    /// A playlist (or flow) page read online with `songs` (its order). Per Q3, recorded whether or not it is
    /// downloaded, as long as it holds a download. `target` as for `recordAlbumPage`.
    func recordPlaylistPage(_ playlist: Playlist, songs: [Song], kind: OfflinePlaylistKind,
                            into target: DownloadManager?) async {
        guard let downloads = recordable(target) else { return }
        let record = OfflineRecords.playlistRecord(playlist, songs: songs, kind: kind, savedAt: .now)
        await downloads.applyRecord(.playlist(record, songs: songs),
                                    isCurrent: { [weak self] in self?.recordable(downloads) != nil })
    }

    // MARK: - Flows on the phone (D335)

    /// The saved Discover file for this account and Aurral user, read (never written); nil without Aurral.
    private func savedDiscoverSnapshot() async -> DiscoverSnapshot? {
        guard aurralSetUp, let feeds = aurralFeedsScope else { return nil }
        await prewarmDiscoverSnapshot()
        guard aurralFeedsScope == feeds else { return nil }
        return discoverSnapshots.snapshot(root: dataDirectory, scope: feeds)
    }

    /// Whether a saved Discover row is listed: not hidden (D273), and another user's only with "Show everyone's flows"
    /// on (D189, D190), exactly as the last read saved them.
    private func isListedOffline(_ row: DiscoverSnapshot.Row, in snapshot: DiscoverSnapshot) -> Bool {
        let id = row.playlist.id
        return !snapshot.hiddenPlaylistIds.contains(id) && (showEveryonesFlows || !snapshot.othersPlaylistIds.contains(id))
    }

    /// The saved flows (Discover's playlists, D185) holding at least one download (a song or its library copy), in
    /// Discover's order, each with its songs on the phone counted and its owner from the saved caption (D205: shown by
    /// `OwnerCaption`, which leaves the user's own out). None without Aurral (a downloaded Discover playlist is then an
    /// ordinary playlist, D75), or signed out.
    /// Round 29 B (owner, 2026-11-23, item 3; D363, amends D335): one row per Aurral item offline too. The saved rows are
    /// grouped by their saved Aurral item id: a row whose item another row listed first, and an old copy (D362) named as
    /// that item, fold into the first one's row (its name, the songs of all of them, once each). An old copy downloaded
    /// before Aurral 3 (H5) is so one row with the new copy. Still read only.
    func offlineFlows() async -> [Playlist] {
        guard let snapshot = await savedDiscoverSnapshot(), let store = downloads?.store else { return [] }
        let onPhone = Set(await store.entries().filter { $0.kind == .download }.map(\.songId))
        return offlineFlowGroups(snapshot).compactMap { group -> Playlist? in
            guard isListedOffline(group.row, in: snapshot) else { return nil }
            let count = Self.onPhoneIds(group.pages, onPhone).count
            guard count > 0 else { return nil }
            var playlist = group.row.playlist.playlist
            playlist.songCount = count
            playlist.owner = group.row.caption
            return playlist
        }
    }

    /// A flow's page from the phone: its songs on the phone in the flow's order (the library copy where it's the one
    /// downloaded), with how many the flow has. Nil when it isn't listed by `offlineFlows`.
    /// Round 29 B (D363): with the songs of the rows folded into it, once each.
    func offlineFlowPage(id: String) async -> OfflinePlaylistPage? {
        guard let snapshot = await savedDiscoverSnapshot(),
              let group = offlineFlowGroups(snapshot).first(where: { $0.row.playlist.id == id }),
              isListedOffline(group.row, in: snapshot) else { return nil }
        let row = group.row
        let catalog = await offlineCatalog
        let onPhone = Set(catalog.songs().map(\.id))
        let songs = Self.onPhoneIds(group.pages, onPhone).compactMap { catalog.song(id: $0) }
        guard !songs.isEmpty else { return nil }
        var playlist = row.playlist.playlist
        playlist.songCount = songs.count
        playlist.duration = songs.reduce(0) { $0 + $1.duration }
        playlist.owner = row.caption
        let total = Set(group.pages.flatMap(\.songIds)).count
        return OfflinePlaylistPage(playlist: playlist, kind: row.item.kind == .playlist ? .sharedPlaylist : .flow,
                                   songs: songs, onPhone: songs.count, total: max(total, songs.count))
    }

    /// Round 41 A4 fix round 1 (M2; D619): each saved flow's songs on the phone, by playlist id, all from one `catalog` and
    /// one read of the saved file (`offlineFlowPage` builds the catalogue for each).
    func savedFlowSongs(on catalog: OfflineCatalog) async -> [String: Set<String>] {
        guard let snapshot = await savedDiscoverSnapshot() else { return [:] }
        let onPhone = Set(catalog.songs().map(\.id))
        return Dictionary(offlineFlowGroups(snapshot).map { ($0.row.playlist.id, Set(Self.onPhoneIds($0.pages, onPhone))) },
                          uniquingKeysWith: { $0.union($1) })
    }

    /// Round 29 B (D363): the saved rows with a page, one per Aurral item (in Discover's order), each with the pages of
    /// the rows folded into it: a later row of the same saved item id, and a saved old copy named as that item. An old
    /// copy whose item has no row of its own isn't listed (it is never a row, D362).
    private func offlineFlowGroups(_ snapshot: DiscoverSnapshot) -> [(row: DiscoverSnapshot.Row, pages: [DiscoverSnapshot.Page])] {
        let leftovers = discoverLeftovers
        var groups: [(row: DiscoverSnapshot.Row, pages: [DiscoverSnapshot.Page])] = []
        var byItem: [String: Int] = [:]
        for row in snapshot.rows where leftovers[row.playlist.id] == nil {
            guard let page = snapshot.pages[row.playlist.id] else { continue }
            let item = row.item.id
            if !item.isEmpty, let at = byItem[item] {
                groups[at].pages.append(page)
                continue
            }
            if !item.isEmpty { byItem[item] = groups.count }
            groups.append((row, [page]))
        }
        for row in snapshot.rows {
            guard let item = leftovers[row.playlist.id], !item.isEmpty, let at = byItem[item],
                  let page = snapshot.pages[row.playlist.id] else { continue }
            groups[at].pages.append(page)
        }
        return groups
    }

    /// Each saved entry's id on the phone: its library copy's, else its own.
    private static func onPhoneIds(_ page: DiscoverSnapshot.Page, _ onPhone: Set<String>) -> [String] {
        page.entries.compactMap { entry in
            if let copy = entry.copy?.id, onPhone.contains(copy) { return copy }
            return onPhone.contains(entry.song.id) ? entry.song.id : nil
        }
    }

    /// Round 29 B (D363): the pages' songs on the phone in order, the first page's first, each once.
    private static func onPhoneIds(_ pages: [DiscoverSnapshot.Page], _ onPhone: Set<String>) -> [String] {
        var seen = Set<String>()
        return pages.flatMap { onPhoneIds($0, onPhone) }.filter { seen.insert($0).inserted }
    }

    /// Hook from `openDiscoverPage` (Q4): a flow downloaded as a whole follows its refreshed page (library copies where
    /// known): new songs download under today's rules (Wi-Fi unless mobile data is allowed), songs that left lose the
    /// flow's reason (and leave the phone unless something else keeps them). Never offline; a flow not downloaded is
    /// left be. Only a page whose lookups all finished and answered (`complete`) is followed (security M1, SN1).
    /// Security M3: the downloads are captured here and the work is the manager's (tracked; a sign-out drops it).
    func followDownloadedFlow(_ page: DiscoverPage, complete: Bool = true) {
        // Fix round 3 (SN8): a page with no songs (a flow emptied while it refreshes) is never followed.
        guard complete, !page.entries.isEmpty, !isOffline, session != nil, let downloads else { return }
        downloads.track { [weak self, weak downloads] gen in
            guard let self, let downloads, downloads.isLive(gen) else { return }
            await self.followFlow(page, in: downloads)
        }
    }

    /// Fix round 2 (security SN1, N2): the downloaded flow keeps, by each song's **original** id, the song of it on the
    /// phone (`DownloadedPlaylist.copies`). A song it has stays while its original is on the page, whatever this read's
    /// lookup said (a lookup that failed or found nothing never swaps a library copy for Aurral's). Only a song whose
    /// original left the page loses the flow's reason; a new original downloads the page's song for it (its library
    /// copy where found). A flow downloaded before the map was kept gets one from its songs and the page.
    func followFlow(_ page: DiscoverPage, in target: DownloadManager) async {
        let id = page.playlist.id
        // Fix round 3 (SN9a): Remove all advances the epoch; a follow begun before it neither removes nor downloads
        // after it. (SN9b is accepted by the controller, fix round 3.)
        let epoch = target.followEpoch
        guard !isOffline, target === downloads,
              let saved = await target.store.playlists().first(where: { $0.id == id }), target === downloads else { return }
        var known = saved.copies ?? [:]
        if saved.copies == nil {   // before the map: each saved song by the page's original it is, or is the copy of
            for songId in saved.songIds {
                if let entry = page.entries.first(where: { $0.original.id == songId || $0.song.id == songId }) {
                    known[entry.original.id] = songId
                }
            }
        }
        var copies: [String: String] = [:]
        var ids: [String] = []
        var added: [Song] = []
        for entry in page.entries where copies[entry.original.id] == nil {
            if let have = known[entry.original.id] {
                copies[entry.original.id] = have
                ids.append(have)
            } else {
                copies[entry.original.id] = entry.song.id
                ids.append(entry.song.id)
                added.append(entry.song)
            }
        }
        guard ids != saved.songIds || copies != saved.copies || saved.name != page.playlist.name else { return }
        let kept = Set(ids)
        guard target.followEpoch == epoch else { return }
        await target.remove(.playlist(id), songIds: saved.songIds.filter { !kept.contains($0) })
        #if DEBUG
        if let hook = target.beforeFollowDownloadForTesting { await hook() }
        #endif
        guard target === downloads, !isOffline, target.followEpoch == epoch else { return }
        // Fix round 3 (SN7): a flow when the page has one; otherwise the playlist keeps the kind it was saved with.
        let snapshot = DownloadedPlaylist(id: id, name: OfflineRecords.text(page.playlist.name),
                                          coverArtId: page.playlist.coverArtId ?? saved.coverArtId, songIds: ids, savedAt: .now,
                                          owner: saved.owner, kind: page.flow != nil ? .flow : saved.kind,
                                          changed: page.playlist.changed ?? saved.changed,
                                          copies: copies)
        target.download(added, reason: .playlist(id), playlist: snapshot, coverArtId: page.playlist.coverArtId)
    }

    /// For O3's Download on a flow's page (D343): the flow's songs (library copies where found) with the map of each
    /// original to the song downloaded for it, kind `flow`, and its cover.
    func downloadFlowToPhone(_ page: DiscoverPage) {
        let songs = page.entries.map(\.song)
        let copies = Dictionary(page.entries.map { ($0.original.id, $0.song.id) }, uniquingKeysWith: { a, _ in a })
        let snapshot = DownloadedPlaylist(id: page.playlist.id, name: OfflineRecords.text(page.playlist.name),
                                          coverArtId: page.playlist.coverArtId, songIds: songs.map(\.id), savedAt: .now,
                                          owner: page.playlist.owner.map(OfflineRecords.text),   // fix round 3 (SN10)
                                          kind: .flow, changed: page.playlist.changed, copies: copies)
        download(songs, reason: .playlist(page.playlist.id), playlist: snapshot, coverArtId: page.playlist.coverArtId)
    }

    /// Fix round 2 (security SN5): the playlist page's online read, with the downloads captured **before** the read, so
    /// a read that answers after a sign-out or another sign-in never changes another account's downloaded playlist.
    func readPlaylistPage(id: String) async throws -> (Playlist, [Song]) {
        let target = downloads
        let (playlist, songs) = try await request { try await $0.playlist(id: id) }
        if let target { await refreshDownloadedPlaylist(playlist, songs: songs, in: target) }
        return (playlist, songs)
    }

    // MARK: - Lyrics (D336)

    /// What the pane shows for `songId` from the lyrics kept on the phone; the ones found online only while Find
    /// lyrics online is on (as the session's, L fix round 1 M4). Nil when none are kept.
    func savedLyrics(songId: String) async -> ShownLyrics? {
        guard let store = downloads?.store, let kept = await store.savedLyrics(songId: songId) else { return nil }
        let source: LyricsSource = kept.source == .library ? .library : .online
        if source == .online, !lyricsKeeper.findOnline { return nil }
        guard let lyrics = kept.lyrics else { return .instrumental(source) }
        return lyrics.lines.isEmpty ? nil : .lines(lyrics, source)
    }

    /// Keeps what the pane would show for a downloaded song (lines or the instrumental note); anything else, and
    /// songs that aren't downloads, stay in memory only (D310).
    /// Fix round 2 (SN3): lyrics found online are kept only while Find lyrics online is on, asked again just before the
    /// write.
    func keepLyricsOnPhone(_ songId: String, _ shown: ShownLyrics?) {
        guard let shown, let downloads, downloads.kind(of: songId) == .download else { return }
        guard shown.source == .library || lyricsKeeper.findOnline else { return }
        let kept: OfflineLyrics
        switch shown {
        case .lines(let lyrics, let source):
            kept = OfflineLyrics(songId: songId, source: source == .library ? .library : .online, lyrics: lyrics, savedAt: .now)
        case .instrumental(let source):
            kept = OfflineLyrics(songId: songId, source: source == .library ? .library : .online, lyrics: nil, savedAt: .now)
        }
        let online = kept.source == .online
        downloads.keepLyrics(kept) { [weak self] in   // fix round 1 (security L5): tracked by the manager
            !online || self?.lyricsKeeper.findOnline == true
        }
    }

    /// Fix round 1 (security L4, D336 amended): hook from Find lyrics online turned off: the kept lyrics found online go.
    func findLyricsOnlineTurnedOff() {
        downloads?.forgetLyricsFoundOnline()
    }
}
