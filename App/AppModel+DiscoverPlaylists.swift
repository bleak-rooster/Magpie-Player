import AurralKit
import Foundation
import MagpieCore
import NavidromeKit

/// One Discover playlist's page (or a chart followed as one): its songs as Aurral lists them.
struct EditorialPage: Equatable, Sendable {
    var id: String
    var name: String
    var description: String?
    var curator: String?
    var artwork: AurralImage?
    var songs: [ChartSong]
    /// The user's synced playlist for it, once added (Aurral's `libraryPlaylistId`, else what Magpie added).
    var libraryPlaylistId: String?
}

/// Add flow's progress: the synced playlist's songs as Aurral's jobs say.
struct SyncedProgress: Equatable, Sendable {
    var total: Int
    var done: Int
    /// Songs that couldn't download (each with Retry).
    var failed: [AurralJob]

    init(jobs: [AurralJob]) {
        total = jobs.count
        done = jobs.filter { $0.status == "done" }.count
        failed = jobs.filter { $0.status == "failed" }
    }

    /// Songs still to come (neither in nor failed).
    var waiting: Int { max(0, total - done - failed.count) }
}

/// Round 14 A4 (owner answers 1 and 10, D94): the Discover playlists (Aurral's editorial playlists) and Add flow.
///
/// - Add flow is the one write: `POST /api/discover/editorial/:id/library`, only on the owner's tap, and only for a
///   user with accessFlow (`aurralCanAddFlow`; hidden otherwise). Aurral makes a synced playlist, queues every song
///   through its own download sources and publishes it to Navidrome. Magpie starts nothing else and sends no Lidarr
///   write for it (owner answer 10): it only reads the progress (`GET /api/playlists/jobs/:id`), every 30 s while the
///   page is open.
/// - Without a download source, Add flow says so first; the flow then waits for a downloader rather than spinning.
/// - A song that couldn't download offers Retry (Aurral's re-search); a flow made with auto-download off offers
///   Download songs.
/// - Once added, the playlist joins Your flows as its songs arrive (D75 amended: synced playlists are Discover's).
extension AppModel {
    /// The Discover playlist's songs.
    func editorialPage(id: String) async throws -> EditorialPage {
        guard let client = aurralClient, !isOffline else { throw AurralError.signInNeeded }
        do {
            let p = try await client.editorialPlaylist(id)
            songActions.remember(p.tracks)   // round 14 A3: their previews may match a ListenBrainz song (owner answer 7)
            return EditorialPage(id: p.id, name: p.name, description: p.description, curator: p.curator, artwork: p.artwork,
                                 songs: p.tracks.map(ChartSong.init),
                                 libraryPlaylistId: p.libraryPlaylistId ?? aurralFeeds.added[id])
        } catch {
            noteAurralError(error)
            throw error
        }
    }

    /// Add flow (after the no-downloader explanation, when there is none): the synced playlist's id.
    func addFlow(deezerPlaylistId id: String) async throws -> AurralEditorialAddResult {
        guard !isOffline else { throw Self.forcedOfflineError }
        guard aurralCanAddFlow, let client = aurralClient else { throw AurralError.notPermitted }
        let result = try await client.addEditorialPlaylist(id)
        aurralFeeds.noteAdded(id, as: result.playlistId)
        // Fix round 1 (M8): "Adding…" ends when the server answers; Your flows reads again behind it (the playlist joins
        // as the server creates and publishes it).
        Task { [weak self] in
            await self?.refreshDiscover(force: true)
            self?.homeFeedSlot?.sectionsChanged([.discover])
        }
        return result
    }

    /// The synced playlist's progress (nil: Aurral doesn't know it, or this user may not read it).
    func syncedProgress(playlistId: String) async -> SyncedProgress? {
        guard let client = aurralClient, !isOffline else { return nil }
        do {
            guard let jobs = try await client.playlistJobs(playlistId) else { return nil }
            return SyncedProgress(jobs: jobs)
        } catch {
            noteAurralError(error)
            return nil
        }
    }

    /// Retry a song that couldn't download (Aurral searches for it again).
    func retrySong(playlistId: String, job: AurralJob) async throws {
        guard !isOffline else { throw Self.forcedOfflineError }
        guard aurralCanAddFlow, let client = aurralClient else { throw AurralError.notPermitted }
        _ = try await client.retrySong(playlistId: playlistId, jobId: job.id)
    }

