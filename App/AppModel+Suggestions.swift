import AudioMuseKit
import Foundation
import MagpieCore
import NavidromeKit
import Observation
import Playback

/// Round 41 A3 (owner, 2026-12-16; plan decisions 7–13, 28–30; D608–D614): the songs suggested under a Navidrome
/// playlist, and the one state both this and the smart playlist keep. AudioMuse-AI's rules (`SuggestionSets`) are the
/// kit's and aren't changed here; this asks, looks songs up in the library and keeps the cycle.
///
/// Where the web went wrong, and what is done about it here:
/// - Aurral's copies are barred by the app's own knowledge (`suggestionBars`), and a suggestion comes only from a
///   library the playlist's own songs come from (`SuggestionLibraryRule`).
/// - Every state has a way on: `Phase.failed` (Try again) and `.signedOut` (Open Settings); an outage is never "none".
/// - Everything that changes the sets runs one after another (`SuggestionEntry.queue`), so two quick presses of New songs
///   move two sets and the fourth press is back at the first.
/// - One limiter of two over every AudioMuse-AI read and library lookup of both paths (`WorkGate`).
@MainActor @Observable final class SuggestionsState {
    /// How long a playlist's sets stay put (plan decision 10).
    static let keep: TimeInterval = 6 * 60 * 60
    nonisolated static let lengthKey = "magpie.smartPlaylist.length"

    /// Playlists that follow a file in the library: no +, since the next scan of the file may undo an add (plan decision 12;
    /// security review M3). Known once the proof has read the file, before any suggestion shows.
    var fileSynced: Set<String> = []
    @ObservationIgnored private var entries: [String: SuggestionEntry] = [:]
    /// Never more than two reads or lookups at once, over every path.
    @ObservationIgnored let limiter = WorkGate(limit: 2)
    @ObservationIgnored var now: () -> Date = { Date() }
    /// A seed for the choice of seeds (tests fix it).
    @ObservationIgnored var seed: () -> UInt32 = { UInt32.random(in: .min ... .max) }
    @ObservationIgnored private var defaults: UserDefaults?

    /// The smart playlist the sheet shows (RootView presents it).
    var smartRequest: SmartPlaylistRequest?

    /// Settings › AudioMuse-AI › Smart playlist length, as the page shows it: an observed property that writes through,
    /// because SwiftUI doesn't see `UserDefaults` change (today's bug was a sheet that never closed because of it).
    var smartLength = SimilarMix.defaultLength {
        didSet {
            if !SimilarMix.lengths.contains(smartLength) { smartLength = SimilarMix.defaultLength; return }
            defaults?.set(smartLength, forKey: Self.lengthKey)
        }
    }

    /// Hook from `AppModel.init`.
    func attach(_ defaults: UserDefaults) {
        self.defaults = defaults
        smartLength = SimilarMix.length(saved: defaults.object(forKey: Self.lengthKey))
    }

    func entry(for key: String, playlistId: String) -> SuggestionEntry {
        if let have = entries[key] { return have }
        let made = SuggestionEntry(key: key, playlistId: playlistId, state: self)
        entries[key] = made
        return made
    }

    /// A load still on its way under another choice of libraries (another key) for this playlist is dropped.
    func stopOthers(for playlistId: String, except keep: SuggestionEntry) {
        for other in entries.values where other.playlistId == playlistId && other !== keep && other.phase == .loading { other.stop() }
    }

    func forget(_ key: String) { entries[key]?.reset() }

    func forgetAll() {
        for entry in entries.values { entry.reset() }
        entries = [:]
        smartRequest = nil
    }
}

/// At most `limit` pieces of work at once; the rest wait in order. A waiting caller that is cancelled leaves the line.
@MainActor final class WorkGate {
    private let limit: Int
    private var active = 0
    private var waiting: [(id: Int, resume: CheckedContinuation<Void, Error>)] = []
    private var next = 0
    /// The most that ran at once (tests).
    private(set) var most = 0

    private let timeout: Duration

    /// `timeout`: Review fix round 1 (M2): a read that hasn't answered by then is let go (it is cancelled, and the caller
    /// gets `GateTimeout`, an outage), so a hung read gives its place back.
    init(limit: Int, timeout: Duration = .seconds(15)) { self.limit = limit; self.timeout = timeout }

