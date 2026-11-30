import AurralKit
import Foundation
import MagpieCore
import Search

/// Round 29 E4 (owner, 2026-11-23, Q10; D393–D395): Get this album, Get this song and Library › Requests from Aurral, in
/// Aurral only. Each write is sent once, on the owner's tap (a second tap while one is sending sends nothing); Stop and
/// Try again only on the user's own requests: ones this phone sent (their ids saved per Aurral account, at most 2,000),
/// or that Aurral names as the user's (`requestedBy`). Aurral lets an admin stop anyone's download; Magpie never does.
/// Offline nothing is asked.

/// The requests this phone sent, per Aurral account (`magpie.aurralOwnRequests.<account>`), newest last, bounded.
struct AurralOwnRequests: Codable, Equatable {
    static let cap = 2_000
    var jobIds: [String] = []
    var albumIds: [String] = []
    /// The library album id each release group was asked for as (the album page finds its progress again).
    var albums: [String: String] = [:]
    /// Fix round 2 (re-review R1): each own album's own songs (job ids), filled only when Aurral made the album, so an
    /// album's Try again after a relaunch reaches only that album's songs.
    var albumJobs: [String: [String]] = [:]

    init() {}

    /// Requests saved before fix round 2 have no `albumJobs`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobIds = try c.decodeIfPresent([String].self, forKey: .jobIds) ?? []
        albumIds = try c.decodeIfPresent([String].self, forKey: .albumIds) ?? []
        albums = try c.decodeIfPresent([String: String].self, forKey: .albums) ?? [:]
        albumJobs = try c.decodeIfPresent([String: [String]].self, forKey: .albumJobs) ?? [:]
    }

    mutating func add(jobs: [String] = [], album: String? = nil) {
        jobIds = Array((jobIds.filter { !jobs.contains($0) } + jobs).suffix(Self.cap))
        if let album {
            albumIds = Array((albumIds.filter { $0 != album } + [album]).suffix(Self.cap))
            albumJobs[album] = Array(jobs.prefix(Self.cap))
            albumJobs = albumJobs.filter { albumIds.contains($0.key) }   // bounded with the albums kept
        }
    }

    /// Fix round 1 (task M6): the library album a release group was asked as, so the page finds its progress again after
    /// a relaunch. Not ownership: an album Aurral already had is remembered here, never in `albumIds`.
    mutating func remember(album: String, releaseGroup: MBID) {
        albums[releaseGroup.rawValue] = album
        if albums.count > Self.cap { albums = Dictionary(uniqueKeysWithValues: albums.sorted { $0.key < $1.key }.suffix(Self.cap)) }
    }
}

/// An album asked for (the page's line): its library id, the songs Aurral set looking, and where it stands.
struct AurralAlbumAskState: Equatable {
    var albumId: String?
    var jobIds: [String] = []
    var phase: AurralAlbumPhase = .asked
    var askedAt: Date
}

/// What the album page shows for Get this album.
enum AurralAlbumControl: Equatable {
    /// Nothing: not Aurral only, the album lacks its MusicBrainz ids, no source, or no `addAlbum` (Settings says why).
    case hidden
    /// "You're offline" (round 28's rule: nothing is asked).
    case offline
    /// The Get this album button.
    case offer
    /// Asked for: its state.
    case asked(AurralAlbumPhase)
}

extension AppModel {
    nonisolated static let aurralOwnRequestsKeyPrefix = "magpie.aurralOwnRequests."
    /// D394: an album page reads its album's progress this often while open, for at most `aurralAlbumPollLimit`.
    nonisolated static let aurralAlbumPollInterval: Duration = .seconds(5)
    nonisolated static let aurralAlbumPollLimit: TimeInterval = 10 * 60
    /// D394: Library › Requests reads the activity this often while open.
    nonisolated static let aurralActivityPollInterval: Duration = .seconds(10)

    // MARK: - Whether to offer (D395)

    /// Get this album / Get this song may show: Aurral only on Aurral 3, the account may add music (as last read, D80),
    /// and Aurral hasn't said it has no source. Offline they show as "You're offline" instead.
    var aurralGettingShown: Bool {
        isAurralOnly && aurralContract == .v2_3x && aurralClient != nil
            && discover.bootstrap?.user?.canAddAlbum == true && aurralCanGetMusic
    }

