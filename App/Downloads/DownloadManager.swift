import AVFoundation
import Foundation
import MagpieCore
import Observation
import Playback
import UIKit

/// Runs downloads (kept until removed) and pre-downloads (cache) into the `AudioStore` (spec §6).
///
/// - At most `concurrent` fetches run at once (a cancelled fetch counts until it has unwound).
/// - Manual downloads wait for Wi-Fi on mobile data unless "Download on mobile data" is on; a manual fetch in
///   flight when the network flips is cancelled and waits again. Pre-downloads never wait.
/// - Queued manual downloads survive a relaunch in `pending.json`: song metadata, reason and quality only. Stream
///   URLs carry Subsonic auth (`u`, `t`, `s`), so they are built at fetch time and never stored or logged.
/// - Only audio is stored and only images are saved as covers: a Subsonic error arrives as HTTP 200 with a JSON
///   or XML body, and is refused.
/// - "Downloads are full" stops every queued manual download; nothing is evicted.
/// - `cancelAll` bumps a generation: work that resumes after it drops its result instead of touching the store.
/// - While the store can't read its files yet (before first unlock) it refuses writes with `notReady`: jobs then
///   wait, and resume when protected data becomes available (or on the next retry).
@MainActor @Observable
final class DownloadManager {
    static let coverSize = 600
    /// Fix round 1 (security L1): the biggest cover file kept.
    static let maxCoverBytes = 5 * 1024 * 1024
    /// Fix round 2 (SN6): the most cover fetches out at once.
    static let maxCoverFetches = 4
    static let pendingName = "pending.json"

    /// The response was not the kind of file asked for (an error page or a Subsonic error body).
    enum DownloadError: Error, Equatable { case unexpectedContent }

    /// A queued manual download as kept in `pending.json`.
    struct PendingJob: Codable, Equatable {
        var metadata: AudioMetadata
        var reason: DownloadReason
        var quality: StreamQuality
        var playlistId: String?
        /// Stopped by "Downloads are full" (nil in files from before T12): kept stopped after a relaunch.
        var full: Bool?
        /// Round 30 B fix round 2 (R1): the download quality still to fetch for a song kept from the cache (`reason`
        /// is the download's); nil in older files.
        var upgrade: Bool? = nil
    }

    enum Kind: Equatable { case download(DownloadReason), cache, replace }
    /// `blocked`: the store isn't ready to be written (before first unlock); not a failure, and not Wi-Fi.
    enum State: Equatable { case queued, running(UUID), waiting, blocked }

    struct Job {
        let id = UUID()
        var kind: Kind
        var metadata: AudioMetadata
        var quality: StreamQuality
        var playlistId: String?
        var state = State.queued
        /// False for a song already stored (it only gains a reason) and once the bytes have arrived: a network
        /// flip then leaves the job alone.
        var needsNetwork = true
        /// Connection failures while the server still answered (fix round 2, C): the third is "Couldn't download".
        var connectionAttempts = 0
        /// It failed to connect and waits for the next probe to say whether the server dropped (`serverAnswered`,
        /// `serverDropConfirmed`).
        var awaitingVerdict = false
        /// Round 30 B fix round 2 (R1, R2): a `.replace` queued by a download that kept a cached copy (D405): the
        /// download's reason. Kept in pending.json, and dropped when that download is removed.
        var upgrade: DownloadReason? = nil

        var songId: String { metadata.songId }
        /// Pre-downloads are the only jobs that never wait for Wi-Fi.
        var isManual: Bool { kind != .cache }
        var isRunning: Bool { if case .running = state { true } else { false } }
    }

    let store: AudioStore
    var storeDirectory: URL { store.directory }
    /// Every stored song (downloads and cache), for playback to prefer over a stream.
    private(set) var localFiles: [String: URL] = [:]
    /// Y3: the quality each stored song was saved in (Now Playing says what is heard: "Downloaded · …", "From cache · …").
    private(set) var localQualities: [String: StreamQuality] = [:]
    @ObservationIgnored var onLocalFilesChanged: (@MainActor () -> Void)?
    /// A manual download failed to reach the server (Task 14, I3): it waits, and the app checks the server.
    @ObservationIgnored var onUnreachable: (@MainActor () -> Void)?
    #if DEBUG
    /// Tests: runs after a song's bytes have arrived and before they are written to the store.
    @ObservationIgnored var beforeStoreForTesting: (@MainActor (_ songId: String) async -> Void)?
    /// Round 28 O2 fix round 3 (SN9a) tests: runs in a flow's follow after its removal and before its download.
    @ObservationIgnored var beforeFollowDownloadForTesting: (@MainActor () async -> Void)?
    /// R28X tests: runs in `applyRecord` after the record's write returned, before what follows it.
    @ObservationIgnored var afterRecordWriteForTesting: (@MainActor () async -> Void)?
    #endif

    // Members below marked "(+Removal)" are internal, not private, only because DownloadManager+Removal.swift
    // reads or changes them; nothing outside the manager's two files uses them.
    /// Mirror of the store's kinds and reasons, so `status` can answer synchronously.
    private var kinds: [String: AudioKind] = [:]
    private var reasons: [String: Set<DownloadReason>] = [:]
    var jobs: [Job] = []   // (+Removal)
    /// Manual downloads stopped by "Downloads are full", and ones that failed: `retryWaiting` queues them again.
    var stoppedByFull: [Job] = []   // (+Removal)
    var failed: [Job] = []   // (+Removal)
    /// P1: the downloads on the phone, for the Downloaded marks; rebuilt by `refresh`.
    private(set) var index = DownloadIndex()
    /// P1, Downloading now: bytes so far and expected, per running job id (+Activity).
    var progress: [UUID: DownloadProgress] = [:]
    /// P1: "Pause all" (+Activity). Work that needs the network stays queued while paused or in the background.
    var isPaused = false
    /// P1, foreground only: Magpie is in the background (+Activity); downloads and pre-downloads wait for its return.
    var isInBackground = false
    /// P1: the scene is active (+Activity); "Keep screen on while downloading" holds the idle timer only then.
    var isAppActive = true