    /// Download songs, for a flow made with auto-download off. Throws `noDownloader` without a download source.
    func downloadFlowSongs(flowId: String) async throws {
        guard !isOffline else { throw Self.forcedOfflineError }
        guard aurralCanAddFlow, let client = aurralClient else { throw AurralError.notPermitted }
        do { _ = try await client.downloadFlow(flowId) } catch AurralError.noDownloader { noteAurralHasNoSource(); throw AurralError.noDownloader }   // Round 29 E4 (D392)
        await refreshDiscoverStatus()
    }

    /// How long a just-added playlist may stay queued on the server before the page stops asking (fix round 1, I1).
    nonisolated static let addFlowSetUpLimit: TimeInterval = 10 * 60

    /// Add flow's state on a page (fix round 1, I1). Hidden without accessFlow (nothing can be read or sent); Add flow;
    /// Adding…; then, once added: **Setting up** while the server hasn't created it yet (2.13 queues the creation: it
    /// isn't listed and its songs answer 404), **Still setting up** after `addFlowSetUpLimit`; Downloading 12/40 (or
    /// Waiting for a downloader); **In your flows** only once the server lists it with its songs, all in or failed.
    nonisolated static func addFlowPhase(canAdd: Bool, adding: Bool, playlistId: String?, listed: Bool,
                                         progress: SyncedProgress?, hasDownloader: Bool?,
                                         settingUpFor: TimeInterval?) -> AddFlowPhase {
        if adding { return .adding }
        guard canAdd else { return .hidden }
        guard playlistId != nil else { return .ready }
        let settingUp: AddFlowPhase = (settingUpFor ?? .infinity) < addFlowSetUpLimit ? .preparing : .stillSettingUp
        guard listed else { return settingUp }
        // Fix round 2 (N1): listed but its songs can't be read (a dropped connection, a 5xx): say so, never "Still
        // setting up".
        guard let progress else { return .unreadable }
        guard progress.total > 0 else { return settingUp }
        guard progress.waiting > 0 else { return .inYourFlows }
        return hasDownloader == false ? .waitingForDownloader : .downloading(done: progress.done, total: progress.total)
    }

    /// The state now: the server's status (is it listed yet?) and its songs, read fresh.
    func addFlowState(playlistId: String?) async -> AddFlowPhase { await addFlowRead(playlistId: playlistId).phase }

    /// The state, and whether the server lists the playlist yet.
    func addFlowRead(playlistId: String?) async -> (phase: AddFlowPhase, listed: Bool) {
        guard let playlistId else {
            return (Self.addFlowPhase(canAdd: aurralCanAddFlow, adding: false, playlistId: nil, listed: false, progress: nil,
                                      hasDownloader: aurralHasDownloader, settingUpFor: nil), false)
        }
        guard aurralCanAddFlow else { return (.hidden, false) }
        await refreshDiscoverStatus()
        let listed = discover.status?.sharedPlaylists.contains { $0.id == playlistId } ?? false
        let progress = listed ? await syncedProgress(playlistId: playlistId) : nil
        let since = aurralFeeds.addedAt[playlistId].map { aurralFeeds.now().timeIntervalSince($0) }
        return (Self.addFlowPhase(canAdd: true, adding: false, playlistId: playlistId, listed: listed, progress: progress,
                                  hasDownloader: aurralHasDownloader, settingUpFor: since), listed)
    }

    /// Follows a just-added (or downloading) playlist while its page is open: the state every `every` (30 s on screen)
    /// until it is in your flows, still not set up after the limit, or hidden. Cancelled with the page.
    func followAddFlow(playlistId: String, every: Duration = .seconds(30),
                       onPhase: @MainActor (AddFlowPhase) -> Void) async {
        var wasListed: Bool?
        while !Task.isCancelled {
            let (phase, listed) = await addFlowRead(playlistId: playlistId)
            // Fix round 2 (N3): the queued playlist was just created: Your flows and Home's shelf read again (the shared
            // read, D75/D76 rules), so it joins as its songs arrive.
            if listed, wasListed == false {
                Task { [weak self] in
                    await self?.refreshDiscover(force: true)
                    self?.homeFeedSlot?.sectionsChanged([.discover])
                }
            }
            wasListed = listed
            onPhase(phase)
            switch phase {
            case .preparing, .downloading, .waitingForDownloader, .unreadable: break
            default: return
            }
            do { try await Task.sleep(for: every) } catch { return }
        }
    }
}