    /// The album page's Get this album line for an outside album.
    func aurralAlbumControl(_ album: NotYetAlbum) -> AurralAlbumControl {
        guard isAurralOnly, let group = album.mbid else { return .hidden }
        if aurralOwnIsCurrent, let asked = aurralGetting.albums[group] { return .asked(asked.phase) }
        // Fix round 1 (task M6): asked before a relaunch: never offered again; the page restores its progress.
        if aurralSavedAlbumId(group) != nil { return .asked(.asked) }
        guard aurralGettingShown, album.artistMBID != nil else { return .hidden }
        return isOffline ? .offline : .offer
    }

    // MARK: - The requests this phone sent

    private var aurralOwnKey: String? {
        discover.connection.map { Self.aurralOwnRequestsKeyPrefix + Self.aurralAccountKey($0) }
    }

    /// Fix round 1 (task M2): the state read is this account's (reads never change it; actions and the screens' tasks
    /// call `syncAurralOwn` first).
    var aurralOwnIsCurrent: Bool { aurralGetting.ownAccount != nil && aurralGetting.ownAccount == aurralOwnKey }

    /// Reads this account's saved requests when the account changed (another account starts with nothing). Only the
    /// per-account state is reset; never called while a view's body is computed.
    func syncAurralOwn() {
        let key = aurralOwnKey
        guard aurralGetting.ownAccount != key else { return }
        aurralGetting.resetAccount()
        aurralGetting.ownAccount = key
        guard let key, let data = appDefaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(AurralOwnRequests.self, from: data) else { return }
        aurralGetting.own = saved
    }

    /// Fix round 2: signing out of Aurral (or forgetting it) forgets the requests this phone sent for that account and
    /// when it last saw Lidarr there; nothing is sent. Signing in again starts with nothing of its own.
    func forgetAurralRequests() {
        if let key = aurralOwnKey { appDefaults.removeObject(forKey: key) }
        if let connection = discover.connection {
            appDefaults.removeObject(forKey: Self.aurralLidarrSeenKeyPrefix + Self.aurralAccountKey(connection))
        }
        aurralGetting.resetAccount()
    }

    private func saveAurralOwn(_ change: (inout AurralOwnRequests) -> Void) {
        syncAurralOwn()
        change(&aurralGetting.own)
        guard let key = aurralGetting.ownAccount, let data = try? JSONEncoder().encode(aurralGetting.own) else { return }
        appDefaults.set(data, forKey: key)
    }

    /// The request is the user's: this phone sent it, or Aurral names the signed-in user as its requester.
    func isOwnAurralRequest(_ item: AurralActivity) -> Bool {
        if let me = discover.bootstrap?.user?.id ?? discover.connection?.login?.user.id, item.requestedBy == me { return true }
        guard aurralOwnIsCurrent else { return false }   // fix round 1 (M2): another account's ids are never this one's
        if let job = item.jobId, aurralGetting.own.jobIds.contains(job) { return true }
        if item.isAlbum, let album = item.albumId, aurralGetting.own.albumIds.contains(album) { return true }
        return false
    }

    // MARK: - Get this album (D394)

    /// Get this album, on the owner's tap: sent once. Then the page reads its progress while open.
    @discardableResult
    func getAurralAlbum(_ album: NotYetAlbum) async -> String? {
        guard aurralGettingShown, !isOffline, let client = aurralClient, let group = album.mbid,
              let artist = album.artistMBID else { return nil }
        syncAurralOwn()
        let key = "album:" + group.rawValue
        guard aurralGetting.albums[group] == nil, !aurralGetting.sending.contains(key) else { return nil }
        aurralGetting.sending.insert(key)
        defer { aurralGetting.sending.remove(key) }
        let ask = AurralAlbumAsk(albumMbid: group, albumName: album.title, artistMbid: artist, artistName: album.artist)
        let account = aurralGetting.ownAccount
        do {
            let asked = try await client.askForAlbum(ask)
            guard aurralOwnKey == account else { return nil }   // fix round 1 (M3): another account meanwhile: dropped
            // Fix round 1 (task I1): only an album Aurral made for this request is the user's own (its jobs too); one it
            // already had may be someone else's. Its library id is remembered for the page either way.
            saveAurralOwn {
                if asked.createdAlbum { $0.add(jobs: asked.jobIds, album: asked.albumId) }
                if let id = asked.albumId { $0.remember(album: id, releaseGroup: group) }
            }
            aurralGetting.albums[group] = AurralAlbumAskState(albumId: asked.albumId, jobIds: asked.jobIds,
                                                              phase: asked.progress?.phase ?? .asked, askedAt: discover.now())
            noteAurralSources(from: asked.progress)
            return nil
        } catch {
            return aurralRequestMessage(error)
        }
    }