    @ObservationIgnored let fetcher: any AudioFetching   // (+CacheQuality)
    /// R1: downloads and pre-downloads go through it while "Download in the background" is on (nil in most tests).
    @ObservationIgnored let backgroundFetcher: (any ResumableAudioFetching)?
    /// R1: bytes held for a stopped job (job id), for "Paused · 2.1 of 8.4 MB" (+Resume).
    var partialProgress: [UUID: DownloadProgress] = [:]
    /// R1: runs whose bytes have arrived and are being stored (+Resume, a background launch waits for them).
    @ObservationIgnored var storing = 0
    @ObservationIgnored let network: any NetworkStatusProviding   // (+CacheQuality)
    @ObservationIgnored private let preferences: @MainActor () -> DownloadPreferences
    @ObservationIgnored let streamURL: @MainActor (Song, StreamQuality) -> URL?   // (+CacheQuality)
    @ObservationIgnored private let coverArtURL: @MainActor (String) -> URL?
    @ObservationIgnored private let limitBytes: (DownloadPreferences) -> Int64?
    /// Offline (Task 14): manual downloads and covers wait, as for Wi-Fi, and go when the server is back.
    @ObservationIgnored private let isOffline: @MainActor () -> Bool
    /// The only reason manual downloads may not go is a suspect server (the network allows them, not offline): fetches
    /// already running carry on, since a failure is counted by the probe's verdict, while new ones wait (flake fix).
    @ObservationIgnored private let isOnlySuspect: @MainActor () -> Bool
    /// Job runs and short store tasks; `settled()` waits for all of them.
    /// (+Removal, read only)
    @ObservationIgnored private(set) var tasks: [UUID: Task<Void, Never>] = [:]
    /// Job runs still unwinding, cancelled or not (run id → song id): these hold the concurrency slots.
    @ObservationIgnored private(set) var activeRuns: [UUID: String] = [:]   // (+CacheQuality, read only)
    /// Round 27 P (D280): the most pre-downloads (cache jobs) that may run at once while a converted song streams on
    /// mobile data (0: none start; nil: only `concurrent` applies). Any job ending pumps again, so the next one starts
    /// whether the last landed or failed. Setting it doesn't pump: the caller hands over the new plan next
    /// (`preDownload`, which pumps), so a loosened cap never starts the old plan's queued jobs (fix round 2, N1).
    @ObservationIgnored var cacheRunCap: Int?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var networkWatch: Task<Void, Never>?
    /// Covers to fetch once manual downloads may use the network.
    @ObservationIgnored var pendingCovers: [String] = []   // (+Removal)
    /// Round 28 O2 (D334): recorded artists' pictures to fetch (at 300 px), and the covers being fetched now (a prune
    /// keeps them).
    @ObservationIgnored var pendingArtistCovers: [String] = []   // (+Removal)
    @ObservationIgnored var coversInFlight: Set<String> = []   // (+Removal)
    /// Fix round 2 (SN6): covers waiting to be fetched, how many fetches run (at most `maxCoverFetches`), and the epoch
    /// a fetch belongs to (Remove all and sign-out start a new one).
    @ObservationIgnored var coverQueue: [(id: String, isArtist: Bool)] = []
    @ObservationIgnored var coversRunning = 0
    @ObservationIgnored var coverEpoch = 0
    /// Round 28 O1 fix round 2 (security SN4): each running cover fetch's task, by cover id.
    @ObservationIgnored var coverTaskKeys: [String: (key: UUID, isArtist: Bool)] = [:]
    /// Fix round 3 (SN9a): advanced by Remove all and sign-out; a downloaded flow's follow begun before it does nothing
    /// after it.
    @ObservationIgnored var followEpoch = 0
    /// Round 28 O2 (D334): an artist picture's address at 300 px (the app sets it; nil: none fetched).
    @ObservationIgnored var artistCoverURL: @MainActor (String) -> URL? = { _ in nil }
    /// Round 28 O2 (D331): bumped when page records (or the songs' snapshots) change, so offline pages reload.
    private(set) var recordsRevision = 0
    /// Round 28 O2 (D333): records asked for when a download started from a page, written once a song lands.
    @ObservationIgnored var parkedRecords: [PageRecord] = []
    @ObservationIgnored private var applyingParked = false
    @ObservationIgnored var savedPending: [PendingJob] = []   // (+Removal)
    /// `pending.json` is there but couldn't be read yet (before first unlock, an I/O error): it is never written over
    /// or removed until it has been read, and its downloads then join the ones asked for meanwhile.
    @ObservationIgnored var pendingUnread = false   // (+Removal)
    /// Removals made while `pending.json` was unread: they also apply to the downloads it holds.
    @ObservationIgnored var removalsWhileUnread: [Removal] = []   // (+Removal)
    /// Store writes refused with `notReady`, done once the store is ready.
    @ObservationIgnored var deferredRemovals: [Removal] = []   // (+Removal)
    @ObservationIgnored var deferredPlaylists: [DownloadedPlaylist] = []   // (+Removal)
    @ObservationIgnored private let notifications: NotificationCenter
    @ObservationIgnored private let storeRetryInterval: Duration
    @ObservationIgnored private var protectedDataWatch: Task<Void, Never>?
    @ObservationIgnored private var storeRetry: Task<Void, Never>?
    /// Nothing is scheduled until `start` has loaded the store (and, through `begin(after:)`, a sign-out's erase of
    /// this scope has finished).
    @ObservationIgnored private(set) var isStarted = false   // (+Removal, read only)
    /// AVFoundation's playable check `dropBadFile` re-checks a file with (tests inject a failing one).
    @ObservationIgnored var loadPlayableForCheck: @Sendable (URL) async throws -> Bool = DownloadManager.loadIsPlayable
    /// Pre-downloads that came back as something the store can't keep (`songId|quality`): not tried again.
    @ObservationIgnored private var invalidPreDownloads: Set<String> = []
    /// P1: holds the idle timer off while downloads run with Magpie open (+Activity).
    @ObservationIgnored var idleTimer = IdleTimerHold()
    @ObservationIgnored var keepAwakeWatch: Task<Void, Never>?
    /// Round 13 item 7 (+CacheQuality): the one cache replacement fetching, or held for its swap.
    @ObservationIgnored var cacheRefresh = CacheRefreshState()
    /// Round 29 E1 fix round 1 (task I4, D382): the library is busy (429) until its `Retry-After`: nothing that needs
    /// the network starts (downloads, pre-downloads, covers) until `libraryBusyEnded`. `onLibraryBusy` is told of a busy
    /// answer to a file (its seconds).
    @ObservationIgnored var isLibraryBusy: @MainActor () -> Bool = { false }
    @ObservationIgnored var onLibraryBusy: (@MainActor (Int) -> Void)?
    /// Whether playback holds a song now (the current one, or the engine's window): its cached file isn't swapped.
    @ObservationIgnored var isSongInUse: @MainActor (String) -> Bool = { _ in false }
    // Round 30 B
    /// Round 30 B (owner, 2026-11-30): the clock a run's quiet start is measured with (tests move it on) (D403).
    @ObservationIgnored var quietClock: @MainActor () -> ContinuousClock.Instant = { .now }
    /// Round 30 B (D403): when each running job's run started (+Concurrency); bumped `quietTick` re-reads Downloading now.
    @ObservationIgnored var runStarts: [UUID: ContinuousClock.Instant] = [:]
    var quietTick = 0
    /// Round 30 B fix round 1 (I1): running jobs that claimed a task the system kept: never drained.
    @ObservationIgnored var claimedRuns: Set<UUID> = []
    // Round 30 B end

    /// A removal the store refused with `notReady`: `reason` off `songIds` (nil: every song).
    struct Removal: Equatable {
        var reason: DownloadReason
        var songIds: [String]?
    }

    init(store: AudioStore, fetcher: any AudioFetching, network: any NetworkStatusProviding,
         preferences: @escaping @MainActor () -> DownloadPreferences,
         url: @escaping @MainActor (Song, StreamQuality) -> URL?,
         coverURL: @escaping @MainActor (String) -> URL?,
         limitBytes: @escaping (DownloadPreferences) -> Int64? = { $0.downloadsLimit.bytes },
         isOffline: @escaping @MainActor () -> Bool = { false },
         isOnlySuspect: @escaping @MainActor () -> Bool = { false },
         notifications: NotificationCenter = .default, storeRetryInterval: Duration = .seconds(30),
         backgroundFetcher: (any ResumableAudioFetching)? = nil) {
        self.store = store
        self.fetcher = fetcher
        self.backgroundFetcher = backgroundFetcher
        self.network = network
        self.preferences = preferences
        self.streamURL = url
        self.coverArtURL = coverURL
        self.limitBytes = limitBytes
        self.isOffline = isOffline
        self.isOnlySuspect = isOnlySuspect
        self.notifications = notifications
        self.storeRetryInterval = storeRetryInterval
    }

