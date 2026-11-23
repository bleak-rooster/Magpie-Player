import UIKit
#if canImport(CarPlay)
import CarPlay
import CarPlayUI
import MagpieCore
import Observation

/// The CarPlay scene. Works when Magpie is cold-launched from the car with the phone UI never
/// opened: `AppModel.shared` restores the session from the Keychain on first use, and the
/// controller follows its state (locked, not set up, ready).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CarPlayController?
    private var watch: Task<Void, Never>?

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        let model = AppModel.shared
        let controller = CarPlayController(interfaceController: interfaceController,
                                           library: CarPlayLibraryAdapter(model: model),
                                           player: model.player)
        self.controller = controller
        controller.setAvailability(Self.availability(model))
        watch = Task { [weak controller] in
            let states = Observations { @MainActor in Self.availability(model) }
            for await state in states {
                controller?.setAvailability(state)
            }
        }
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        watch?.cancel()
        watch = nil
        controller?.disconnect()
        controller = nil
    }

    @MainActor
    static func availability(_ model: AppModel) -> CarPlayAvailability {
        if model.isWaitingForUnlock { return .locked }
        // Round 29 E1 fix round 1 (design H2, D379): a switch waiting for unlock is locked, never "Not set up"; one under
        // way (or failed, which the phone shows) says so.
        if model.librarySource.finishingSwitch {
            return model.librarySource.waitingForUnlock ? .locked : .switching   // fix round 2 (m2): only while it waits
        }
        guard let account = model.artworkScope else { return .notSetUp }
        return .ready(account: account)
    }
}

/// The app's session, artwork cache and recent searches, as CarPlay reads them. Offline (Task 14) the lists, albums,
/// artists and playlists come from what's on the phone (T23), and nothing is asked of the server.
/// Round 28 O4 (owner, 2026-11-15; D347): offline they are the phone's pages (O2's records): an album or playlist's
/// `songCount` is how many songs it has and its songs those on the phone (the car says "<n> of <m> on this iPhone"),
/// artists include album artists, Playlists hold the playlists with a download (per Q3) and Discover the flows on the
/// phone.
@MainActor
final class CarPlayLibraryAdapter: CarPlayLibrary {
    let model: AppModel
    private let recents: RecentSearches
    /// The ListenBrainz token generation Made for you was last read for (car Home, T23 fix round 1).
    var madeForYouReadGeneration: Int?
    /// Round 29 E2 fix round 1 (I1, D388): Aurral only's Songs, read once per index read (`CarPlayLibraryAdapter+Round13`).
    var aurralOnlySongs: AurralOnlyCarSongs?

    init(model: AppModel, recents: RecentSearches = RecentSearches()) {
        self.model = model
        self.recents = recents
    }

    func albumList(_ type: AlbumListType, size: Int) async throws -> [Album] {
        if model.isOffline { return Array(await model.offlineCatalog.albums().prefix(size)) }
        return try await model.request { try await $0.albumList(type, size: size, offset: 0) }
    }

    func album(id: String) async throws -> Album {
        if model.isOffline {
            guard let album = await downloadedAlbum(id: id) else { throw AppModel.forcedOfflineError }
            return album
        }
        return try await model.request { try await $0.album(id: id) }
    }

    func artists() async throws -> [Artist] {
        if model.isOffline { return await model.offlineCatalog.artists() }
        return try await model.libraryArtists()   // R11: "Album artists only"
    }

    func artist(id: String) async throws -> (Artist, [Album]) {
        if model.isOffline {
            guard let page = await downloadedArtist(id: id) else { throw AppModel.forcedOfflineError }
            return page
        }
        let result = try await model.request { client in
            let (artist, albums) = try await client.artist(id: id)
            return ArtistPage(artist: artist, albums: albums)
        }
        return (result.artist, result.albums)
    }

