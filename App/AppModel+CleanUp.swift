import AurralKit
import Foundation
import LidarrKit
import MagpieCore
import Requests

/// Round 30 E (owner, 2026-11-30, item 9, Q1 ruled; D420, D421): "Clean up Requests and Finds" from Library › Requests'
/// and Finds' ⋯ menus. One confirmation, then, one at a time and each from a fresh read of the requests: Stop looking on
/// every request still on its way (`runner.cancel`), Not for me on every find not kept (`notForMeAsk` then `notForMe`,
/// the same path as the row's, so every Lidarr write goes through `LidarrWriteGate` and is confined by the ledger; the
/// dialog's wording carries Not for me's permanent-delete confirmation), then the finished requests, the let-go history
/// and the played marks of finds that are gone are forgotten, and the ledgers with nothing open (`Ledger.forgetFinished`).
/// Nothing new is sent: no new write shape. Never touched: kept music, the owner's own artists, Magpie's profiles, the
/// Finds folder setup, the change log. With changes not allowed only the finished requests are cleared. In Aurral only:
/// Stop on each of the user's requests still going (`stopAurralRequest`), then this phone's request list is forgotten
/// (`forgetAurralRequests`). Anything that couldn't be done stays listed and the summary says so. Not in the car (D12).

/// What the menu offers.
enum CleanUpVariant: Equatable {
    /// Library › Requests and Finds with a Lidarr: requests and finds.
    case requestsAndFinds
    /// Aurral only: the user's requests.
    case aurralRequests
}

/// What the confirmation says and what the clean-up will do, read just before the dialog shows.
struct CleanUpPlan: Equatable, Identifiable {
    /// A find to let go: its ready request, or (round 18) a song no request is on any more, whose request is put back
    /// first (`notForMeAsk(recovering:)`).
    enum Find: Equatable {
        case request(RequestID)
        case recovering(Song)
    }

    enum Kind: Equatable {
        /// With a Lidarr; `changesAllowed` false: only the finished requests are cleared.
        case lidarr(changesAllowed: Bool)
        case aurralOnly
    }

    let id = UUID()
    var kind: Kind
    /// Requests still on their way (Stop looking).
    var stopping: [RequestID] = []
    /// Finds not kept (Not for me), one per release (Not for me lets the whole release go).
    var lettingGo: [Find] = []
    /// The let-go deletes files for good (Lidarr's recycle bin is unset, or it couldn't be read: the safer wording).
    var permanent = false
    /// Aurral only: the user's requests still going (Stop).
    var aurralStopping: [AurralActivity] = []

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.kind == b.kind && a.stopping == b.stopping && a.lettingGo == b.lettingGo
            && a.permanent == b.permanent && a.aurralStopping.map(\.id) == b.aurralStopping.map(\.id)
    }
}

/// The per-item steps of the clean-up. `AppModel.liveCleanUpSteps` is the per-row paths every time; tests may stand in
/// for the runner's world (round 30 E: the gate itself is pinned by the package's `CleanUpSequenceTests` against
/// `FakeLidarr`).
@MainActor struct CleanUpSteps {
    /// The requests as the runner holds them now (fresh before every item).
    var requests: () async -> [MagpieRequest]
    var stop: (RequestID) async -> Void
    var ask: (CleanUpPlan.Find) async -> AppModel.NotForMeAsk
    var letGo: (NotForMeConfirm) async -> Void
    var forget: (RequestID) async -> Void
    /// The requests just stopped or let go whose own clean-up hasn't finished: each leaves the list once it has.
    var follow: (Set<RequestID>) -> Void
}

/// One clean-up at a time per app (both screens offer it).
@MainActor enum CleanUpRuns {
    static var running: Set<ObjectIdentifier> = []
}

extension AppModel {
    /// How long the clean-up follows the requests it stopped or let go while their own clean-up finishes (the runner's
    /// poll: Magpie's monitor undone, Lidarr's search drained, bounded by the runner itself), removing each from the list
    /// once it can go. What is still there after this stays listed (a later clean-up or its Remove takes it).
    nonisolated static let cleanUpFollowLimit: TimeInterval = 30 * 60
    nonisolated static let cleanUpFollowInterval: Duration = .seconds(5)

    // MARK: - Whether to offer (D420, plan §5.6)