    func run<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await Self.within(timeout, work)
    }

    /// `work` in a task of its own, raced against `limit`: whichever ends first answers, so a read that ignores its
    /// cancellation still lets the caller go.
    nonisolated private static func within<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task { try await work() }
        let once = ResumeOnce<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                once.set(continuation)
                Task { once.finish(await task.result) }
                Task {
                    try? await Task.sleep(for: limit)
                    if once.finish(.failure(GateTimeout())) { task.cancel() }
                }
            }
        } onCancel: { task.cancel() }
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if active < limit {
            active += 1
            most = max(most, active)
            return
        }
        next += 1
        let id = next
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
                waiting.append((id, continuation))
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiting(id) }
        }
    }

    private func cancelWaiting(_ id: Int) {
        guard let at = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: at).resume.resume(throwing: CancellationError())
    }

    private func release() {
        if waiting.isEmpty { active -= 1; return }
        waiting.removeFirst().resume.resume()   // the place passes to the next in line
    }
}

/// A read that didn't answer within the gate's limit.
struct GateTimeout: Error {}

/// A continuation resumed once, by whichever of two tasks gets there first.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var done = false

    func set(_ continuation: CheckedContinuation<T, Error>) { lock.lock(); self.continuation = continuation; lock.unlock() }

    @discardableResult func finish(_ result: Result<T, Error>) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !done, let continuation else { return false }
        done = true
        continuation.resume(with: result)
        return true
    }
}

/// Which libraries a suggestion may come from (plan decision 28). A song whose library the server didn't say is left to
/// the app's own knowledge of finds and Aurral's copies (Subsonic's `getSong` doesn't carry a library).
struct SuggestionLibraryRule: Equatable {
    /// The libraries the owner lists (`listedLibraryIds`); nil for all of them.
    var listed: Set<Int>?
    /// Finds and Aurral's own library: never.
    var separate: Set<Int>
    var libraryCount: Int
    /// The libraries the playlist's own songs come from (finds and Aurral copies left out).
    var own: Set<Int>

    func allows(libraryId: Int?) -> Bool {
        // A count of 0 is "not read", never one library: the song must then name a library the playlist's own songs
        // come from.
        guard let id = libraryId else { return libraryCount > 0 }
        if separate.contains(id) { return false }
        if let listed, !listed.contains(id) { return false }
        // Review fix round 1 (M1): several libraries and none of the playlist's own known: refuse.
        return libraryCount == 1 ? true : own.contains(id)
    }
}

/// What an entry needs from the app: AudioMuse-AI, the library and the app's knowledge of what never to suggest.
struct SuggestionDeps: Sendable {
    var similar: @Sendable (SimilarRequest) async throws -> [SimilarSong]
    /// Several library songs in one native read, each with its library and path (a missing one is left out; a failure is
    /// thrown). Subsonic's rows carry neither, so a library rule can't be built on them.
    var places: @Sendable ([String]) async throws -> [SongPlace]
    /// A find, an Aurral copy (known, or lying in one of Aurral's folders), or a phone-only song.
    var barredByPlace: @MainActor (SongPlace) -> Bool
    /// The libraries a suggestion may come from, learned from the playlist's own songs' places (or the starting song's).
    var libraryRule: @MainActor ([SongPlace]) -> SuggestionLibraryRule
    /// Ids known up front never to suggest.
    var barredIds: Set<String>
    /// What AudioMuse-AI answered (D606).
    var report: @MainActor (Result<Void, AudioMuseError>) -> Void
}