    func playlists() async throws -> [Playlist] {
        // Round 27 H (D300): with Settings › CarPlay › Flows with your playlists, the flows Discover shows join them.
        let combined = model.carFlowsWithPlaylists
        // Round 22 R22A (D185): downloaded Discover playlists stay out too (the account's saved Discover ids). Round 28
        // O4 (D347): the playlists holding a download (Q3), and with D300 the flows on the phone.
        if model.isOffline { return await offlinePlaylists(combined: combined) }
        // Round 29 C (D366, D367): which of Discover's follow Settings › Aurral › Aurral playlists, as on the phone.
        let read = try await model.request { try await $0.playlists() }
        let pass = model.placementPass()   // fix round 1 (review M2): read once for the list
        let all = read.filter { !pass.leavesOutOfPlaylists($0) }   // Y6, D188
        let shown = model.shownPlaylists(all)   // All or Yours, as on the phone (D179)
        guard combined else { return shown }
        return model.carPlaylistsWithFlows(shown, flows: try await model.discoverPlaylists())
    }

    /// Y6: Library › Discover. Round 28 O4 (D347): offline, the flows on the phone (O2's saved Discover file). Round 29 C
    /// (D367): without the user's own Aurral playlists while they live in Playlists.
    func discoverPlaylists() async throws -> [Playlist] {
        if model.isOffline { return await model.offlineDiscoverFlows() }
        return try await model.discoverPlaylists()
    }

    /// Offline, a downloaded playlist with its songs on the phone (Downloads opens playlists this way). Round 28 O4
    /// (D347): or one read online that holds a download (Q3), or a flow on the phone.
    func playlist(id: String) async throws -> (Playlist, [Song]) {
        if model.isOffline {
            guard let page = await offlinePlaylistPage(id: id) else { throw AppModel.forcedOfflineError }
            return page
        }
        if model.isDiscoverPlaylist(id: id) {   // Y6: the library's copies in place, as on the phone
            let page = try await model.discoverPage(playlistId: id)
            return (page.playlist, page.songs)
        }
        let result = try await model.request { client in
            let (playlist, songs) = try await client.playlist(id: id)
            return PlaylistPage(playlist: playlist, songs: songs)
        }
        return (result.playlist, result.songs)
    }

    /// R15: the car search's own outside artwork, in memory for the current results only.
    lazy var outsideArt = model.makeOutsideArt()

    func search(_ query: String) async throws -> CarPlaySearchResult {
        outsideArt.reset()   // R15: a new search fetches its outside art again
        return try await model.carPlaySearch(query)
    }

    /// R15: the car's search closed (or the car went): its outside art goes with it.
    func searchClosed() { outsideArt.reset() }

    /// Server-side sizes match the phone's, so the memory and disk caches (P4) are shared. Outside art (R15) never
    /// touches them.
    func artwork(coverArtId: String, pixelSide: Int) async -> UIImage? {
        if let key = OutsideArtKey(token: coverArtId) { return await outsideArt.image(key).map { UIImage(cgImage: $0) } }
        let size = [120, 300, 600].first { $0 >= pixelSide } ?? 600
        return await model.artworkImage(coverArtId, size: size)
    }

    func isOutOfReach(_ error: Error) -> Bool { AppModel.isConnectionError(error) }

    var localNetwork: CPLocalNetwork { model.carPlayLocalNetwork }

    var recentSearches: [String] { recents.items }

    func addRecentSearch(_ query: String) { recents.add(query) }

    // Finds, Keep and Try: the phone's own (AppModel+CarPlay.swift).

    var findsShelf: CPFindsShelf? { model.carPlayFinds }

    func refreshFinds() async { await model.refreshFinds() }

    func mayKeep(songId: String) -> Bool { model.carPlayMayKeep(songId: songId) }

    func keep(songId: String) async -> CPKeepResult { await model.carPlayKeep(songId: songId) }

    var tryOffer: CPTryOffer { model.carPlayTryOffer }

    func tryNext(_ recording: ExternalRecording) async -> CPTryResult { await model.tryNext(recording) }

    private struct ArtistPage: Sendable {
        let artist: Artist
        let albums: [Album]
    }

    private struct PlaylistPage: Sendable {
        let playlist: Playlist
        let songs: [Song]
    }
}
#endif