    /// Reads an asked album's progress again (the page's 5-second read). Nil: nothing to read (stopped, finished, no id).
    func refreshAurralAlbum(_ group: MBID) async {
        guard !isOffline, let client = aurralClient, let asked = aurralGetting.albums[group], let id = asked.albumId,
              asked.phase != .inLibrary, asked.phase != .stopped else { return }
        let account = aurralGetting.ownAccount
        guard let progress = try? await client.albumProgress(albumId: id), aurralOwnKey == account else { return }   // M3
        aurralGetting.albums[group]?.phase = progress.phase
        noteAurralSources(from: progress)
        // Fix round 1 (task M4): Try again shows only when the activity names a song of this album to try again.
        if case .couldntGet = progress.phase { await loadAurralActivity() }
    }

    /// Fix round 1 (task M6): the library album this account asked for as `group`, as saved: read without changing any
    /// state, so a page drawn before its task ran never offers Get this album again.
    func aurralSavedAlbumId(_ group: MBID) -> String? {
        if aurralOwnIsCurrent { return aurralGetting.own.albums[group.rawValue] }
        guard let key = aurralOwnKey, let data = appDefaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(AurralOwnRequests.self, from: data) else { return nil }
        return saved.albums[group.rawValue]
    }

    /// Fix round 1 (task M6): an album asked for before a relaunch: its state again, from the saved map, and its progress.
    func restoreAurralAlbum(_ group: MBID) async {
        syncAurralOwn()
        if aurralGetting.albums[group] == nil, let id = aurralGetting.own.albums[group.rawValue] {
            let jobs = aurralGetting.own.albumJobs[id] ?? []   // fix round 2 (R1): only this album's own songs
            aurralGetting.albums[group] = AurralAlbumAskState(albumId: id, jobIds: jobs, phase: .asked, askedAt: discover.now())
        }
        await refreshAurralAlbum(group)
    }

    /// Fix round 1 (task M4): the album has one of the user's own songs that failed or was stopped, as last read.
    func aurralAlbumRetryable(_ group: MBID) -> Bool { !aurralAlbumRetryItems(group).isEmpty }

    private func aurralAlbumRetryItems(_ group: MBID) -> [AurralActivity] {
        guard let asked = aurralGetting.albums[group] else { return [] }
        return (aurralGetting.activity ?? []).filter {
            $0.albumId == asked.albumId && $0.jobId.map(asked.jobIds.contains) == true && canTryAurralRequestAgain($0)   // R1
        }
    }

    /// The album page keeps reading while this is true (open, under 10 minutes, not finished).
    func aurralAlbumStillMoving(_ group: MBID) -> Bool {
        guard let asked = aurralGetting.albums[group], asked.albumId != nil else { return false }
        switch asked.phase {
        case .inLibrary, .stopped, .couldntGet: return false
        default: return discover.now().timeIntervalSince(asked.askedAt) < Self.aurralAlbumPollLimit
        }
    }

    /// Couldn't get n songs › Try again: the album's own songs that failed or were stopped, each tried again once.
    func tryAurralAlbumAgain(_ group: MBID) async -> String? {
        guard aurralGetting.albums[group] != nil else { return nil }
        let key = "album-retry:" + group.rawValue
        guard !aurralGetting.sending.contains(key) else { return nil }
        aurralGetting.sending.insert(key)
        defer { aurralGetting.sending.remove(key) }
        let account = aurralGetting.ownAccount
        await loadAurralActivity()
        guard aurralOwnKey == account else { return nil }   // fix round 2 (m1)
        let items = aurralAlbumRetryItems(group)
        guard !items.isEmpty else { return nil }   // fix round 1 (task M4): nothing to try again: the phase stays
        var message: String?
        for item in items { message = await tryAurralRequestAgain(item) ?? message }
        guard aurralOwnKey == account else { return nil }   // fix round 2 (m1): another account meanwhile
        aurralGetting.albums[group]?.phase = .gettingSongs(done: 0, of: max(1, items.count))
        aurralGetting.albums[group]?.askedAt = discover.now()
        await refreshAurralAlbum(group)
        return message
    }

    // MARK: - Get this song (D394)