    /// The ⋯ menu's item, or nil: hidden offline, without a Lidarr in use (Navidrome alone, Navidrome + Aurral), and when
    /// there's nothing to clean up. In Aurral only, the requests variant.
    var cleanUpOffered: CleanUpVariant? {
        guard session != nil, !isOffline else { return nil }
        if isAurralOnly {
            let own = aurralOwnIsCurrent && !(aurralGetting.own.jobIds.isEmpty && aurralGetting.own.albumIds.isEmpty)
            return own || !aurralRequestRows.isEmpty ? .aurralRequests : nil
        }
        guard lidarrInUse, runner != nil else { return nil }
        let something = !requests.isEmpty || !findSongs.isEmpty || !letGo.history.isEmpty
        return something ? .requestsAndFinds : nil
    }

    /// Whether a clean-up is running for this app.
    var cleanUpRunning: Bool { CleanUpRuns.running.contains(ObjectIdentifier(self)) }

    // MARK: - The plan (read before the dialog; nothing is written)

    /// What the dialog will say: the requests and finds from a fresh read. With changes allowed and finds to let go, one
    /// find's Not for me check (a read) says whether the files can come back; if it can't be read, the dialog says they
    /// can't (the safer wording). Nil: nothing to offer.
    func cleanUpPlan() async -> CleanUpPlan? {
        switch cleanUpOffered {
        case nil: return nil
        case .aurralRequests?:
            await loadAurralActivity()
            return CleanUpPlan(kind: .aurralOnly, aurralStopping: aurralRequestRows.filter(canStopAurralRequest))
        case .requestsAndFinds?:
            guard let runner else { return nil }
            let allowed = await gate?.enabled ?? false
            guard allowed else { return CleanUpPlan(kind: .lidarr(changesAllowed: false)) }
            let list = await runner.requests
            var plan = CleanUpPlan(kind: .lidarr(changesAllowed: true))
            plan.stopping = list.filter { RequestCopy.canCancel($0.state) }.map(\.id)
            plan.lettingGo = Self.findsToLetGo(shelf: findsShelf(), requests: list)
            // A find with its request (asking a recovering one would put its request back before the owner said yes).
            if let first = plan.lettingGo.first(where: { if case .request = $0 { true } else { false } }),
               case .confirm(let check) = await cleanUpAsk(first) {
                plan.permanent = check.permanent
            } else {
                plan.permanent = !plan.lettingGo.isEmpty
            }
            return plan
        }
    }

    /// Every find not kept, once per release: the shelf's songs whose Not for me goes through a ready request (or that
    /// need their request put back first, round 18), and ready finds the shelf hasn't listed yet.
    nonisolated static func findsToLetGo(shelf: FindsShelf, requests: [MagpieRequest]) -> [CleanUpPlan.Find] {
        var finds: [CleanUpPlan.Find] = []
        var seenRequests: Set<RequestID> = []
        var seenAlbums: Set<String> = []
        // A kept find (or one being kept) is never let go, even if the shelf still lists its song.
        let kept = requests.filter { $0.state == .kept || $0.keep != nil || $0.keepNeedsAttention }
        let keptSongs = Set(kept.compactMap(\.songId))
        for item in shelf.newFinds + shelf.finds {
            if keptSongs.contains(item.song.id) { continue }
            if let album = item.song.albumId, seenAlbums.contains(album) { continue }
            if let id = item.notForMeRequest {
                guard !seenRequests.contains(id) else { continue }
                seenRequests.insert(id)
                finds.append(.request(id))
            } else if item.needsRecovery {
                finds.append(.recovering(item.song))
            } else {
                continue
            }
            if let album = item.song.albumId { seenAlbums.insert(album) }
        }
        // A ready find whose song isn't on the shelf yet (the Finds library not read again since): through its request.
        let onShelf = Set((shelf.newFinds + shelf.finds).map(\.song.id))
        var lidarrAlbums: Set<Int> = []
        for r in requests where Self.isLetGoFree(r) && !seenRequests.contains(r.id) {
            if let song = r.songId, onShelf.contains(song) { continue }   // its release is there already
            guard let album = r.albumId, !lidarrAlbums.contains(album) else { continue }
            lidarrAlbums.insert(album)
            seenRequests.insert(r.id)
            finds.append(.request(r.id))
        }
        return finds
    }

    /// A ready find with nothing under way for it (`FindsShelf.notForMeRequest`'s rule; the runner proves the rest).
    nonisolated static func isLetGoFree(_ r: MagpieRequest) -> Bool {
        r.state == .ready && r.isFind && r.lidarrArtistId != nil && r.albumId != nil && r.keep == nil
            && !r.keepNeedsAttention && r.notForMe == nil && !r.notForMeNeedsAttention
    }

    private func cleanUpAsk(_ find: CleanUpPlan.Find) async -> NotForMeAsk {
        switch find {
        case .request(let id): await notForMeAsk(id)
        case .recovering(let song): await notForMeAsk(recovering: song)
        }
    }