/// One library read for either path, through the limiter of two: the places of the songs it has. A song it hasn't (not
/// found, or marked missing) is left out, which the callers read as gone; every failure is an outage and is thrown: a
/// failed lookup isn't a missing song (plan decision 30).
enum SuggestionLookup {
    @MainActor static func places(_ ids: [String], deps: SuggestionDeps, limiter: WorkGate) async throws -> [String: SongPlace] {
        guard !ids.isEmpty else { return [:] }
        let found = try await limiter.run { try await deps.places(ids) }
        return Dictionary(found.map { ($0.song.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The playlist's first 100 songs and its last two: what its libraries are learned from.
    static func sample(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return (ids.prefix(100) + ids.suffix(2)).filter { seen.insert($0).inserted }
    }
}

/// Why an add sent nothing. Round 43 (D695): with the playlist as the add's own read found it.
enum SuggestionAddError: Error { case alreadyThere([SimilarSong]) }

/// What `startSuggestions` found (Review fix round 1, I3, M4).
enum SuggestionStart: Equatable {
    /// Asked, or the sets are on hand.
    case started
    /// Nothing to show: offline, not connected, no songs.
    case off
    /// Not known not to be Aurral's: stays hidden.
    case notProven
    /// The playlist's file couldn't be read: the failed state, with Try again.
    case couldntRead
}

/// One playlist's suggestions: what the section shows and the machinery behind it.
@MainActor @Observable final class SuggestionEntry {
    enum Phase: Equatable { case idle, loading, ready, none, failed, signedOut }

    private(set) var phase = Phase.idle
    /// The set on show, as library songs.
    private(set) var songs: [Song] = []
    /// More than one set: New songs is offered.
    private(set) var canRefresh = false
    /// New songs is on its way (off meanwhile).
    private(set) var isWorking = false
    /// New songs failed (fix round 1, I4): not yet set.
    private(set) var refreshFailed = false
    /// The song being added, if any: every + is off meanwhile.
    private(set) var addingId: String?
    /// Moves when the sets are forgotten (pull to refresh), so a visible section starts again.
    private(set) var generation = 0

    @ObservationIgnored let key: String
    @ObservationIgnored let playlistId: String
    @ObservationIgnored private unowned let state: SuggestionsState
    @ObservationIgnored private var deps: SuggestionDeps?
    @ObservationIgnored private var sets = SuggestionSets(playlist: [], answers: [])
    @ObservationIgnored private var resolved: [String: Song] = [:]
    @ObservationIgnored private var rule = SuggestionLibraryRule(listed: nil, separate: [], libraryCount: 0, own: [])
    /// Taken out: not in the library, a find, a copy, or added. Never put back.
    @ObservationIgnored private var taken: Set<String> = []
    @ObservationIgnored private var askedMore = false
    /// Round 43 (D695): the playlist as a re-read found it while the sets were being made; left out of them once made.
    @ObservationIgnored private var changedMeanwhile: [SimilarSong]?
    @ObservationIgnored private var started: Date?
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var workerId = 0
    @ObservationIgnored private var queue: [Op] = []
    @ObservationIgnored private var pendingRefreshes = 0

    private enum Op { case refresh, leaveOut([SimilarSong]), ahead }

    init(key: String, playlistId: String, state: SuggestionsState) { self.key = key; self.playlistId = playlistId; self.state = state }

    // MARK: - Starting and stopping

    /// Asks, unless this playlist's sets are on hand (under 6 hours old) or on their way. A re-read never rebuilds them;
    /// `retry` (Try again) does, and so does anything that failed.
    func start(playlist: [Song], deps: SuggestionDeps, retry: Bool = false) {
        let fresh = started.map { state.now().timeIntervalSince($0) < SuggestionsState.keep } ?? false
        if !retry, fresh, phase != .failed, phase != .signedOut, phase != .idle {
            reconcile(playlist.map(Self.simple))
            return
        }
        begin(playlist: playlist, deps: deps)
    }

    /// Review fix round 1 (I2): a suggestion the playlist now holds (added elsewhere) leaves its set and the next unused one
    /// takes its place; the other sets keep their order. Round 43 (owner, 2026-12-18; D695): by the playlist as it is now,
    /// a song's other copies too, in every set and the reserve (`SuggestionSets.leaveOut`); a re-read while the sets are
    /// still being made is left out of them once they are; and a place an earlier add left unfilled (the library didn't
    /// answer) is filled now.
    private func reconcile(_ playlist: [SimilarSong]) {
        if phase == .loading { changedMeanwhile = playlist; return }
        guard phase == .ready else { return }
        enqueue(.leaveOut(playlist))
    }

    nonisolated static func simple(_ song: Song) -> SimilarSong { SimilarSong(id: song.id, title: song.title, artist: song.artist) }

    private func begin(playlist: [Song], deps: SuggestionDeps) {
        cancelAll()
        run += 1
        let mine = run
        self.deps = deps
        sets = SuggestionSets(playlist: [], answers: [])
        resolved = [:]
        taken = []
        askedMore = false
        changedMeanwhile = nil
        started = state.now()
        songs = []
        canRefresh = false
        phase = .loading
        loading = Task { [weak self] in await self?.load(playlist: playlist, run: mine) }
    }

    /// The page was left: what is on its way stops. Sets already built stay for the 6 hours; what was still loading
    /// starts over next time, and what is cut short is never shown or counted.
    func stop() {
        cancelAll()
        isWorking = false
        pendingRefreshes = 0
        if phase == .loading { phase = .idle; started = nil }
        run += 1
    }

    /// Signed out before anything was asked: the way on is Open Settings.
    /// The playlist's file couldn't be read (Review fix round 1, I3): Try again. Sets on hand are kept.
    func markFailed() {
        guard phase == .idle || phase == .failed else { return }
        phase = .failed
    }

    func markSignedOut() {
        guard phase == .idle || phase == .failed || phase == .signedOut else { return }
        phase = .signedOut
    }

    /// Forgotten (pull to refresh, sign-out): the next start asks again.
    func reset() {
        stop()
        sets = SuggestionSets(playlist: [], answers: [])
        resolved = [:]
        taken = []
        changedMeanwhile = nil
        songs = []
        canRefresh = false
        started = nil
        phase = .idle
        generation += 1
    }

    private func cancelAll() {
        loading?.cancel(); loading = nil
        worker?.cancel(); worker = nil
        workerId += 1
        queue = []
    }

    /// Everything started so far has finished (tests).
    func settle() async {
        while true {
            if let loading { await loading.value; if self.loading == loading { self.loading = nil } ; continue }
            if let worker { await worker.value; continue }
            return
        }
    }

    // MARK: - Loading

    private func load(playlist: [Song], run mine: Int) async {
        guard let deps else { return }
        var answered = false
        do {
            let ids = playlist.map(\.id)
            // Where the playlist's own songs lie (one read: its first 100 and its last two): their libraries are the only
            // ones suggestions may come from, and a find or an Aurral copy among them never seeds.
            let sample = try await SuggestionLookup.places(SuggestionLookup.sample(ids), deps: deps, limiter: state.limiter)
            rule = deps.libraryRule(Array(sample.values))
            var barred = deps.barredIds.union(sample.values.filter { deps.barredByPlace($0) }.map(\.song.id))
            var looked = Set(sample.keys)
            let simple = playlist.map(Self.simple)
            let first = try await vetSeeds({ SuggestionSets.seeds(playlist: ids, barred: $0, seed: state.seed()) },
                                           barred: &barred, looked: &looked, deps: deps)
            var answers = try await ask(first, deps: deps, answered: &answered)
            var built = SuggestionSets(playlist: simple, answers: answers, barred: barred.union(taken))
            // The second round makes a new value that starts at its first set: finish it before the first is shown.
            if built.wantsMore, !askedMore {
                askedMore = true
                let more = try await vetSeeds({ SuggestionSets.seeds(playlist: ids, barred: $0, used: Set(first), seed: state.seed() &+ 1) },
                                              barred: &barred, looked: &looked, deps: deps)
                if !more.isEmpty {
                    answers += try await ask(more, deps: deps, answered: &answered)
                    built = SuggestionSets(playlist: simple, answers: answers, barred: barred.union(taken))
                }
            }
            if answered { deps.report(.success(())) }
            try await resolveShown(&built, deps: deps)
            guard run == mine, !Task.isCancelled else { return }
            sets = built
            publish()
            if let changed = changedMeanwhile, phase != .none {   // Round 43 (D695): first, so the look-ahead never shows one
                changedMeanwhile = nil
                enqueue(.leaveOut(changed))
            }
            if phase != .none { enqueue(.ahead) }
        } catch {
            guard run == mine, !Task.isCancelled, !Self.isCut(error) else { return }
            if case AudioMuseError.notReady = error { deps.report(.failure(.notReady)) }
            if case AudioMuseError.needsSignIn = error { phase = .signedOut } else { phase = .failed }
        }
    }

    /// Seeds that are none of Aurral's or the finds: a seed not yet looked at (a song in the middle of a long playlist) is
    /// read first; a barred or missing one is dropped and the seeds are chosen again.
    private func vetSeeds(_ choose: (Set<String>) -> [String], barred: inout Set<String>, looked: inout Set<String>,
                          deps: SuggestionDeps) async throws -> [String] {
        var seeds = choose(barred)
        for _ in 0..<12 {
            let unseen = seeds.filter { !looked.contains($0) }
            if unseen.isEmpty { break }
            let read = try await SuggestionLookup.places(unseen, deps: deps, limiter: state.limiter)
            looked.formUnion(unseen)
            let bad = Set(unseen.filter { id in
                read[id].map { deps.barredByPlace($0) || !rule.allows(libraryId: $0.song.libraryId) } ?? true
            })
            if bad.isEmpty { break }
            barred.formUnion(bad)
            seeds = choose(barred)
        }
        return seeds.filter { looked.contains($0) && !barred.contains($0) }   // never one that wasn't looked at
    }

    /// One answer per seed, in the seeds' order. A song AudioMuse-AI hasn't heard is an empty answer, not a failure; any
    /// other failure is the set's. `answered`: at least one seed really got an answer.
    private func ask(_ ids: [String], deps: SuggestionDeps, answered: inout Bool) async throws -> [[SimilarSong]] {
        let count = ids.count
        let results = try await withThrowingTaskGroup(of: (Int, [SimilarSong]?).self) { group in
            for (index, id) in ids.enumerated() {
                group.addTask {
                    do { return (index, try await deps.similar(SuggestionSets.request(id, seeds: count))) }
                    catch AudioMuseError.unknownSong { return (index, nil) }
                }
            }
            var found = [[SimilarSong]?](repeating: nil, count: count)
            for try await (index, songs) in group { found[index] = songs }
            return found
        }
        if results.contains(where: { $0 != nil }) { answered = true }
        return results.map { $0 ?? [] }
    }

    /// Finds the shown set in the library, the whole set in one read; what isn't there, or is barred, is taken out and the
    /// next one takes its place.
    private func resolveShown(_ built: inout SuggestionSets, deps: SuggestionDeps) async throws {
        while true {
            let missing = built.songs.filter { resolved[$0.id] == nil }
            if missing.isEmpty { return }
            let found = try await SuggestionLookup.places(missing.map(\.id), deps: deps, limiter: state.limiter)
            for item in missing {
                if let place = found[item.id], !deps.barredByPlace(place), rule.allows(libraryId: place.song.libraryId) {
                    resolved[item.id] = place.song
                } else {
                    taken.insert(item.id)
                    built.takeOut(item.id)
                }
            }
        }
    }

    nonisolated static func isCut(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private func publish() {
        songs = sets.songs.compactMap { resolved[$0.id] }
        canRefresh = sets.canRefresh
        if sets.sets.isEmpty { phase = .none } else if phase == .loading || phase == .none { phase = .ready }
    }

    // MARK: - What changes the sets, one after another

    /// New songs: the next set, and after the last the first again. Presses queue; none is lost.
    func newSongs() {
        guard phase == .ready, canRefresh else { return }
        refreshFailed = false
        pendingRefreshes += 1
        isWorking = true
        enqueue(.refresh)
    }

    /// The song was added to the playlist: the next unused one takes its place; the other sets stay.
    func took(_ id: String) { enqueue(.leaveOut([SimilarSong(id: id, title: "", artist: "")])) }

    private func enqueue(_ op: Op) {
        queue.append(op)
        guard worker == nil else { return }
        workerId += 1
        let mine = workerId
        worker = Task { [weak self] in await self?.drain(mine) }
    }

    private func drain(_ mine: Int) async {
        while workerId == mine, !Task.isCancelled, !queue.isEmpty {
            let op = queue.removeFirst()
            await perform(op)
        }
        if workerId == mine { worker = nil }
    }

    private func perform(_ op: Op) async {
        guard let deps else { return }
        let mine = run
        switch op {
        case .refresh:
            defer { if run == mine { pendingRefreshes = max(0, pendingRefreshes - 1); isWorking = pendingRefreshes > 0 } }
            var next = sets
            next.refresh()
            do {
                try await resolveShown(&next, deps: deps)
                guard run == mine, !Task.isCancelled else { return }
                sets = next
                publish()
                enqueue(.ahead)
            } catch {
                // Stays on the set shown, and says so (Review fix round 1, I4); pressing again tries again.
                if run == mine, !Self.isCut(error) { refreshFailed = true }
            }
        case .leaveOut(let playlist):
            // Round 43 (D695): every song the playlist holds leaves every set and the reserve; what takes a place is none
            // it holds. The shown set is then found, which also fills a place an earlier failed lookup left empty.
            taken.formUnion(sets.leaveOut(playlist))
            publish()
            var filled = sets
            do {
                try await resolveShown(&filled, deps: deps)
                guard run == mine, !Task.isCancelled else { return }
                sets = filled
                publish()
            } catch {
                // The replacement is met again when it is shown.
            }
        case .ahead:
            guard sets.canRefresh else { return }
            var next = sets
            next.refresh()
            do {
                try await resolveShown(&next, deps: deps)
                guard run == mine, !Task.isCancelled else { return }
                // Songs found missing ahead go out of the real cycle too, so the next press never shows them.
                for id in taken { sets.takeOut(id) }
                publish()
            } catch {
                // Met again when it is shown.
            }
        }
    }

    // MARK: - Adding

    /// The + after its confirmation: one add at a time, one send. `send` is the model's `add(_:to:)` with its proof, and
    /// answers the playlist as its own read found it before sending. Returns the words for a failure; a cut-short add says
    /// nothing. Round 43 (owner, 2026-12-18; D695): the added song and everything else that read found leave the sets, so
    /// its place goes to a song the playlist doesn't hold now, not only one it didn't hold when the sets were made.
    func add(_ song: Song, alreadyIn playlistName: String, send: () async throws -> [SimilarSong]) async -> String? {
        guard addingId == nil, songs.contains(where: { $0.id == song.id }) else { return nil }
        addingId = song.id
        defer { addingId = nil }
        let now: [SimilarSong]
        do { now = try await send() } catch {
            if case SuggestionAddError.alreadyThere(let now) = error {   // added elsewhere meanwhile: out of the sets, nothing sent
                enqueue(.leaveOut(now + [Self.simple(song)]))
                return PlaylistCopy.alreadyIn(playlistName)
            }
            return Self.isCut(error) ? nil : PlaylistEditError.message(for: error)
        }
        enqueue(.leaveOut(now + [Self.simple(song)]))
        return nil
    }
}

// MARK: - The model's side

/// What the section and the menus read, and the hooks the view calls.
extension AppModel {
    /// AudioMuse-AI is connected and the library is Navidrome's, online: the section may show (a refused password still
    /// shows its way on, "Open Settings"). Nothing shows otherwise.
    var suggestionsOffered: Bool { audioMuse != nil && !isOffline && session != nil && !isAurralOnly }

    /// A playlist's suggestions, kept per account, AudioMuse-AI connection and playlist.
    func suggestionEntry(for playlistId: String) -> SuggestionEntry {
        let muse = audioMuseState.connection?.base.absoluteString ?? ""
        // The choice of libraries is part of the key (Review fix round 1, I1): sets built under another one aren't shown.
        func ids(_ list: [Int]) -> String { list.sorted().map { String($0) }.joined(separator: ",") }
        let listed: String = listedLibraryIds.map { ids($0) } ?? "*"
        let folders: String = ids(knownMusicFolderIds ?? [])
        let separate: String = ids(Array(separateLibraryIds))
        let choice = [listed, folders, separate].joined(separator: "|")
        return suggestionsState.entry(for: "\(navidromeScope ?? "")|\(muse)|\(choice)|\(playlistId)", playlistId: playlistId)
    }

    /// Pull to refresh on a playlist: new sets next time (the page re-reading after an edit never does this).
    func forgetSuggestions(for playlistId: String) { suggestionEntry(for: playlistId).reset() }

    /// Sign-out: everything forgotten.
    func forgetAllSuggestions() { suggestionsState.forgetAll() }

    /// The section scrolled into view: prove the playlist isn't Aurral's, then ask (unless its sets are on hand).
    /// Returns whether the playlist may have suggestions at all.
    @discardableResult
    func startSuggestions(for playlist: Playlist, songs: [Song], retry: Bool = false) async -> SuggestionStart {
        guard suggestionsOffered, !songs.isEmpty else { return .off }
        let entry = suggestionEntry(for: playlist.id)
        suggestionsState.stopOthers(for: playlist.id, except: entry)
        switch await playlistProof(playlist.id) {
        case .notProven: return .notProven
        case .unreadable:
            entry.markFailed()   // couldn't read: Try again (sets on hand stay)
            return entry.phase == .failed ? .couldntRead : .started
        case .proven: break
        }
        guard let deps = suggestionDeps() else { return .off }
        if audioMuseNeedsSignIn { entry.markSignedOut(); return .started }
        entry.start(playlist: songs, deps: deps, retry: retry)
        return .started
    }

    /// The + after its confirmation: through `add(_:to:)` and its proof, one at a time.
    func addSuggestion(_ song: Song, to playlist: Playlist, in entry: SuggestionEntry) async -> String? {
        await entry.add(song, alreadyIn: playlist.name) {
            // Read again first: added elsewhere within the 6 hours, it is already there and nothing is sent. Round 43
            // (D695): that read is the playlist as it is now, which the sets are then cleared of.
            let (_, now) = try await self.request { [id = playlist.id] in try await $0.playlist(id: id) }
            let held = now.map(SuggestionEntry.simple)
            if now.contains(where: { $0.id == song.id }) { throw SuggestionAddError.alreadyThere(held) }
            try await self.add([song.id], to: playlist)
            return held
        }
    }

    /// Whether the song at `place` may never be suggested or seed (plan decision 28): a find, one of Aurral's copies (known
    /// by id, or lying in one of Aurral's folders, whichever library holds them), or a phone-only song.
    func suggestionBarsPlace(_ place: SongPlace, aurral: Set<String>) -> Bool {
        isFind(place.song) || aurral.contains(place.song.id) || OfflineCatalog.isLocalId(place.song.id)
            || place.mayLie(inFolderNamed: Self.aurralSongFolders)   // a place not fully known counts as Aurral's
            || separateLibraryIds.contains(place.song.libraryId ?? -1)
    }

    nonisolated static let aurralSongFolders: Set<String> = ["_playlists", "_flows", "aurral-weekly-flow"]

    /// The libraries a suggestion may come from: the owner's listed ones, never a separate one (Finds, Aurral's) and, with
    /// several libraries, those the playlist's own songs (finds and Aurral copies left out) come from.
    func suggestionRule(from places: [SongPlace], aurral: Set<String>) -> SuggestionLibraryRule {
        let own = Set(places.filter { !suggestionBarsPlace($0, aurral: aurral) }.compactMap(\.song.libraryId))
        return SuggestionLibraryRule(listed: listedLibraryIds.map { Set($0) }, separate: separateLibraryIds,
                                     libraryCount: knownMusicFolderIds?.count ?? 0, own: own)
    }

    /// AudioMuse-AI and the library for one run, with what never to suggest.
    func suggestionDeps() -> SuggestionDeps? {
        guard let client = audioMuse else { return nil }
        let aurral = knownAurralSongIds
        let limiter = suggestionsState.limiter
        let libraries = knownMusicFolderIds ?? []
        let connection = audioMuseConnection   // taken before any read
        return SuggestionDeps(
            similar: { request in try await limiter.run { try await client.similar(request) } },
            places: { [weak self] ids in
                guard let self else { throw CancellationError() }
                return try await self.request { try await $0.songPlaces(ids: ids, libraries: libraries) }
            },
            barredByPlace: { [weak self] place in self?.suggestionBarsPlace(place, aurral: aurral) ?? true },
            libraryRule: { [weak self] places in
                self?.suggestionRule(from: places, aurral: aurral)
                    ?? SuggestionLibraryRule(listed: nil, separate: [], libraryCount: 0, own: [])
            },
            barredIds: aurral,
            report: { [weak self] outcome in self?.noteAudioMuse(outcome, for: connection) })   // a replaced connection is ignored
    }
}

/// Where the + shows (plan decision 12): the user's own playlist, on the server's page. Elsewhere the rows still play.
enum SuggestionSection {
    static func showsPlus(editable: Bool, source: PageSource, fromPhone: Bool) -> Bool {
        editable && source == .server && !fromPhone
    }
}

/// Round 41 A3 (plan §4, final copy).
enum SuggestionCopy {
    static let heading = "Songs that would fit"
    static let newSongs = "New songs"
    static let showNewSongs = "Show new songs"
    static let loading = "Finding songs…"
    static let add = "Add"
    static func addPrompt(song: String, playlist: String) -> String { "Add \u{201C}\(song)\u{201D} to \u{201C}\(playlist)\u{201D}?" }
    static func addLabel(song: String, playlist: String) -> String { "Add \(song) to \(playlist)" }
    static let emptyPlaylist = "Add a song or two and suggestions will show here."
    static let none = "No suggestions for these songs yet."
    static let failed = "Couldn't find suggestions just now."
    static let tryAgain = "Try again"
    static let signedOut = "Suggestions need you to sign in again."
    static let openSettings = "Open Settings"
}