    deinit {
        networkWatch?.cancel()
        protectedDataWatch?.cancel()
        storeRetry?.cancel()
        keepAwakeWatch?.cancel()
    }

    /// Loads the store, mirrors its files and queues the manual downloads left from the last run.
    func start() async {
        await store.load()
        sweepCacheSwapDirectory()   // round 13 item 7: copies held when Magpie last stopped
        await refresh()
        loadPending()
        await reconcilePartials()   // R1: what the system kept across a relaunch, and partials no job wants
        networkWatch?.cancel()
        networkWatch = Task { [weak self, network] in
            let statuses = Observations { @MainActor in network.status }
            for await _ in statuses {
                guard let self else { return }
                self.networkChanged()
            }
        }
        protectedDataWatch?.cancel()
        protectedDataWatch = Task { [weak self, notifications] in
            for await _ in notifications.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification) {
                await self?.protectedDataBecameAvailable()
            }
        }
        isStarted = true
        watchKeepAwake()
        savePending()   // downloads asked for before the start
        await resumeStoreWork()   // what was asked for before the start: playlists, covers, jobs
    }

    /// `start`, in the background once `previous` (a sign-out's erase of this scope) has finished. `settled()`
    /// waits for it; `cancelAll` before then means it never starts.
    func begin(after previous: Task<Void, Never>?) {
        track { [weak self] gen in
            await previous?.value
            guard let self, self.isLive(gen) else { return }
            await self.start()
        }
    }

    /// The phone was unlocked for the first time since boot: the store can read its files now.
    func protectedDataBecameAvailable() async {
        await store.protectedDataDidBecomeAvailable()
        await resumeStoreWork()
    }

    // MARK: - Requests

    func download(_ songs: [Song], reason: DownloadReason, playlist: DownloadedPlaylist? = nil, coverArtId: String? = nil) {
        if let playlist {
            if isStarted {
                track { [weak self] gen in await self?.savePlaylist(playlist, gen) }
            } else {
                deferredPlaylists.removeAll { $0.id == playlist.id }
                deferredPlaylists.append(playlist)   // saved once the store has loaded (`start`)
            }
        }
        if let coverArtId, !pendingCovers.contains(coverArtId) { pendingCovers.append(coverArtId) }
        // Round 28 O2 (D334): a song downloaded on its own, as a favourite or with a playlist (a flow kept in step
        // included, fix round 1 I2) saves the cover its rows show, each distinct cover once; an album's songs show the
        // album's, saved once above.
        let ownCovers: Bool = switch reason {
        case .song, .favourites, .playlist: true
        default: false
        }
        if ownCovers {
            var queued = Set(pendingCovers)
            for id in songs.compactMap(\.coverArtId) where queued.insert(id).inserted { pendingCovers.append(id) }
        }
        let quality = preferences().normalised().quality
        // A song already stored still gets a job: it gains the reason without using the network.
        for song in songs {
            failed.removeAll { $0.songId == song.id && $0.kind == .download(reason) }
            guard !jobs.contains(where: { $0.songId == song.id && $0.kind == .download(reason) }) else { continue }
            var metadata = AudioMetadata(song)
            switch reason {
            case .album, .artist:   // R4: an artist's download is asked for one album at a time
                metadata.albumCoverArtId = coverArtId   // its saved cover, for offline (I2)
                metadata.albumSongCount = songs.count   // P1: the artist list's mark knows when it's whole
            default: break
            }
            jobs.append(Job(kind: .download(reason), metadata: metadata, quality: quality, playlistId: playlist?.id))
        }
        savePending()
        fetchCovers()
        pump()
    }

    /// Upcoming songs into the cache at the current network's quality; songs already stored are skipped. This is the
    /// whole plan: a pre-download still queued (not started) for a song no longer in it is dropped.
    func preDownload(_ songs: [Song], quality: StreamQuality) {
        let planned = Set(songs.map(\.id))
        jobs.removeAll { $0.kind == .cache && !$0.isRunning && !planned.contains($0.songId) }
        for song in songs where kinds[song.id] == nil && !jobs.contains(where: { $0.songId == song.id })
            && !invalidPreDownloads.contains(Self.key(song.id, quality)) {
            jobs.append(Job(kind: .cache, metadata: AudioMetadata(song), quality: quality))
        }
        prunePartials()
        pump()
    }

    /// The song's file failed to decode: checked again first (the store's own size check, and AVFoundation opening
    /// it); a file that passes is kept (the song streams this session). One that fails leaves the store: a download is
    /// fetched again with every reason it had (a playlist's included); a cached song just goes.
    func dropBadFile(songId: String) {
        track { [weak self, store, load = loadPlayableForCheck] gen in
            guard await store.isReady(), let entry = await store.entry(songId: songId),
                  let file = await store.localFiles()[songId] else { return }
            guard !(await Self.isPlayableFile(file, load: load)) else { return }   // it opens: a failure that passed
            guard let self, self.isLive(gen) else { return }
            do {
                if entry.kind == .cache {
                    try await store.removeCache(songIds: [songId])
                } else {
                    for reason in entry.reasons { try await store.removeReason(reason, songIds: [songId]) }
                }
            } catch {
                Log.logger("downloads").error("bad file removal failed: \(Log.category(of: error), privacy: .public)")
                return
            }
            guard self.isLive(gen) else { return }
            await self.refresh()
            guard entry.kind == .download else { return }
            let quality = self.preferences().normalised().quality
            for reason in entry.reasons.sorted(by: { "\($0)" < "\($1)" })
            where !self.jobs.contains(where: { $0.songId == songId && $0.kind == .download(reason) }) {
                let playlistId: String? = if case let .playlist(id) = reason { id } else { nil }
                self.jobs.append(Job(kind: .download(reason), metadata: entry.metadata, quality: quality,
                                     playlistId: playlistId))
            }
            self.savePending()
            await self.pruneCovers()   // fix round 1 (task M2): every removal path prunes, after the jobs that keep covers
            self.pump()
        }
    }

    /// A stored file the store would take (not empty) and AVFoundation can open as playable audio. A file that can't
    /// be read right now (before first unlock), or whose load fails with anything but a format or decode error, counts
    /// as playable: nothing is dropped for a failure that may pass. `load` is AVFoundation's check (tests inject one).
    nonisolated static func isPlayableFile(
        _ url: URL,
        load: @Sendable (URL) async throws -> Bool = DownloadManager.loadIsPlayable
    ) async -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return false }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return true }
        let head = try? handle.read(upToCount: 16)
        try? handle.close()
        guard head?.isEmpty == false else { return true }
        do {
            return try await load(url)
        } catch {
            return !AVQueueEngine.isUndecodable(error)
        }
    }

    /// AVFoundation's answer to whether the file opens as playable audio.
    nonisolated static let loadIsPlayable: @Sendable (URL) async throws -> Bool = {
        try await AVURLAsset(url: $0).load(.isPlayable)
    }

    /// "Re-download in this format": each stored song is fetched again and swapped in by `AudioStore.replace`.
    func redownload(songIds: [String], quality: StreamQuality) {
        track { [weak self, store] gen in
            for id in songIds {
                guard let entry = await store.entry(songId: id), let self, self.isLive(gen) else { continue }
                guard !self.jobs.contains(where: { $0.songId == id && $0.kind == .replace }) else { continue }
                self.jobs.append(Job(kind: .replace, metadata: entry.metadata, quality: quality))
            }
            self?.pump()
        }
    }

    private func savePlaylist(_ playlist: DownloadedPlaylist, _ gen: Int) async {
        guard isLive(gen) else { return }
        do {
            try await store.savePlaylist(playlist)
            await refresh()   // P1: the playlist's mark counts over its snapshot
        } catch {
            deferredPlaylists.removeAll { $0.id == playlist.id }
            deferredPlaylists.append(playlist)
            blockedOnStore()
        }
    }

    /// Something was refused with `notReady`: try again after `storeRetryInterval` (protected data arriving
    /// resumes sooner).
    func blockedOnStore() {
        guard storeRetry == nil else { return }
        storeRetry = Task { [weak self, storeRetryInterval] in
            try? await Task.sleep(for: storeRetryInterval)
            guard !Task.isCancelled else { return }
            self?.storeRetry = nil
            await self?.resumeStoreWork()
        }
    }

    /// Runs what the store refused, now that it may be ready; anything still refused waits for the next retry.
    private func resumeStoreWork() async {
        if pendingUnread { savePending() }   // reads pending.json first, now that it may be readable
        let gen = generation
        let removals = deferredRemovals, playlists = deferredPlaylists
        deferredRemovals = []; deferredPlaylists = []
        for removal in removals { await applyRemoval(removal) }
        if !removals.isEmpty { await pruneCovers() }   // fix round 1 (task M2)
        for playlist in playlists { await savePlaylist(playlist, gen) }
        for i in jobs.indices where jobs[i].state == .blocked { jobs[i].state = .queued }
        await refresh()
        fetchCovers()
        pump()
    }

    /// The store refused this job's write: it waits (it hasn't failed) and runs again once the store is ready.
    private func block(_ id: UUID) {
        if let i = jobs.firstIndex(where: { $0.id == id }) {
            jobs[i].state = .blocked
            jobs[i].needsNetwork = true
        }
        blockedOnStore()
    }

    /// How many connection failures, with the server answering each time, make a download "Couldn't download".
    static let maxConnectionAttempts = 3

    /// The server answered the probe after connection failures: those were real attempts (a song that times out on
    /// a server that answers). The third makes the download "Couldn't download"; the others go again now.
    func serverAnswered() {
        for i in jobs.indices where jobs[i].awaitingVerdict {
            jobs[i].awaitingVerdict = false
            jobs[i].connectionAttempts += 1
        }
        let spent = jobs.filter { $0.connectionAttempts >= Self.maxConnectionAttempts && !$0.isRunning }
        jobs.removeAll { job in spent.contains { $0.id == job.id } }
        failed += spent
        savePending()
        networkChanged()
    }

    /// Some download failed to connect and waits for a probe's verdict.
    var hasAwaitingVerdict: Bool { jobs.contains { $0.awaitingVerdict } }

    /// The probe after connection failures failed too: the server dropped, so those failures don't count.
    func serverDropConfirmed() {
        for i in jobs.indices { jobs[i].awaitingVerdict = false }
    }

    /// Queues again what waits for Wi-Fi, what failed and what "Downloads are full" stopped.
    func retryWaiting() {
        requeueStoppedByFull()
        for var job in failed {
            job.state = .queued
            job.needsNetwork = true
            job.connectionAttempts = 0
            jobs.append(job)
        }
        failed = []
        for i in jobs.indices where jobs[i].state == .waiting { jobs[i].state = .queued }
        savePending()
        fetchCovers()
        pump()
    }

    /// Stops everything (sign-out): fetches are cancelled, nothing queued is kept, and work still unwinding drops
    /// its result.
    func cancelAll() {
        generation += 1
        dropCacheRefresh()
        for task in tasks.values { task.cancel() }
        jobs = []
        stoppedByFull = []
        failed = []
        dropCoverFetches()   // Round 28 O2 (fix rounds 1 and 2: security L2, SN6)
        followEpoch &+= 1   // fix round 3 (SN9a)
        parkedRecords = []
        deferredRemovals = []
        deferredPlaylists = []
        storeRetry?.cancel()
        storeRetry = nil
        discardUnreadPending()
        savePending()
        prunePartials()   // R1: nothing kept part-way survives a sign-out
        releaseKeepAwake()
    }

    /// Sign-out: once this returns nothing is left that could write into the store, so the scope can be erased.
    func cancelAllAndSettle() async {
        cancelAll()
        await settled()
    }

    // MARK: - Status

    func status(for songIds: [String]) -> DownloadStatus {
        guard !songIds.isEmpty else { return .none }
        let ids = Set(songIds)
        let done = songIds.filter { kinds[$0] == .download }.count
        if done == songIds.count { return .downloaded }
        if stoppedByFull.contains(where: { ids.contains($0.songId) }) { return .full }
        let active = jobs.filter { $0.isManual && ids.contains($0.songId) }
        if active.contains(where: { $0.state == .waiting }) { return waitingStatus }
        if !active.isEmpty { return .downloading(done: done, total: songIds.count) }
        if failed.contains(where: { ids.contains($0.songId) }) { return .failed }
        return .none
    }

    /// An album's or playlist's status: only songs and jobs carrying `reason` count, so its "Remove download" is
    /// never a no-op. Songs on the phone for other reasons show as "Download" (see `onPhoneForOtherReasons`).
    func status(for songIds: [String], reason: DownloadReason) -> DownloadStatus {
        guard !songIds.isEmpty else { return .none }
        let ids = Set(songIds)
        func mine(_ job: Job) -> Bool { job.kind == .download(reason) && ids.contains(job.songId) }
        let done = songIds.filter { reasons[$0]?.contains(reason) == true }.count
        if done == songIds.count { return .downloaded }
        if stoppedByFull.contains(where: mine) { return .full }
        let active = jobs.filter(mine)
        if active.contains(where: { $0.state == .waiting }) { return waitingStatus }
        if !active.isEmpty { return .downloading(done: done, total: songIds.count) }
        if failed.contains(where: mine) { return .failed }
        if done > 0 { return .partial(done: done, total: songIds.count) }   // e.g. a song removed on its own
        return .none
    }

    /// R4: an artist's "Download all songs", over every song kept or asked for with `.artist(artistId)`.
    func artistStatus(_ artistId: String) -> DownloadStatus {
        let reason = DownloadReason.artist(artistId)
        func mine(_ job: Job) -> Bool { job.kind == .download(reason) }
        let done = reasons.values.count { $0.contains(reason) }
        if stoppedByFull.contains(where: mine) { return .full }
        let active = jobs.filter(mine)
        if active.contains(where: { $0.state == .waiting }) { return waitingStatus }
        if !active.isEmpty { return .downloading(done: done, total: done + active.count) }
        if failed.contains(where: mine) { return .failed }
        return done > 0 ? .downloaded : .none
    }

    /// Why manual downloads wait: for the server while offline (ruling b), for Wi-Fi otherwise.
    var waitingStatus: DownloadStatus { isOffline() ? .waitingForConnection : .waitingForWiFi }

    /// The download preferences as they are now (normalised).
    var preferencesNow: DownloadPreferences { preferences().normalised() }

    /// How many of `songIds` are downloaded for some reason other than `reason`.
    func onPhoneForOtherReasons(_ songIds: [String], reason: DownloadReason) -> Int {
        songIds.filter { kinds[$0] == .download && reasons[$0]?.contains(reason) != true }.count
    }

    /// Whether a stored song is a download or a cached copy (nil: not on the phone).
    func kind(of songId: String) -> AudioKind? { kinds[songId] }

    /// Why a song is kept (empty when it isn't downloaded).
    func reasons(for songId: String) -> Set<DownloadReason> { reasons[songId] ?? [] }

    /// Returns once every queued job has finished, failed or is waiting, and no task is left running.
    func settled() async {
        while let task = tasks.values.first { await task.value }
    }

    // MARK: - Scheduling

    var pendingURL: URL { storeDirectory.appending(path: Self.pendingName) }

    static func isAudio(_ mimeType: String?) -> Bool {
        guard let mime = mimeType?.lowercased() else { return false }
        return mime.hasPrefix("audio/") || mime == "application/octet-stream"
    }

    private static func key(_ songId: String, _ quality: StreamQuality) -> String { songId + "|" + quality.rawValue }

    static func isImage(_ mimeType: String?) -> Bool { mimeType?.lowercased().hasPrefix("image/") == true }

    func isLive(_ gen: Int) -> Bool { gen == generation }   // (+CacheQuality)

    /// Whether manual downloads may use the network right now (never offline).
    func manualAllowed(_ prefs: DownloadPreferences) -> Bool {   // (+CacheQuality)
        let status = network.status
        return status.isConnected && !isOffline() && (!status.isCellular || prefs.overMobileData)
    }

    /// The network itself allows manual downloads (connected; mobile data only when allowed).
    private func networkAllowsManual(_ prefs: DownloadPreferences) -> Bool {
        let status = network.status
        return status.isConnected && (!status.isCellular || prefs.overMobileData)
    }

    /// The network or offline mode changed: what waits goes if it may now, and manual work that may not waits.
    func networkChanged() {
        let prefs = preferences().normalised()
        stopCacheRefreshIfNotAllowed()   // round 13 item 7: no replacement on mobile data when downloads may not
        if manualAllowed(prefs) {
            // A download that failed to connect waits for the probe's verdict (`serverAnswered`/`serverDropConfirmed`):
            // sent again before it, its next failure wouldn't count as an attempt (flake: fetched past the limit).
            for i in jobs.indices where jobs[i].state == .waiting && !jobs[i].awaitingVerdict { jobs[i].state = .queued }
            fetchCovers()
        } else if !(networkAllowsManual(prefs) && isOnlySuspect()) {
            for i in jobs.indices where jobs[i].isManual && jobs[i].needsNetwork {
                guard case let .running(run) = jobs[i].state else { continue }
                jobs[i].state = .waiting
                tasks[run]?.cancel()
            }
        }
        if isOffline() { cancelCoverFetchesOffline() }   // Round 28 O1 fix round 2 (security SN4)
        if isOffline() {   // Task 14: pre-downloads still fetching stop (one whose bytes are here is stored)
            for job in jobs where job.kind == .cache && job.needsNetwork {
                if case let .running(run) = job.state { tasks[run]?.cancel() }
            }
            jobs.removeAll { $0.kind == .cache && $0.needsNetwork }
        }
        pump()
    }

    /// Starts queued jobs while there's room; manual ones that may not use the network wait instead. A song
    /// already in the store needs no network, so its job never waits. One run per song at a time.
    func pump() {
        guard isStarted else { return }
        let prefs = preferences().normalised()
        let allowed = manualAllowed(prefs)
        // Round 30 B (D402): kept tasks hold slots until claimed; anything above the cap with no byte goes back.
        let cap = runCap(prefs)
        var unclaimed = unclaimedKeptKeys(prefs)
        drainExcess(cap: cap, unclaimed: unclaimed.count)
        // Round 30 B end
        var cacheRunning = jobs.filter { $0.kind == .cache && $0.isRunning }.count   // R27 P (D280)
        // Round 30 B (D402): a job whose task the system kept goes first: claiming it adds no request.
        let order = unclaimed.isEmpty ? Array(jobs.indices)
            : jobs.indices.filter { unclaimed.contains(fetchJob(jobs[$0]).key) }
                + jobs.indices.filter { !unclaimed.contains(fetchJob(jobs[$0]).key) }
        for i in order {
            guard jobs[i].state == .queued else { continue }
            if jobs[i].kind == .cache, let cap = cacheRunCap, cacheRunning >= cap { continue }
            let needsNetwork = jobs[i].kind == .replace || kinds[jobs[i].songId] == nil
            if jobs[i].isManual, needsNetwork, !allowed { jobs[i].state = .waiting; continue }
            if needsNetwork, isHeld || isLibraryBusy() { continue }   // P1: paused, or in the background; R29 E1: busy
            let claims = needsNetwork && unclaimed.contains(fetchJob(jobs[i]).key)   // Round 30 B (D402)
            guard claims || activeRuns.count + unclaimed.count < cap else { continue }
            let songId = jobs[i].songId
            guard !activeRuns.values.contains(songId) else { continue }
            let run = UUID(), id = jobs[i].id
            if claims {
                unclaimed.remove(fetchJob(jobs[i]).key)
                claimedRuns.insert(id)   // fix round 1 (I1)
            }
            jobs[i].state = .running(run)
            if jobs[i].kind == .cache { cacheRunning += 1 }
            jobs[i].needsNetwork = needsNetwork
            activeRuns[run] = songId
            if needsNetwork { noteRunStarted(id) }   // Round 30 B (D403)
            tasks[run] = Task { [weak self] in
                await self?.perform(id: id, run: run)
                self?.progress[id] = nil
                self?.runStarts[id] = nil   // Round 30 B (D403): a later run can't start before this one unwound
                self?.claimedRuns.remove(id)
                self?.notePartial(id)
                self?.taskEnded(run)
            }
        }
    }

    /// Returns the task's key in `tasks` (+CacheQuality cancels its fetch by it).
    @discardableResult
    func track(_ operation: @escaping @MainActor (_ generation: Int) async -> Void) -> UUID {
        let key = UUID(), gen = generation
        tasks[key] = Task { [weak self] in
            await operation(gen)
            self?.taskEnded(key)
        }
        return key
    }

    private func taskEnded(_ key: UUID) {
        tasks[key] = nil
        activeRuns[key] = nil
        pump()
    }

    private func job(_ id: UUID) -> Job? { jobs.first { $0.id == id } }

    /// False once the job was removed, cancelled or sent back to wait: its result is then thrown away.
    func isCurrent(_ id: UUID, _ run: UUID) -> Bool { job(id)?.state == .running(run) }

    private func perform(id: UUID, run: UUID) async {
        guard let job = job(id) else { return }
        let gen = generation
        let prefs = preferences().normalised()
        // Removals and playlists the store refused while locked go first, before this job writes anything.
        if !deferredRemovals.isEmpty || !deferredPlaylists.isEmpty, await store.isReady() {
            guard isLive(gen) else { return }
            await resumeStoreWork()
            guard isLive(gen), isCurrent(id, run) else { return }
        }

        // Already stored: a download only gains its reason (a cached song becomes a download, within the limit).
        // Round 30 B fix round 1 (I3, D405): a cached copy at another quality is kept as the download at once (cache
        // upkeep can't take it), and the download quality is fetched afterwards as a replacement.
        if job.kind != .replace, let entry = await store.entry(songId: job.songId) {
            let upgrade = Self.isNewVersion(job.kind, of: entry, quality: job.quality)
            guard isLive(gen), isCurrent(id, run) else { return }
            if case let .download(reason) = job.kind {
                do {
                    try await store.promote(songId: job.songId, reason: reason, downloadsLimit: limitBytes(prefs),
                                            albumCoverArtId: job.metadata.albumCoverArtId,
                                            albumSongCount: job.metadata.albumSongCount)
                } catch AudioStoreError.downloadsFull {
                    if isLive(gen) { stopForFull(id) }
                    return
                } catch AudioStoreError.notReady {
                    if isLive(gen) { block(id) }
                    return
                } catch {
                    if isLive(gen) { fail(id, error) }   // evicted in between
                    return
                }
                guard isLive(gen) else { return }
                await undoIfRemoved(id, reason, job.songId, gen)
                await refresh()
                if upgrade { queueUpgrade(job) }   // Round 30 B fix round 1 (I3)
            }
            complete(id)
            return
        }
        // Round 30 B fix round 2 (R2): a replacement whose song has left the phone meanwhile ends here: no fetch, and
        // it doesn't fail.
        if job.kind == .replace, await store.entry(songId: job.songId) == nil {
            guard isLive(gen), isCurrent(id, run) else { return }
            complete(id)
            return
        }
        // Round 30 B fix round 1 (M5): the scheduler thought the song was on the phone, but it went meanwhile: this
        // run needs the network after all, so it goes only where a fetch may (otherwise it waits its turn again).
        if !job.needsNetwork, let i = jobs.firstIndex(where: { $0.id == id }) {
            if (job.isManual && !manualAllowed(prefs)) || isHeld || isLibraryBusy() {
                jobs[i].state = job.isManual && !manualAllowed(prefs) ? .waiting : .queued
                await refresh()   // fix round 2 (m2): the mirrors catch up before the scheduler looks again
                return
            }
            jobs[i].needsNetwork = true
        }

        // Don't spend the bandwidth on a song the store can't take yet.
        guard await store.isReady() else {
            if isLive(gen), isCurrent(id, run) { block(id) }
            return
        }
        guard isLive(gen), isCurrent(id, run) else { return }
        guard let source = streamURL(job.metadata.song, job.quality) else { fail(id, URLError(.badURL)); return }
        let fetched: (file: URL, mimeType: String?)
        let allowsCellular = !job.isManual || prefs.overMobileData
        let report: FetchProgress = { [weak self] received, expected in
            Task { @MainActor in self?.noteProgress(id, run, received: received, expected: expected) }
        }
        do {
            if prefs.downloadInBackground, let backgroundFetcher {   // R1: goes on with Magpie closed
                fetched = try await backgroundFetcher.fetch(source, job: fetchJob(job), allowsCellular: allowsCellular,
                                                            progress: report)
            } else {
                fetched = try await fetcher.fetch(source, allowsCellular: allowsCellular, progress: report)
            }
        } catch {
            guard isLive(gen), isCurrent(id, run) else { return }   // sent back to wait, removed or signed out
            fail(id, error)
            return
        }
        // No partial, unwanted or non-audio file reaches the store.
        guard isLive(gen), isCurrent(id, run) else { discard(fetched.file); return }
        guard Self.isAudio(fetched.mimeType),
              let ext = AudioStore.fileExtension(quality: job.quality, suffix: job.metadata.suffix,
                                                 mimeType: fetched.mimeType) else {
            discard(fetched.file)
            fail(id, DownloadError.unexpectedContent)
            return
        }
        setNeedsNetwork(id, false)   // the bytes are here: a network flip no longer stops this job
        storing += 1
        defer { storing -= 1 }
        #if DEBUG
        if let beforeStoreForTesting { await beforeStoreForTesting(job.songId) }
        #endif
        do {
            switch job.kind {
            case let .download(reason):
                // Round 30 B (D405): over a cached copy at another quality, stored first; the old audio goes once
                // playback lets go of it.
                let swap = try await store.replaceCacheWithDownload(
                    fetched.file, metadata: job.metadata, quality: job.quality, reason: reason, fileExtension: ext,
                    downloadsLimit: limitBytes(prefs))
                if isLive(gen), let old = swap?.oldFileName { releaseOldFile(old, of: job.songId) }
            case .cache:
                try await store.add(fetched.file, metadata: job.metadata, quality: job.quality, kind: .cache,
                                    reason: nil, fileExtension: ext, downloadsLimit: nil)
            case .replace:
                // Round 30 B fix round 1 (I3): the old file goes once playback lets go of it, never under the player.
                let swap = try await store.replaceKeepingOldAudio(songId: job.songId, with: fetched.file,
                                                                  quality: job.quality, fileExtension: ext,
                                                                  downloadsLimit: limitBytes(prefs))
                if isLive(gen), let old = swap.oldFileName { releaseOldFile(old, of: job.songId) }
            }
        } catch AudioStoreError.downloadsFull {
            if isLive(gen) { stopForFull(id) }
            return
        } catch AudioStoreError.notReady {
            if isLive(gen) { block(id) }
            return
        } catch {
            if isLive(gen) { fail(id, error) }
            return
        }
        guard isLive(gen) else { return }
        if case let .download(reason) = job.kind { await undoIfRemoved(id, reason, job.songId, gen) }
        await refresh()
        complete(id)
    }

    /// `remove(reason)` dropped this job while its song was being written: take the reason back off this song,
    /// unless the song has been asked for again with the same reason since.
    private func undoIfRemoved(_ id: UUID, _ reason: DownloadReason, _ songId: String, _ gen: Int) async {
        guard job(id) == nil, isLive(gen),
              !jobs.contains(where: { $0.songId == songId && $0.kind == .download(reason) }) else { return }
        _ = try? await store.removeReason(reason, songIds: [songId])   // the store just took a write: it is ready
        await pruneCovers()   // fix round 1 (task M2)
    }

    private func setNeedsNetwork(_ id: UUID, _ value: Bool) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].needsNetwork = value
    }

    private func discard(_ file: URL) { try? FileManager.default.removeItem(at: file) }

    private func complete(_ id: UUID) {
        jobs.removeAll { $0.id == id }
        savePending()
    }

    /// A manual job that failed shows "Couldn't download" until it's retried or removed; a pre-download just ends.
    private func fail(_ id: UUID, _ error: Error) {
        Log.logger("downloads").error("download failed: \(Log.category(of: error), privacy: .public)")
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        // Round 29 E1 fix round 1 (task I4, D382): busy is an answer, never "Couldn't download": the job waits its turn.
        if let seconds = Self.busySeconds(error) {
            jobs[i].state = .queued
            jobs[i].needsNetwork = true
            onLibraryBusy?(seconds)
            return
        }
        if jobs[i].isManual, AppModel.isConnectionError(error) {
            // Maybe the server dropped (I3): it waits while the app probes the server. A drop it confirms costs
            // nothing; a server that answers makes this a real attempt (`serverAnswered`).
            jobs[i].state = .waiting
            jobs[i].needsNetwork = true
            jobs[i].awaitingVerdict = true
            onUnreachable?()
            return
        }
        let job = jobs.remove(at: i)
        if job.isManual {
            failed.append(job)
        } else if error as? AudioStoreError == .invalidFile || error as? DownloadError == .unexpectedContent {
            invalidPreDownloads.insert(Self.key(job.songId, job.quality))
        }
        savePending()
    }

    /// Round 29 E1 fix round 1 (task I4): a fetch the library answered 429: its wait in seconds (60 when the background
    /// session's answer carries no `Retry-After`).
    nonisolated static func busySeconds(_ error: Error) -> Int? {
        if let busy = error as? AudioFetchBusy { return busy.retryAfter }
        if case BackgroundAudioFetcher.FetchError.status(429)? = error as? BackgroundAudioFetcher.FetchError { return 60 }
        return nil
    }

    /// Round 29 E1 fix round 1 (task I4): the busy spell is over: what waited goes.
    func libraryBusyEnded() {
        pump()
        fetchCovers()
    }

    /// "Downloads are full": this job and every queued manual one stop; what already arrived stays.
    private func stopForFull(_ id: UUID) {
        let stopped = jobs.filter { $0.id == id || ($0.isManual && !$0.isRunning) }
        jobs.removeAll { job in stopped.contains { $0.id == job.id } }
        stoppedByFull += stopped
        savePending()
    }

    /// Covers wait while paused or in the background too (P1, review M1). Round 28 O2: and offline, never fetched
    /// (`manualAllowed`); recorded artists' pictures at 300 px (D334).
    func fetchCovers() {
        let prefs = preferences().normalised()
        guard isStarted, !pendingCovers.isEmpty || !pendingArtistCovers.isEmpty || !coverQueue.isEmpty,
              manualAllowed(prefs), !isHeld else { return }
        // Fix round 2 (SN6): queued, at most `maxCoverFetches` at a time.
        var queued = Set(coverQueue.map(\.id)).union(coversInFlight)
        for id in pendingCovers where queued.insert(id).inserted { coverQueue.append((id, false)) }
        for id in pendingArtistCovers where queued.insert(id).inserted { coverQueue.append((id, true)) }
        pendingCovers = []
        pendingArtistCovers = []
        pumpCovers()
    }

    /// Starts queued cover fetches while fewer than `maxCoverFetches` run and manual downloads may use the network.
    /// Fix round 2 (SN6): each fetch belongs to the current `coverEpoch`; Remove all (or sign-out) starts a new one, and
    /// a fetch of an earlier one saves nothing.
    private func pumpCovers() {
        let prefs = preferences().normalised()
        while coversRunning < Self.maxCoverFetches, !coverQueue.isEmpty, manualAllowed(prefs), !isHeld, !isLibraryBusy() {
            let (id, isArtist) = coverQueue.removeFirst()
            guard let url = isArtist ? artistCoverURL(id) : coverArtURL(id) else { continue }
            coversInFlight.insert(id)
            coversRunning += 1
            let epoch = coverEpoch
            coverTaskKeys[id] = (track { [weak self, store, fetcher] gen in
                defer {
                    if let self, self.isLive(gen), self.coverEpoch == epoch {
                        self.coversInFlight.remove(id)
                        self.coversRunning -= 1
                        self.coverTaskKeys[id] = nil
                        self.pumpCovers()
                    }
                }
                guard await store.coverURL(coverArtId: id) == nil else { return }
                do {
                    let fetched = try await fetcher.fetch(url, allowsCellular: prefs.overMobileData)
                    defer { try? FileManager.default.removeItem(at: fetched.file) }
                    guard self?.isLive(gen) == true, self?.coverEpoch == epoch else { return }
                    guard Self.isImage(fetched.mimeType) else { throw DownloadError.unexpectedContent }
                    // Fix round 1 (security L1): a "cover" over 5 MB is refused, sized before it is read.
                    let size = (try? fetched.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int.max
                    guard size <= Self.maxCoverBytes else { throw DownloadError.unexpectedContent }
                    let data = try Data(contentsOf: fetched.file)
                    guard self?.isLive(gen) == true, self?.coverEpoch == epoch else { return }   // SN6: still wanted
                    try await store.saveCover(data, coverArtId: id)
                } catch let busy as AudioFetchBusy {   // Round 29 E1 fix round 1 (I4): asked again after the wait
                    if self?.isLive(gen) == true, self?.coverEpoch == epoch {
                        if isArtist { self?.pendingArtistCovers.append(id) } else { self?.pendingCovers.append(id) }
                        self?.onLibraryBusy?(busy.retryAfter)
                    }
                } catch AudioStoreError.notReady {
                    if self?.isLive(gen) == true, self?.coverEpoch == epoch, self?.pendingCovers.contains(id) == false,
                       self?.pendingArtistCovers.contains(id) == false {
                        if isArtist { self?.pendingArtistCovers.append(id) } else { self?.pendingCovers.append(id) }
                        self?.blockedOnStore()
                    }
                } catch {
                    // A missing cover never fails the download.
                    Log.logger("downloads").error("cover failed: \(Log.category(of: error), privacy: .public)")
                }
            }, isArtist)
        }
    }

    /// Round 28 O1 fix round 2 (security SN4): going offline cancels the cover fetches under way (a new `coverEpoch`, so
    /// nothing of theirs is saved); they and the queued ones are asked again once manual downloads may run.
    func cancelCoverFetchesOffline() {
        guard !coverTaskKeys.isEmpty || !coverQueue.isEmpty else { return }
        let running = coverTaskKeys
        coverEpoch &+= 1
        for (id, run) in running {
            tasks[run.key]?.cancel()
            if run.isArtist { pendingArtistCovers.append(id) } else { pendingCovers.append(id) }
        }
        for (id, isArtist) in coverQueue {
            if isArtist { pendingArtistCovers.append(id) } else { pendingCovers.append(id) }
        }
        coverTaskKeys = [:]
        coverQueue = []
        coversRunning = 0
        coversInFlight = []
    }

    /// Fix round 2 (SN6): every queued and running cover fetch is dropped (Remove all, sign-out).
    func dropCoverFetches() {
        coverTaskKeys = [:]   // Round 28 O1 fix round 2 (SN4)
        coverEpoch &+= 1
        coverQueue = []
        coversRunning = 0
        coversInFlight = []
        pendingCovers = []
        pendingArtistCovers = []
    }

    // MARK: - Mirrors and persistence

    func refresh() async {
        let entries = await store.entries()
        let files = await store.localFiles()
        let playlists = await store.playlists()
        let index = DownloadIndex(entries: entries, playlists: playlists)
        if index != self.index { self.index = index }
        kinds = Dictionary(uniqueKeysWithValues: entries.map { ($0.songId, $0.kind) })
        reasons = Dictionary(uniqueKeysWithValues: entries.map { ($0.songId, $0.reasons) })
        let qualities = Dictionary(entries.map { ($0.songId, $0.quality) }, uniquingKeysWith: { a, _ in a })
        if qualities != localQualities { localQualities = qualities }
        if files != localFiles {
            localFiles = files
            onLocalFilesChanged?()
        }
        await applyParkedRecords()   // Round 28 O2: a page's record once its first song has landed (D333)
    }

    // MARK: - Round 28 O2: page records (D331–D334)

    /// A page record as the app asks for it, with the page's songs (whose snapshots it refreshes, D332).
    enum PageRecord {
        case album(OfflineRecords.AlbumRecord, songs: [Song], albumArtist: String, albumArtistId: String?)
        case artist(OfflineRecords.ArtistRecord)
        case playlist(DownloadedPlaylist, songs: [Song])

        var key: String {
            switch self {
            case .album(let r, _, _, _): "album|" + r.id
            case .artist(let r): "artist|" + r.id
            case .playlist(let r, _): "playlist|" + r.id
            }
        }

        var songs: [Song] {
            switch self {
            case .album(_, let songs, _, _), .playlist(_, let songs): songs
            case .artist: []
            }
        }
    }

    /// The most records parked at once (the oldest go first).
    static let maxParkedRecords = 20

    /// Writes `record` (refreshing the page's downloaded songs first) while `isCurrent` holds (signed in to this
    /// scope, online). A page with nothing on the phone yet but songs queued to download is parked until one lands.
    func applyRecord(_ record: PageRecord, isCurrent: @MainActor () -> Bool) async {
        var changed = false
        for song in record.songs where kinds[song.id] == .download {
            guard isCurrent() else { break }
            if await refreshSnapshot(song, for: record) { changed = true }
        }
        if isCurrent() {
            let outcome = try? await write(record)
            #if DEBUG
            if let afterRecordWriteForTesting { await afterRecordWriteForTesting() }
            #endif
            // R28X: signed out, another account or offline during the write: its cover (D334) isn't this manager's to
            // fetch any more (it would go out on the next account's session, into a scope being erased).
            let stillCurrent = isCurrent()
            switch outcome {
            case .written?: changed = true; if stillCurrent { recorded(record) }
            case .unchanged?: if stillCurrent { recorded(record) }
            case .noDownload?: if isQueued(record) { park(record) }
            case .refused?, nil: break   // refused, or the store can't be written yet (the next read asks again)
            }
        }
        if changed {
            await refresh()
            recordsChanged()
        }
    }

    /// Whether a manual download of `songId` is queued, running or waiting.
    func isQueued(_ songId: String) -> Bool { jobs.contains { $0.songId == songId && $0.isManual } }

    /// Whether a download that would make `record` recordable is under way: one of its songs, or for an artist one of
    /// their albums or their "Download all songs".
    private func isQueued(_ record: PageRecord) -> Bool {
        guard case .artist(let r) = record else { return record.songs.contains { isQueued($0.id) } }
        let albums = Set(r.albumIds)
        return jobs.contains { job in
            job.kind == .download(.artist(r.id)) || job.metadata.albumId.map(albums.contains) == true
        }
    }

    func recordsChanged() { recordsRevision &+= 1 }

    private func park(_ record: PageRecord) {
        parkedRecords.removeAll { $0.key == record.key }
        parkedRecords.append(record)
        if parkedRecords.count > Self.maxParkedRecords { parkedRecords.removeFirst(parkedRecords.count - Self.maxParkedRecords) }
    }

    /// Parked records whose songs have landed are written (never offline); those whose downloads all went are dropped.
    private func applyParkedRecords() async {
        guard !parkedRecords.isEmpty, !applyingParked, !isOffline() else { return }
        applyingParked = true
        defer { applyingParked = false }
        let gen = generation
        var changed = false
        for record in parkedRecords {
            guard isLive(gen), !isOffline() else { break }   // fix round 1 (task M1): never written once offline
            for song in record.songs where kinds[song.id] == .download {
                guard isLive(gen), !isOffline() else { break }
                if await refreshSnapshot(song, for: record) { changed = true }
            }
            guard isLive(gen), !isOffline() else { break }
            switch try? await write(record) {
            case .written?:
                changed = true
                recorded(record)
                parkedRecords.removeAll { $0.key == record.key }
            case .unchanged?:
                recorded(record)
                parkedRecords.removeAll { $0.key == record.key }
            case .noDownload?:
                if !isQueued(record) { parkedRecords.removeAll { $0.key == record.key } }
            case .refused?:
                parkedRecords.removeAll { $0.key == record.key }
            case nil:
                break
            }
        }
        if changed { recordsChanged() }
    }

    /// D332: refreshes a downloaded song's snapshot from the page; a cover id that changed is saved too (fix round 1,
    /// I1), so the next prune never leaves the song with none.
    private func refreshSnapshot(_ song: Song, for record: PageRecord) async -> Bool {
        let before = await store.entry(songId: song.id)?.metadata.coverArtId
        let refreshed: Bool
        if case .album(_, _, let artist, let artistId) = record {
            refreshed = (try? await store.refreshMetadata(song, albumArtist: artist, albumArtistId: artistId)) == true
        } else {
            refreshed = (try? await store.refreshMetadata(song)) == true
        }
        if refreshed, let cover = song.coverArtId, cover != before { queueCover(cover) }
        return refreshed
    }

    private func queueCover(_ id: String) {
        guard OfflineRecords.isId(id), !pendingCovers.contains(id) else { return }
        pendingCovers.append(id)
        fetchCovers()
    }

    private func write(_ record: PageRecord) async throws -> AudioStore.RecordOutcome {
        switch record {
        case .album(let r, _, _, _): try await store.recordAlbum(r)
        case .artist(let r): try await store.recordArtist(r)
        case .playlist(let r, _): try await store.recordPlaylist(r)
        }
    }

    /// The cover a record names is saved too (D334): an artist's picture at 300 px; fix round 1 (I1) an album's or a
    /// playlist's cover, so the record's page shows it offline.
    private func recorded(_ record: PageRecord) {
        switch record {
        case .artist(let r):
            guard let cover = r.coverArtId else { return }
            if !pendingArtistCovers.contains(cover) { pendingArtistCovers.append(cover) }
            fetchCovers()
        case .album(let r, _, _, _):
            if let cover = r.coverArtId { queueCover(cover) }
        case .playlist(let r, _):
            if let cover = r.coverArtId { queueCover(cover) }
        }
    }

    /// Fix round 1 (security L5): lyrics kept on the phone are written as tracked work (sign-out waits for it and a
    /// later account never gets it).
    /// Fix round 2 (SN3): `stillWanted` is asked again just before the write (Find lyrics online may have gone off).
    func keepLyrics(_ lyrics: OfflineLyrics, stillWanted: @escaping @MainActor () -> Bool) {
        track { [weak self, store] gen in
            guard self?.isLive(gen) == true, stillWanted() else { return }
            _ = try? await store.saveLyrics(lyrics)
        }
    }

    /// Fix round 1 (security L4, D336 amended): Find lyrics online turned off: the kept lyrics found online go.
    func forgetLyricsFoundOnline() {
        track { [weak self, store] gen in
            guard self?.isLive(gen) == true else { return }
            await store.removeLyrics(source: .online)
        }
    }

    /// D334: after a removal, covers nothing on the phone or under way names go (records and lyrics went in the store).
    func pruneCovers() async {
        var keeping = Set(pendingCovers + pendingArtistCovers).union(coversInFlight)
        for job in jobs + stoppedByFull + failed {
            keeping.formUnion([job.metadata.coverArtId, job.metadata.albumCoverArtId].compactMap { $0 })
        }
        keeping.formUnion(deferredPlaylists.compactMap(\.coverArtId))
        await store.pruneCovers(keeping: keeping)
        recordsChanged()
    }
}