extension AppModel {
    /// Your flows' For you tiles on Home, after the owner's flows: from the saved copy at once; read (at most
    /// `discoverWait`) only when there is none yet, so Home is never held up.
    func forYouOnHome(limit: Int) async -> [HomeOutsideItem] {
        guard limit > 0, !isOffline, let feeds = aurralFeeds, feeds.can.editorial else { return [] }
        final class Done { var value = false }
        let done = Done()
        Task { await feeds.refresh(.editorial); done.value = true }
        // Polls the read rather than awaiting it (as `refreshDiscover(waitingAtMost:)`), so no wait outlives the limit;
        // with a saved copy, not at all.
        let deadline = ContinuousClock.now.advanced(by: Self.discoverWait)
        while !feeds.has(.editorial), !done.value, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
        }
        return Array(feeds.forYouTiles.prefix(limit))
    }
}

enum AddFlowPhase: Equatable, Sendable {
    case hidden, ready, adding, preparing, stillSettingUp, downloading(done: Int, total: Int), waitingForDownloader,
         inYourFlows, unreadable

    var label: String? {
        switch self {
        case .hidden: nil
        case .ready: DiscoverPagesCopy.addFlow
        case .adding: DiscoverPagesCopy.adding
        case .preparing: DiscoverPagesCopy.settingUp
        case .stillSettingUp: DiscoverPagesCopy.stillSettingUp
        case .downloading(let done, let total): DiscoverPagesCopy.downloading(done, total)
        case .waitingForDownloader: DiscoverPagesCopy.waitingForDownloader
        case .inYourFlows: DiscoverPagesCopy.inYourFlows
        case .unreadable: DiscoverPagesCopy.unreadable
        }
    }

    /// Each state its own symbol, always beside its words (D3: never a shape alone).
    var symbol: String {
        switch self {
        case .hidden, .ready: "plus.circle"
        case .adding, .preparing: "clock"
        case .stillSettingUp: "clock.badge.exclamationmark"
        case .downloading: "arrow.down.circle.dotted"
        case .waitingForDownloader: "hourglass"
        case .inYourFlows: "checkmark.circle"
        case .unreadable: "exclamationmark.arrow.circlepath"
        }
    }
}