    // MARK: - The clean-up (after the confirmation)

    /// The per-row paths (D420).
    var liveCleanUpSteps: CleanUpSteps {
        CleanUpSteps(
            requests: { [weak self] in await self?.runner?.requests ?? [] },
            stop: { [weak self] id in await self?.cancelRequest(id) },
            ask: { [weak self] find in await self?.cleanUpAsk(find) ?? .message(NotForMeCopy.unavailable) },
            letGo: { [weak self] confirm in _ = await self?.notForMe(confirm) },
            forget: { [weak self] id in await self?.forgetRequest(id) },
            follow: { [weak self] ids in self?.followUntilForgotten(ids) })
    }

    /// Runs the confirmed clean-up and returns what to tell the owner ("All cleaned up." or how many couldn't be done).
    /// Nil: nothing ran (another clean-up is running, or the account changed).
    func runCleanUp(_ plan: CleanUpPlan, steps: CleanUpSteps? = nil) async -> String? {
        let me = ObjectIdentifier(self)
        guard !CleanUpRuns.running.contains(me) else { return nil }
        CleanUpRuns.running.insert(me)
        defer { CleanUpRuns.running.remove(me) }
        let failed: Int
        switch plan.kind {
        case .aurralOnly: failed = await runAurralCleanUp(plan)
        case .lidarr(let allowed):
            guard let runner else { return nil }
            failed = await runLidarrCleanUp(plan, allowed: allowed, runner: runner, steps: steps ?? liveCleanUpSteps)
        }
        return CleanUpCopy.result(couldNot: failed)
    }

    /// Returns how many items couldn't be done (they stay listed).
    private func runLidarrCleanUp(_ plan: CleanUpPlan, allowed: Bool, runner: RequestRunner, steps: CleanUpSteps) async -> Int {
        var failed = 0
        var letGoSongs: Set<String> = []
        // The account or Lidarr changed, or the phone went offline: nothing more is asked of anything.
        func stillHere() -> Bool { self.runner === runner && !isOffline }
        // Stopped or let go here: their own clean-up (the runner's next pass) must finish before they can leave the list.
        var actedOn: Set<RequestID> = []
        if allowed {
            for id in plan.stopping {
                guard stillHere() else { failed += 1; continue }
                guard let r = await steps.requests().first(where: { $0.id == id }) else { continue }   // gone already
                guard RequestCopy.canCancel(r.state) else { continue }   // arrived or ended meanwhile: nothing to stop
                await steps.stop(id)
                if let after = await steps.requests().first(where: { $0.id == id }), RequestCopy.canCancel(after.state) {
                    failed += 1
                } else {
                    actedOn.insert(id)
                }
            }
            for find in plan.lettingGo {
                guard stillHere() else { failed += 1; continue }
                switch await letGoOne(find, permanentAllowed: plan.permanent, steps: steps) {
                case .done(let id, let songs):
                    letGoSongs.formUnion(songs)
                    actedOn.insert(id)
                case .gone: break
                case .failed: failed += 1
                }
            }
        }
        guard self.runner === runner else { return failed }
        // The finished requests leave the list (never a ready find, an open trial or anything with a follow-up owed:
        // `canBeRemoved`); one stopped or let go here leaves it once its own clean-up has finished.
        var following: Set<RequestID> = []
        for r in await steps.requests() {
            if r.canBeRemoved, !r.isLibraryTrial {
                await steps.forget(r.id)
            } else if actedOn.contains(r.id) {
                following.insert(r.id)
            }
        }
        if !following.isEmpty { steps.follow(following) }
        // Changes not allowed: the dialog said only the finished requests are cleared, and the finds stay with their
        // history and marks. Otherwise the let-go history, the marks of finds that are gone, and (local files only, as at
        // sign-out) the ledgers with nothing open: forgetting them only ever narrows what Magpie may change later.
        guard allowed else { return failed }
        await forgetLetGoHistory()
        await forgetPlayedFindMarks(letGo: letGoSongs)
        Ledger.forgetFinished(in: dataDirectory)
        return failed
    }

    enum CleanUpLetGo: Equatable {
        /// Let go (or still going): the request, and the songs that left the shelf.
        case done(RequestID, Set<String>)
        /// Nothing to let go any more (let go with another song of its release, kept, or gone meanwhile).
        case gone
        case failed
    }