    /// Get this song, on the owner's tap: sent once; the answer is said ("Already in your library", "Already on the way",
    /// "Asked for"), or why it couldn't be.
    func getAurralSong(_ song: OutsideSong) async {
        guard aurralGettingShown, !isOffline, let client = aurralClient else { return }
        let key = "song:" + song.artist.lowercased() + "|" + song.title.lowercased()
        guard !aurralGetting.sending.contains(key) else { return }
        aurralGetting.sending.insert(key)
        defer { aurralGetting.sending.remove(key) }
        let ask = AurralSongAsk(artistName: song.artist, trackName: song.title, albumName: song.album,
                                artistMbid: song.artistMBID, albumMbid: song.releaseGroupMBID, trackMbid: song.recordingMBID,
                                durationMs: song.duration.flatMap { $0.isFinite && $0 > 0 && $0 < 86_400 ? Int($0 * 1000) : nil })
        syncAurralOwn()
        let account = aurralGetting.ownAccount
        do {
            let answer = try await client.askForSong(ask)
            guard aurralOwnKey == account else { return }   // fix round 1 (M3): another account meanwhile: dropped
            switch answer {
            case .alreadyOwned:
                libraryEdits.notify(AurralRequestCopy.alreadyInLibrary, symbol: "checkmark.circle")
            case .alreadyOnTheWay:
                // Fix round 1 (task I1): someone (maybe someone else) asked first: never kept as the user's own.
                libraryEdits.notify(AurralRequestCopy.alreadyOnTheWay, symbol: "clock")
            case .asked(let job):
                if let job { saveAurralOwn { $0.add(jobs: [job]) } }
                libraryEdits.notify(AurralRequestCopy.asked, symbol: "clock")
            }
        } catch {
            libraryEdits.notify(aurralRequestMessage(error), symbol: "exclamationmark.circle")
        }
    }

    // MARK: - Library › Requests (D394)

    /// The user's activity, read when the list opens and every 10 seconds while it is open. Offline nothing is asked.
    func loadAurralActivity() async {
        guard isAurralOnly, !isOffline, let client = aurralClient else { return }
        syncAurralOwn()
        let account = aurralGetting.ownAccount
        do {
            let items = try await client.activity()
            guard aurralOwnKey == account else { return }   // another account meanwhile (fix round 2, m1)
            aurralGetting.activity = items
            aurralGetting.activityFailed = false
            noteAurralLidarr(in: items)
        } catch {
            aurralGetting.activityFailed = true
        }
    }

    /// The list's rows: only the user's own requests, newest first; with no source, only what is already on the way.
    var aurralRequestRows: [AurralActivity] {
        let hidden = aurralClearedIds, own = (aurralGetting.activity ?? []).filter { isOwnAurralRequest($0) && !hidden.contains($0.id) }   // Round 30 E (D420): cleared rows stay hidden
        return aurralCanGetMusic ? own : own.filter { aurralRequestState($0) == .onTheWay }
    }

    /// How many of the user's requests are on the way (Library's Requests row).
    var aurralOnTheirWay: Int { aurralRequestRows.filter { aurralRequestState($0) == .onTheWay }.count }

    /// A row's state: Aurral's, or Stopped once stopped from here. An album request reads as on its way until Aurral
    /// says it is downloaded.
    func aurralRequestState(_ item: AurralActivity) -> AurralActivity.State {
        if aurralGetting.stopped.contains(item.id) { return .stopped }
        return item.state
    }

    /// Stop shows (after its confirmation) on the user's own request that is still on its way, with an id to stop by.
    func canStopAurralRequest(_ item: AurralActivity) -> Bool {
        guard !isOffline, isAurralOnly, aurralRequestState(item) == .onTheWay, isOwnAurralRequest(item) else { return false }
        return item.isAlbum ? item.albumId != nil : item.jobId != nil
    }

    /// Try again shows on the user's own song that failed or was stopped.
    func canTryAurralRequestAgain(_ item: AurralActivity) -> Bool {
        guard !isOffline, isAurralOnly, !item.isAlbum, item.jobId != nil, isOwnAurralRequest(item) else { return false }
        let state = aurralRequestState(item)
        return state == .couldntGet || state == .stopped
    }

    /// Stop, after "Stop getting this album?" / "Stop getting this song?": sent once, only for the user's own request.
    func stopAurralRequest(_ item: AurralActivity) async -> String? {
        guard canStopAurralRequest(item), let client = aurralClient, !aurralGetting.sending.contains(item.id) else { return nil }
        aurralGetting.sending.insert(item.id)
        defer { aurralGetting.sending.remove(item.id) }
        let account = aurralGetting.ownAccount
        do {
            if item.isAlbum, let album = item.albumId {
                _ = try await client.stopAlbum(albumId: album)
            } else if let job = item.jobId {
                _ = try await client.stopSong(jobId: job)
            }
            guard aurralOwnKey == account else { return nil }   // fix round 1 (M3)
            aurralGetting.stopped.insert(item.id)
            return nil
        } catch {
            return aurralRequestMessage(error)
        }
    }

