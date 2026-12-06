import Foundation
import MagpieCore
import Playback

/// Round 30 B (owner, 2026-11-30): only the set number of downloads ever runs (owner item 4, D402–D403).
///
/// - The cap is the setting (1–6) in the foreground and the background alike (supersedes D48/R1's "every queued
///   download is handed to the session at once", which left them all running on return to the front).
/// - Tasks the system kept across a relaunch are requests on the wire: until a fetch claims one it holds a slot, and a
///   queued job whose task was kept claims it before anything new starts (claiming adds no request).
/// - Above the cap, for any reason, nothing new starts, and the excess runs that have had no byte yet go back to the
///   queue (no attempt counted; their partials and resume data are kept, as Pause all does). Runs already receiving
///   finish, so the count is back at the setting within at most that many songs. This runs at every pump, so on
///   return to the front, on a network change and when the setting changes too.
/// - A run with no byte 10 s after its start shows "Waiting to start" (the session may still be queueing it).
extension DownloadManager {
    /// D403: how long a run may go without a byte before Downloading now shows it as waiting to start.
    static let quietStart = Duration.seconds(10)

    /// The system's kept tasks of this scope that no run of Magpie's has claimed (none without the background
    /// session, or with "Download in the background" off: no fetch would claim them).
    func unclaimedKeptKeys(_ prefs: DownloadPreferences) -> Set<String> {
        guard prefs.downloadInBackground, let backgroundFetcher else { return [] }
        var keys = backgroundFetcher.unclaimedKeys(scope: scope)
        guard !keys.isEmpty else { return keys }
        for job in jobs where job.isRunning { keys.remove(fetchJob(job).key) }
        return keys
    }

    /// D402: runs above `cap` (counting the kept tasks not claimed) that have had no byte yet go back to the queue,
    /// the latest started first. A run that is receiving finishes.
    /// Fix round 1 (I1): never at the cost of progress: a run holding bytes from before (a partial or resume data for
    /// its key) or one that claimed a task the system kept (it may be receiving) is left to finish too.
    func drainExcess(cap: Int, unclaimed: Int) {
        var excess = jobs.count(where: \.isRunning) + unclaimed - cap
        guard excess > 0 else { return }
        let candidates = jobs.indices.filter { i in
            jobs[i].isRunning && jobs[i].needsNetwork && progress[jobs[i].id] == nil
                && !claimedRuns.contains(jobs[i].id) && !holdsPartial(jobs[i])
        }
        // Fix round 1 (M1): the latest started first.
        let latestFirst = candidates.sorted { (runStarts[jobs[$0].id] ?? .now) > (runStarts[jobs[$1].id] ?? .now) }
        for i in latestFirst where excess > 0 {
            guard case let .running(run) = jobs[i].state else { continue }
            jobs[i].state = .queued   // its run sees it is no longer current: nothing failed, no attempt counts
            runStarts[jobs[i].id] = nil
            tasks[run]?.cancel()
            excess -= 1
        }
    }

    /// Fix round 1 (I1): bytes kept for this job from an earlier run: a partial, resume data or a parked file.
    func holdsPartial(_ job: Job) -> Bool {
        if partialProgress[job.id] != nil { return true }
        let partials = PartialDownloads(directory: store.partialsDirectory), key = fetchJob(job).key
        let fm = FileManager.default
        return partials.partSize(key) > 0 || ["resume", "done"].contains { fm.fileExists(atPath: partials.url(key, $0).path) }
    }

    /// D403: a run started and given time to start, with no byte yet.
    /// R32 gate (D499): `progress` is read last, only for a run 10 s in with no byte, so Downloading now (which calls
    /// this) doesn't observe progress: a tick re-renders the row alone (review M4). `noteProgress` drops the run's
    /// start at its first byte, so a run that is receiving never reads it again.
    func isQuiet(_ job: Job) -> Bool {
        guard job.isRunning, let start = runStarts[job.id], quietClock() - start >= Self.quietStart else { return false }
        return progress[job.id] == nil
    }

    /// D403: a run that needs the network started now: after `quietStart` Downloading now looks again.
    func noteRunStarted(_ id: UUID) {
        runStarts[id] = quietClock()
        Task { [weak self] in
            try? await Task.sleep(for: Self.quietStart + .milliseconds(100))
            self?.quietTick &+= 1
        }
    }
}
