import Foundation
import MagpieCore
import Playback
import Testing
@testable import Magpie

/// Round 30 B (owner item 4): a background fetcher the test drives. Each fetch waits until the test finishes it (or it
/// is cancelled); it counts what is in flight, and can say it received bytes. `adopted` are keys of tasks the system
/// kept across a relaunch that no fetch has claimed yet.
final class CountingResumableFetcher: ResumableAudioFetching, @unchecked Sendable {
    private let lock = NSLock()
    private let directory: URL
    private var _inFlight: [String: FetchProgress] = [:]
    private var _maxInFlight = 0
    private var _started: [String] = []
    private var _cancelled: [String] = []
    private var _finished: Set<String> = []
    private var _waiting: [String: CheckedContinuation<Void, Error>] = [:]
    private var _adopted: Set<String> = []
    private var _retained: [Set<String>] = []

    init(directory: URL) { self.directory = directory }

    var inFlight: Int { lock.withLock { _inFlight.count } }
    var inFlightKeys: Set<String> { lock.withLock { Set(_inFlight.keys) } }
    var maxInFlight: Int { lock.withLock { _maxInFlight } }
    var started: [String] { lock.withLock { _started } }
    var cancelled: [String] { lock.withLock { _cancelled } }
    var retained: [Set<String>] { lock.withLock { _retained } }
    func adopt(_ keys: Set<String>) { lock.withLock { _adopted = keys } }

    /// Reports `received` bytes for the fetch of `key` (as the session's progress callback would).
    func receive(_ key: String, _ received: Int64 = 1000) {
        let report = lock.withLock { _inFlight[key] }
        report?(received, 10_000)
    }

    /// Lets the fetch of `key` deliver its file (fix round 1, M3: a continuation, no polling).
    func finish(_ key: String) {
        let waiter: CheckedContinuation<Void, Error>? = lock.withLock {
            _finished.insert(key)
            return _waiting.removeValue(forKey: key)
        }
        waiter?.resume()
    }

    func fetch(_ url: URL, allowsCellular: Bool) async throws -> (file: URL, mimeType: String?) {
        throw URLError(.unsupportedURL)
    }

    func fetch(_ url: URL, job: FetchJob, allowsCellular: Bool, progress: @escaping FetchProgress) async throws
        -> (file: URL, mimeType: String?) {
        lock.withLock {
            _adopted.remove(job.key)   // claimed
            _inFlight[job.key] = progress
            _started.append(job.key)
            _maxInFlight = max(_maxInFlight, _inFlight.count + _adopted.count)
        }
        defer { lock.withLock { _ = _inFlight.removeValue(forKey: job.key) } }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let now: Result<Void, Error>? = lock.withLock {
                    if _finished.contains(job.key) { return .success(()) }
                    if Task.isCancelled { _cancelled.append(job.key); return .failure(CancellationError()) }
                    _waiting[job.key] = continuation
                    return nil
                }
                if let now { continuation.resume(with: now) }
            }
        } onCancel: {
            let waiter: CheckedContinuation<Void, Error>? = lock.withLock {
                guard let waiter = _waiting.removeValue(forKey: job.key) else { return nil }
                _cancelled.append(job.key)
                return waiter
            }
            waiter?.resume(throwing: CancellationError())
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "bg-\(UUID().uuidString).tmp")
        try Data(count: 1000).write(to: file)
        return (file, "audio/mpeg")
    }

    func reconcile(_ keys: Set<String>, scope: String, partials: URL) async {}
    func retain(_ keys: Set<String>, scope: String, partials: URL) { lock.withLock { _retained.append(keys) } }
    func invalidate() {}
    func unclaimedKeys(scope: String) -> Set<String> { lock.withLock { _adopted } }
}