/// Discover, Trending and Recommended's words (design language §5: about music; never the server's name).
enum DiscoverPagesCopy {
    static let forYou = "For you"
    static let browseMore = "Browse more playlists"
    static let trending = "Trending"
    static let recommended = "Recommended"
    static let addFlow = "Add flow"
    static let adding = "Adding\u{2026}"
    static func downloading(_ done: Int, _ total: Int) -> String { "Downloading \(done)/\(total)" }
    static let waitingForDownloader = "Waiting for a downloader"
    static let inYourFlows = "In your flows"
    static let settingUp = "Setting up\u{2026}"
    static let stillSettingUp = "Still setting up. Check back later."
    static let unreadable = "Couldn\u{2019}t check the download just now."
    static let couldntDownloadSymbol = "exclamationmark.triangle"
    static let noDownloaderTitle = "No downloader set up"
    static let noDownloader = "Songs already in your library will appear; others can\u{2019}t be downloaded until a downloader is set up on your server."
    static let couldntDownload = "Couldn\u{2019}t download"
    static let retry = "Retry"
    /// Round 28 O3 fix round 1 (design H2): Aurral's own download brings the flow's songs into the library; it says so,
    /// so it isn't mistaken for Download (to this phone) beside it.
    static let downloadSongs = "Add these songs to your library"
    static let downloadSongsSymbol = "plus.circle"
    static let updating = "Updating\u{2026} Check back in a little while."
    static let notReady = "Not ready yet. Check back later."
    static let couldntUpdate = "Couldn\u{2019}t update just now. Showing the last copy."
    /// A country's name in the phone's language (never a hard-coded one).
    static func regionName(_ code: String) -> String { Locale.current.localizedString(forRegionCode: code) ?? code }
    static func topSongs(region: String?) -> String { named(region).map { "\(topSongs) \u{00B7} \($0)" } ?? topSongs }
    static func topAlbums(region: String?) -> String { named(region).map { "\(topAlbums) \u{00B7} \($0)" } ?? topAlbums }
    /// Fix round 2 (N2): never an empty name; "your server's" when the server didn't say its region.
    static func showingServer(region: String?) -> String {
        named(region).map { "Showing \($0) charts" } ?? "Showing your server\u{2019}s charts"
    }
    private static func named(_ region: String?) -> String? {
        guard let region, !region.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return regionName(region)
    }
    static let chartsCountry = "Default chart"   // round 15 C2 fix round M5 (was "Charts country")
    static let chartsAutomatic = "Automatic"
    static let chartsAutomaticNote = "\(DeviceCopy.capitalised(DeviceCopy.yourPhone))\u{2019}s region, when it has a chart"
    static let chartsServer = "Your server\u{2019}s region"
    static let worldwide = "Worldwide"
    // Round 15 C2 (D132–D134): the chart picker and a chart's flow.
    static let createFlow = "Create flow\u{2026}"
    static let createFlowTitle = "Create flow"
    static let editFlow = "Edit flow"
    static let refreshNow = "Refresh now"
    static let removeFlow = "Remove flow"
    static let removeFlowQuestion = "Remove this flow?"
    static let removeFlowNote = "The playlist goes. Songs this flow downloaded are deleted unless another of your playlists uses them, even if you starred them. Songs you already had stay."
    static let couldntCreateFlow = "Couldn\u{2019}t create the flow"
    static let editFlowNote = "A flow can hold fewer songs than this: it skips songs you marked Not for me. Fewer songs: the ones that drop out are deleted unless another of your playlists uses them."
    /// Round 29 A fix round 1 (task M4, D358): on Aurral 3 songs that drop out of a chart flow stay in the library
    /// (3.0.1's track removal keeps library files).
    static let editFlowNoteSongsStay = "A flow can hold fewer songs than this: it skips songs you marked Not for me. Fewer songs: the ones that drop out stay in your library."
    static func pinnedNote(_ chart: String) -> String {
        "Trending now opens on \(chart) wherever you are. Choose Automatic in Settings to follow \(DeviceCopy.yourPhone)\u{2019}s region again."
    }
    static let create = "Create"
    static let save = "Save"
    static let cancel = "Cancel"
    static func flowSongs(_ n: Int) -> String { "Songs: \(n)" }
    static func topCount(_ n: Int) -> String { "Top \(n)" }
    static func flowNote(_ chart: String, _ n: Int) -> String {
        "The top \(n) \(n == 1 ? "song" : "songs") of \(chart), as a playlist in your flows. Songs you don\u{2019}t have yet are downloaded."
    }
    static func flowUpdated(_ date: Date) -> String {
        "Updated \(date.formatted(.relative(presentation: .named)))"
    }
    static let charts = "Charts"
    static let countries = "Countries"
    static let genres = "Genres"
    static let makeDefault = "Make default"
    static let defaultChart = "Default"
    static let genreChart = "Genre chart"
    static func topSongs(chart: String) -> String { "\(topSongs) \u{00B7} \(chart)" }
    static func chooseChart(_ current: String) -> String { "Chart: \(current)" }
    static let topSongs = "Top songs"
    static let topAlbums = "Top albums"
    static let topArtists = "Top artists"
    static let chartsByGenre = "Charts by genre"
    static let popularPlaylists = "Popular playlists"
    static let numberOne = "No. 1"
    static func daysAtTop(_ n: Int) -> String { n == 1 ? "1 day at No. 1" : "\(n) days at No. 1" }
    static let topPick = "Top pick"
    static let newThisWeek = "New this week"
    static let closeToHome = "Close to home"
    static let furtherOut = "Further out"
    static let all = "All"
    static let notForMe = "Not for me"
    static let sortRank = "Rank"
    static let sortName = "Name"
    static let sortFirstSeen = "First seen"
    static func becauseYouLike(_ seed: String) -> String { "Because you like \(seed)" }
    static func songs(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }
    static func curated(by curator: String) -> String { "By \(curator)" }
    static let new = "NEW"
    static func movement(_ m: ChartSong.Movement) -> (text: String, label: String)? {
        switch m {
        case .up(let n): ("\u{25B2}\(n)", "Up \(n)")
        case .down(let n): ("\u{25BC}\(n)", "Down \(n)")
        case .new: (new, "New this week")
        case .same: nil
        }
    }
}