    /// Try again, on the user's own song that failed or was stopped: sent once.
    func tryAurralRequestAgain(_ item: AurralActivity) async -> String? {
        guard canTryAurralRequestAgain(item), let client = aurralClient, let job = item.jobId,
              !aurralGetting.sending.contains(item.id) else { return nil }
        aurralGetting.sending.insert(item.id)
        defer { aurralGetting.sending.remove(item.id) }
        do {
            let account = aurralGetting.ownAccount
            _ = try await client.trySongAgain(jobId: job)
            guard aurralOwnKey == account else { return nil }   // fix round 1 (M3)
            aurralGetting.stopped.remove(item.id)
            return nil
        } catch {
            return aurralRequestMessage(error)
        }
    }

    /// Fix round 1 (task M7): the empty list's title: "You're offline" before anything was read offline.
    var aurralRequestsEmptyTitle: String {
        isOffline && aurralGetting.activity == nil ? Self.offlineCopy : AurralRequestCopy.nothingYet
    }

    /// Fix round 1 (task M8): what a not-yet song row offers in Aurral only.
    enum AurralNotYetRowKind: Equatable { case getSong, offline, plain }
    var aurralNotYetRow: AurralNotYetRowKind {
        guard aurralGettingShown else { return .plain }
        return isOffline ? .offline : .getSong
    }

    /// What an Aurral refusal says (a 403: the account can't add music; else a calm retry line).
    func aurralRequestMessage(_ error: Error) -> String {
        switch error as? AurralError {
        case .notPermitted?: AurralRequestCopy.noPermission
        default: isOffline ? Self.offlineCopy : AurralRequestCopy.failed
        }
    }
}

/// Round 29 E4 (plan §8): the words for getting music through Aurral. About music; Settings may name services.
enum AurralRequestCopy {
    static let getAlbum = "Get this album"
    static let getSong = "Get this song"
    static let asked = "Asked for"
    static let inLibrary = "In your library"
    static let alreadyInLibrary = "Already in your library"
    static let alreadyOnTheWay = "Already on the way"
    static let stopped = "Stopped"
    static let tryAgain = "Try again"
    static func getting(_ done: Int, of total: Int) -> String { "Getting songs: \(done) of \(total)" }
    static func couldntGet(_ n: Int) -> String { n == 1 ? "Couldn\u{2019}t get 1 song" : "Couldn\u{2019}t get \(n) songs" }
    static let stopAlbumTitle = "Stop getting this album?"
    static let stopSongTitle = "Stop getting this song?"
    static let stopMessage = "Songs already in your library stay."
    static let stop = "Stop"
    static let keepGoing = "Keep going"
    static let noPermission = "Your Aurral account can\u{2019}t add music."
    /// Not in plan §8 (a failure it doesn't word): plain, about music, never a service.
    static let failed = "That didn\u{2019}t go through. Try again in a moment."
    static let nothingYet = "Nothing on its way"
    static let nothingYetDetail = "Songs and albums you ask for show up here."   // fix round 1 (M7)
    static let cantGetYet = "Can\u{2019}t get this album yet"   // fix round 1 (M1)
    static let notUsed = "Not used while your library plays from Aurral."   // fix round 1 (M11)
    static let footerLidarr = "New music comes through Aurral. Albums come through Lidarr."
    static let footerSources = "New music comes through Aurral, from the download sources it has set up."
    static let footerNoSource = "Aurral can\u{2019}t get new music yet. Whoever runs your Aurral can add a download source in its settings."
    static let footerNoPermission = "Your Aurral account can\u{2019}t add music. Whoever runs your Aurral can turn it on."
    static let footerHidden = "Lidarr and Soulseek pages in Magpie are hidden while your library plays from Aurral only."
    static let sectionTitle = "Getting new music"

    static func phase(_ phase: AurralAlbumPhase) -> (text: String, symbol: String) {
        switch phase {
        case .asked: (asked, "clock")
        case .gettingSongs(let done, let total): (getting(done, of: total), "arrow.down.circle")
        case .inLibrary: (inLibrary, "checkmark.circle")
        case .couldntGet(let n): (couldntGet(n), "exclamationmark.circle")
        case .stopped: (stopped, "stop.circle")
        case .cantGetYet: (cantGetYet, "exclamationmark.circle")
        }
    }

    static func state(_ state: AurralActivity.State, album: Bool) -> (text: String, symbol: String) {
        switch state {
        case .onTheWay: (asked, "clock")
        case .inLibrary: (inLibrary, "checkmark.circle")
        case .couldntGet: (couldntGet(1), "exclamationmark.circle")
        case .stopped: (stopped, "stop.circle")
        }
    }
}