/// Round 30 B (owner item 4, D402–D403): only the set number of downloads ever runs, after leaving and returning to the
/// app too, and anything above it drains back to the setting.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class DownloadConcurrencyTests {
    /// The preferences the manager reads (a box: the manager may outlive the test's instance).
    @MainActor final class PrefsBox {
        var value = DownloadPreferences.defaultValue
    }

    let tmp = FileManager.default.temporaryDirectory.appending(path: "DownloadConcurrencyTests-\(UUID().uuidString)")
    let box = PrefsBox()
    var prefs: DownloadPreferences {
        get { box.value }
        set { box.value = newValue }
    }

    deinit { try? FileManager.default.removeItem(at: tmp) }

    init() {
        box.value.downloadInBackground = true
        box.value.concurrent = 2
    }

    func makeManager() async -> (DownloadManager, CountingResumableFetcher) {
        let background = CountingResumableFetcher(directory: tmp.appending(path: "fetched"))
        let manager = DownloadManager(
            store: AudioStore(root: tmp.appending(path: "Magpie-root"), scope: "r30b"),
            fetcher: FakeFetcher(directory: tmp.appending(path: "fg")),
            network: FakeNetwork(.wifi), preferences: { [box] in box.value },
            url: { song, q in URL(string: "http://music.example/rest/stream?id=\(song.id)&format=\(q.format)")! },
            coverURL: { _ in nil },
            backgroundFetcher: background)
        await manager.start()
        return (manager, background)
    }

    func songs(_ count: Int, prefix: String = "s") -> [Song] {
        (1...count).map { Song(id: "\(prefix)\($0)", title: "T\($0)", artist: "A", artistId: "ar1", album: "Album",
                               albumId: "a1", duration: 200, bitRate: 320) }
    }

    func key(_ id: String) -> String { PartialDownloads.key(songId: id, quality: .original) }

    func running(_ m: DownloadManager) -> Int { m.jobs.count { $0.isRunning } }

    /// Downloading now's rows that say "Downloading".
    func shownDownloading(_ m: DownloadManager) -> Int { m.activity.count { $0.isRunning } }

    @Test func backgroundRoundTripKeepsTheCap() async {
        let (m, f) = await makeManager()
        m.download(songs(8), reason: .song)
        #expect(await eventually { f.inFlight == 2 })
        m.setPresence(active: false, background: true)
        #expect(running(m) <= 2, "in the background too, only the set number is handed out")
        m.setPresence(active: true, background: false)
        #expect(running(m) <= 2, "back in front: still the set number")
        #expect(shownDownloading(m) <= 2)
        for i in 1...8 {
            f.finish(key("s\(i)"))
            #expect(running(m) <= 2)
        }
        await m.settled()
        #expect(f.maxInFlight <= 2, "never more than the set number at once (was 8)")
        #expect(m.status(for: songs(8).map(\.id)) == .downloaded)
    }

    @Test func excessDrainsBackToTheCap() async {
        prefs.concurrent = 5
        let (m, f) = await makeManager()
        m.download(songs(8), reason: .song)
        #expect(await eventually { f.inFlight == 5 })
        for i in 1...3 { f.receive(key("s\(i)")) }   // three receiving, two with no bytes yet
        #expect(await eventually { m.progress.count == 3 })
        prefs.concurrent = 2
        m.retryWaiting()   // what a changed setting does
        #expect(running(m) == 3, "the two with no bytes went back to the queue; the three receiving go on")
        #expect(await eventually { f.inFlight == 3 })
        f.finish(key("s1"))
        #expect(await eventually { f.inFlight == 2 })
        #expect(f.started.count == 5, "at the cap: nothing new starts")
        f.finish(key("s2"))
        #expect(await eventually { f.started.count == 6 }, "under the cap: the next one starts")
        #expect(await eventually { f.inFlight == 2 })
        #expect(running(m) == 2)
    }

    @Test func adoptedTasksHoldSlots() async {
        let (m, f) = await makeManager()
        f.adopt([key("s3"), key("s4"), key("z9")])   // kept by the system across a relaunch; z9's job isn't known yet
        m.download(songs(4), reason: .song)
        #expect(await eventually { f.inFlight == 2 })
        #expect(f.inFlightKeys == [key("s3"), key("s4")], "the kept tasks are claimed first; nothing new is started")
        #expect(f.maxInFlight <= 3, "z9 holds its slot until claimed: never more than the set number plus it")
        f.finish(key("s3"))
        #expect(await eventually { m.status(for: ["s3"]) == .downloaded && !m.jobs.contains { $0.songId == "s3" } })
        #expect(running(m) == 1 && f.started.count == 2, "s4 and the kept z9 fill the two slots: s1 waits")
        f.adopt([])   // z9 ended in the system
        m.pump()
        #expect(await eventually { f.inFlight == 2 })
        #expect(f.maxInFlight <= 3)
    }

    @Test func pullBackCountsNoAttempt() async {
        prefs.concurrent = 4
        let (m, f) = await makeManager()
        m.download(songs(4), reason: .song)
        #expect(await eventually { f.inFlight == 4 })
        prefs.concurrent = 2
        m.retryWaiting()
        #expect(await eventually { f.cancelled.count == 2 })
        let queued = m.jobs.filter { $0.state == .queued }
        #expect(queued.count == 2)
        #expect(queued.allSatisfy { $0.connectionAttempts == 0 && !$0.awaitingVerdict }, "no attempt counted")
        #expect(m.failed.isEmpty && m.activity.allSatisfy { !$0.isFailed })
        let kept = Set(queued.map { key($0.songId) })
        m.prunePartials()   // fix round 1 (M2): what a prune would keep, asked for directly
        #expect(f.retained.last.map { kept.isSubset(of: $0) } == true, "their partials and resume data are kept")
    }

    /// Fix round 1 (I1): tasks the system kept are never drained: they may be receiving. The count returns to the cap
    /// as they finish.
    @Test func claimedKeptTasksAreNeverDrained() async {
        let (m, f) = await makeManager()
        f.adopt([key("s1"), key("s2"), key("s3")])
        m.download(songs(4), reason: .song)
        #expect(await eventually { f.inFlight == 3 }, "all three kept tasks are claimed")
        m.pump()   // above the cap, no progress reported yet
        #expect(f.cancelled.isEmpty, "none is cancelled")
        #expect(running(m) == 3)
        f.finish(key("s1"))
        #expect(await eventually { m.status(for: ["s1"]) == .downloaded && !m.jobs.contains { $0.songId == "s1" } })
        #expect(running(m) <= 2 && !f.started.contains(key("s4")), "back at the cap: s4 waits")
        f.finish(key("s2"))
        #expect(await eventually { f.started.contains(key("s4")) })
        #expect(running(m) <= 2)
    }

    /// Fix round 1 (I1): a run holding bytes from before (resume data) is never drained; one without is.
    @Test func aRunWithAPartialIsNeverDrained() async throws {
        prefs.concurrent = 3
        let (m, f) = await makeManager()
        m.download(songs(3), reason: .song)
        #expect(await eventually { f.inFlight == 3 })
        try PartialDownloads(directory: m.store.partialsDirectory).saveResumeData(Data(count: 10), key: key("s3"))
        prefs.concurrent = 2
        m.retryWaiting()
        #expect(await eventually { f.cancelled == [key("s2")] }, "the latest without bytes goes back, not s3")
        #expect(f.inFlightKeys.contains(key("s3")))
        #expect(m.jobs.first { $0.songId == "s3" }?.isRunning == true)
    }

    @Test func capChangeAppliesAtOnce() async {
        prefs.concurrent = 4
        let (m, f) = await makeManager()
        m.download(songs(6), reason: .song)
        #expect(await eventually { f.inFlight == 4 })
        prefs.concurrent = 2
        m.retryWaiting()
        #expect(running(m) == 2, "at once, not after the four have finished")
        prefs.concurrent = 3
        m.retryWaiting()
        #expect(await eventually { f.inFlight == 3 }, "a raised cap starts more at once")
    }

    @Test func shownCountNeverAboveCap() async {
        let (m, f) = await makeManager()
        var now = ContinuousClock.now
        m.quietClock = { now }
        m.download(songs(4), reason: .song)
        #expect(await eventually { f.inFlight == 2 })
        #expect(shownDownloading(m) == 2)
        now += .seconds(11)
        #expect(shownDownloading(m) == 0, "no byte for 10 s: shown as waiting to start")
        #expect(m.activity.filter { $0.phase == .queued }.count == 4)
        #expect(m.activity.first { $0.metadata.songId == "s1" }?.text == "Waiting to start")
        f.receive(key("s1"))
        #expect(await eventually { self.shownDownloading(m) == 1 }, "bytes arriving: Downloading again")
        m.setPresence(active: false, background: true)
        m.setPresence(active: true, background: false)
        #expect(shownDownloading(m) <= 2)
    }
}