    /// One find, through Not for me's own path: asked first from a fresh read (nothing written), then let go only if the
    /// dialog's wording covered it (a permanent delete the dialog didn't announce is not done).
    private func letGoOne(_ find: CleanUpPlan.Find, permanentAllowed: Bool, steps: CleanUpSteps) async -> CleanUpLetGo {
        if case .request(let id) = find {
            guard let r = await steps.requests().first(where: { $0.id == id }), Self.isLetGoFree(r) else {
                return .gone   // dismissed with its release, kept, or under way
            }
        }
        guard case .confirm(let check) = await steps.ask(find) else { return .failed }
        guard !check.permanent || permanentAllowed else { return .failed }
        let songs = requests.first { $0.id == check.request }.map(letGoSongIds) ?? []
        let confirm = NotForMeConfirm(request: check.request, message: check.message, permanent: check.permanent)
        await steps.letGo(confirm)
        let after = await steps.requests().first { $0.id == check.request }
        guard let after else { return .done(check.request, songs) }
        return after.state == .dismissed || after.notForMe != nil ? .done(check.request, songs) : .failed
    }

    /// The live `follow`: while the runner's poll finishes the clean-up of what was stopped or let go, each is removed
    /// from the list (Remove's own path, `forget`, which checks `canBeRemoved` again) once it can go; for at most
    /// `cleanUpFollowLimit`, and only on this runner (a sign-out or another Lidarr ends it).
    private func followUntilForgotten(_ ids: Set<RequestID>) {
        guard let runner else { return }
        Task { [weak self] in
            let deadline = ContinuousClock.now.advanced(by: .seconds(Self.cleanUpFollowLimit))
            var left = ids
            while !left.isEmpty, ContinuousClock.now < deadline {
                guard self?.runner === runner else { return }
                self?.pollRequests()
                let list = await runner.requests
                left.formIntersection(list.map(\.id))
                for r in list where left.contains(r.id) && r.canBeRemoved && !r.isLibraryTrial {
                    guard self?.runner === runner else { return }
                    await runner.forget(r.id)
                    left.remove(r.id)
                }
                do { try await Task.sleep(for: Self.cleanUpFollowInterval) } catch { return }
            }
        }
    }

    /// Finds › Recently let go is forgotten; a playlist clean-up still unfinished is kept (it finishes later).
    private func forgetLetGoHistory() async {
        let open = letGo.jobs.filter { $0.finishedAt == nil }
        guard open.count != letGo.jobs.count else { return }
        letGo.jobs = open
        try? await letGo.store?.save(open)
    }

    /// The played marks of finds that are gone (let go now, or no longer in the Finds library as last read) are forgotten;
    /// a find that stays keeps its mark (it isn't new again).
    private func forgetPlayedFindMarks(letGo songs: Set<String>) async {
        guard let scope = navidromeScope else { return }
        let stays = Set(findSongs.map(\.id)).subtracting(songs)
        let kept = playedFinds.intersection(stays)
        guard kept != playedFinds else { return }
        playedFinds = kept
        if kept.isEmpty {
            appDefaults.removeObject(forKey: Self.playedFindsKey(scope))
        } else {
            appDefaults.set(Array(kept), forKey: Self.playedFindsKey(scope))
        }
    }

    // MARK: - Aurral only

    /// Stop on each of the user's requests still going, then this phone's list is forgotten. A request that couldn't
    /// be stopped stays this phone's (it stays listed, with its Stop).
    private func runAurralCleanUp(_ plan: CleanUpPlan) async -> Int {
        syncAurralOwn()
        let account = aurralGetting.ownAccount
        var failed: [AurralActivity] = []
        for item in plan.aurralStopping {
            guard aurralGetting.ownAccount == account, !isOffline else { failed.append(item); continue }
            guard canStopAurralRequest(item) else { continue }   // stopped or finished meanwhile
            _ = await stopAurralRequest(item)
            if !aurralGetting.stopped.contains(item.id) { failed.append(item) }
        }
        guard aurralGetting.ownAccount == account else { return failed.count }
        let stopped = aurralGetting.stopped
        let own = aurralGetting.own
        forgetAurralRequests()
        syncAurralOwn()
        aurralGetting.stopped = stopped   // Aurral may still list them as on their way a while
        if !failed.isEmpty, let key = aurralGetting.ownAccount {
            for item in failed {
                if item.isAlbum, let album = item.albumId {
                    aurralGetting.own.add(jobs: own.albumJobs[album] ?? [], album: album)
                } else if let job = item.jobId {
                    aurralGetting.own.add(jobs: [job])
                }
            }
            if let data = try? JSONEncoder().encode(aurralGetting.own) { appDefaults.set(data, forKey: key) }
        }
        await loadAurralActivity()
        return failed.count
    }
}
