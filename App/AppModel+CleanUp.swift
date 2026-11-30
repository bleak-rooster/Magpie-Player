import AurralKit
import Foundation
import LidarrKit
import MagpieCore
import Observation
import Requests

/// Round 30 E (owner, 2026-11-30, item 9, Q1 ruled; D420–D422): "Clean up Requests and Finds" from Library › Requests'
/// and Finds' ⋯ menus. One confirmation, then, one at a time and each from a fresh read of the requests: Stop looking on
/// every request still on its way (`runner.cancel`), Not for me on every find not kept (`notForMeAsk` then `notForMe`,
/// the same path as the row's, so every Lidarr write goes through `LidarrWriteGate` and is confined by the ledger; the
/// dialog's wording carries Not for me's permanent-delete confirmation), then the finished requests, the let-go history
/// and the played marks of finds that are gone are forgotten, and the ledgers with nothing open (`Ledger.forgetFinished`).
/// Nothing new is sent: no new write shape. Never touched: kept music, the owner's own artists, Magpie's profiles, the
/// Finds folder setup, the change log. With changes not allowed only the finished requests are cleared. In Aurral only:
/// Stop on each of the user's requests still going (`stopAurralRequest`), then this phone's request list is forgotten
/// (`forgetAurralRequests`) and the rows cleared are hidden. Anything that couldn't be done stays listed and the summary
/// says so. Not in the car (D12).
///
/// Fix round 1 (task I1, security LL1/AM1): a plan is bound to the runner, the library account and (Aurral only) the
/// Aurral account it was read for; the run checks them at its start, before every write and every local forget, and
/// after every await, and stops (the rest counted as not done) as soon as one changed.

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

    // Fix round 1 (I1, LL1, AM1): what the plan was read for (`AppModel.boundCleanUp`).
    /// The request runner (one per session and Lidarr: a sign-out, another Lidarr or account rebuilds it).
    var runner: RequestRunner?
    /// The library account (`navidromeScope`).
    var scope: String?
    /// Aurral only: the Aurral account's key (`magpie.aurralOwnRequests.<account>`).
    var account: String?

    /// Items the run acts on (what is counted when it stops early).
    var itemCount: Int { kind == .aurralOnly ? aurralStopping.count : stopping.count + lettingGo.count }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.kind == b.kind && a.stopping == b.stopping && a.lettingGo == b.lettingGo
            && a.permanent == b.permanent && a.aurralStopping.map(\.id) == b.aurralStopping.map(\.id)
            && a.runner === b.runner && a.scope == b.scope && a.account == b.account
    }
}

/// The per-item steps of the clean-up. `AppModel.liveCleanUpSteps(_:)` is the per-row paths every time, on the plan's
/// runner; tests may stand in for the runner's world (round 30 E: the gate itself is pinned by the package's
/// `CleanUpSequenceTests` against `FakeLidarr`).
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

/// Fix round 1 (M1, LL3; M2): whether a clean-up is running (observed: both screens' menu items are disabled meanwhile),
/// and the one follow-up per runner (D422).
@MainActor @Observable final class CleanUpState {
    var running = false
    @ObservationIgnored var followTask: Task<Void, Never>?
    @ObservationIgnored weak var followRunner: RequestRunner?
    @ObservationIgnored var followIds: Set<RequestID> = []
    @ObservationIgnored var followDeadline = ContinuousClock.now
    @ObservationIgnored var followGeneration = 0
}

/// One `CleanUpState` per app model (AppModel's stored properties are another workstream's file).
@MainActor enum CleanUpStates {
    static var byModel: [ObjectIdentifier: CleanUpState] = [:]
}

extension AppModel {
    /// How long the clean-up follows the requests it stopped or let go while their own clean-up finishes (the runner's
    /// poll: Magpie's monitor undone, Lidarr's search drained, bounded by the runner itself), removing each from the list
    /// once it can go. What is still there after this stays listed (a later clean-up or its Remove takes it).
    nonisolated static let cleanUpFollowLimit: TimeInterval = 30 * 60
    nonisolated static let cleanUpFollowInterval: Duration = .seconds(5)
    /// Fix round 1 (c1): the Aurral rows a clean-up cleared, per Aurral account, newest last, bounded.
    nonisolated static let aurralClearedKeyPrefix = "magpie.aurralCleared."
    nonisolated static let aurralClearedCap = 2_000

    /// This app's clean-up state.
    var cleanUp: CleanUpState {
        let key = ObjectIdentifier(self)
        if let state = CleanUpStates.byModel[key] { return state }
        let state = CleanUpState()
        CleanUpStates.byModel[key] = state
        return state
    }

    /// Whether a clean-up is running for this app (observed).
    var cleanUpRunning: Bool { cleanUp.running }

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

    // MARK: - Binding (fix round 1: I1, LL1, AM1)

    /// The connected Aurral account's key (`AppModel+AurralRequests`' own-requests key, computed the same way).
    var cleanUpAurralAccount: String? { discover.connection.map { Self.aurralAccountKey($0) } }

    /// The plan bound to what it is read for now: the runner, the library account and the Aurral account.
    func boundCleanUp(_ plan: CleanUpPlan) -> CleanUpPlan {
        var plan = plan
        plan.runner = runner
        plan.scope = navidromeScope
        plan.account = cleanUpAurralAccount
        return plan
    }

    /// Everything the plan was read for is still so. `write`: also online (nothing is asked of a server offline).
    func cleanUpStillBound(_ plan: CleanUpPlan, write: Bool) -> Bool {
        guard session != nil, navidromeScope == plan.scope, !(write && isOffline) else { return false }
        switch plan.kind {
        case .aurralOnly:
            guard isAurralOnly, let account = plan.account else { return false }
            let key = Self.aurralOwnRequestsKeyPrefix + account
            return cleanUpAurralAccount == account && aurralGetting.ownAccount == key
        case .lidarr:
            return plan.runner != nil && runner === plan.runner
        }
    }

    // MARK: - The plan (read before the dialog; nothing is written)

    /// What the dialog will say: the requests and finds from a fresh read. With changes allowed and finds to let go, one
    /// find's Not for me check (a read) says whether the files can come back; if it can't be read, the dialog says they
    /// can't (the safer wording). Nil: nothing to offer (fix round 1 AL1: in Aurral only, also when the activity couldn't
    /// be read).
    func cleanUpPlan() async -> CleanUpPlan? {
        switch cleanUpOffered {
        case nil: return nil
        case .aurralRequests?:
            syncAurralOwn()
            let plan = boundCleanUp(CleanUpPlan(kind: .aurralOnly))
            aurralGetting.activityFailed = false
            await loadAurralActivity()
            guard cleanUpStillBound(plan, write: true), !aurralGetting.activityFailed, aurralGetting.activity != nil else {
                return nil
            }
            var bound = plan
            bound.aurralStopping = aurralRequestRows.filter(canStopAurralRequest)
            return bound
        case .requestsAndFinds?:
            let unbound = boundCleanUp(CleanUpPlan(kind: .lidarr(changesAllowed: false)))
            guard let runner = unbound.runner else { return nil }
            let allowed = await gate?.enabled ?? false
            guard cleanUpStillBound(unbound, write: false) else { return nil }
            guard allowed else { return unbound }
            let list = await runner.requests
            guard cleanUpStillBound(unbound, write: false) else { return nil }
            var plan = unbound
            plan.kind = .lidarr(changesAllowed: true)
            plan.stopping = list.filter { RequestCopy.canCancel($0.state) }.map(\.id)
            plan.lettingGo = Self.findsToLetGo(shelf: findsShelf(), requests: list)
            // A find with its request (asking a recovering one would put its request back before the owner said yes).
            if let first = plan.lettingGo.first(where: { if case .request = $0 { true } else { false } }),
               case .confirm(let check) = await cleanUpAsk(first) {
                plan.permanent = check.permanent
            } else {
                plan.permanent = !plan.lettingGo.isEmpty
            }
            return cleanUpStillBound(plan, write: false) ? plan : nil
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

    /// The per-row paths (D420), on the plan's runner. `ask` and `letGo` are the model's Not for me, which reads the
    /// model's runner when called: the run checks it is still the plan's right before each call (no await between).
    func liveCleanUpSteps(_ runner: RequestRunner) -> CleanUpSteps {
        CleanUpSteps(
            requests: { await runner.requests },
            stop: { [weak self] id in
                await runner.cancel(id)
                self?.pollRequests()
            },
            ask: { [weak self] find in await self?.cleanUpAsk(find) ?? .message(NotForMeCopy.unavailable) },
            letGo: { [weak self] confirm in _ = await self?.notForMe(confirm) },
            forget: { id in await runner.forget(id) },
            follow: { [weak self] ids in self?.followUntilForgotten(ids, runner: runner) })
    }

    /// Runs the confirmed clean-up and returns what to tell the owner ("All cleaned up." or how many couldn't be done).
    /// Nil: nothing ran (another clean-up is running: fix round 1 M1, a second confirm sends nothing).
    func runCleanUp(_ plan: CleanUpPlan, steps: CleanUpSteps? = nil) async -> String? {
        let state = cleanUp
        guard !state.running else { return nil }
        state.running = true
        defer { state.running = false }
        let failed: Int
        switch plan.kind {
        case .aurralOnly:
            failed = await runAurralCleanUp(plan)
        case .lidarr(let allowed):
            guard let runner = plan.runner, cleanUpStillBound(plan, write: false) else {
                return CleanUpCopy.result(couldNot: plan.itemCount)
            }
            failed = await runLidarrCleanUp(plan, allowed: allowed, steps: steps ?? liveCleanUpSteps(runner))
        }
        return CleanUpCopy.result(couldNot: failed)
    }

    private enum CleanUpWork {
        case stop(RequestID)
        case letGo(CleanUpPlan.Find)
    }

    /// Returns how many items couldn't be done (they stay listed). Stops at the first sign the plan is no longer bound.
    private func runLidarrCleanUp(_ plan: CleanUpPlan, allowed planned: Bool, steps: CleanUpSteps) async -> Int {
        // Fix round 1 (LL2): the switch as it is now; changes turned off since the dialog run the changes-off variant.
        var allowed = planned
        if planned {
            allowed = await gate?.enabled ?? false
            guard cleanUpStillBound(plan, write: false) else { return plan.itemCount }
        }
        var failed = 0
        var letGoSongs: Set<String> = []
        // Stopped or let go here: their own clean-up (the runner's next pass) must finish before they can leave the list.
        var actedOn: Set<RequestID> = []
        if allowed {
            let work = plan.stopping.map(CleanUpWork.stop) + plan.lettingGo.map(CleanUpWork.letGo)
            for (index, item) in work.enumerated() {
                let rest = work.count - index   // this one and those after it
                guard cleanUpStillBound(plan, write: true) else { return failed + rest }
                switch item {
                case .stop(let id):
                    let before = await steps.requests().first { $0.id == id }
                    guard cleanUpStillBound(plan, write: true) else { return failed + rest }
                    guard let before, RequestCopy.canCancel(before.state) else { continue }   // gone, arrived or ended
                    await steps.stop(id)
                    guard cleanUpStillBound(plan, write: false) else { return failed + rest - 1 }
                    let after = await steps.requests().first { $0.id == id }
                    guard cleanUpStillBound(plan, write: false) else { return failed + rest - 1 }
                    if let after, RequestCopy.canCancel(after.state) { failed += 1 } else { actedOn.insert(id) }
                case .letGo(let find):
                    switch await letGoOne(find, plan: plan, steps: steps) {
                    case .done(let id, let songs):
                        letGoSongs.formUnion(songs)
                        actedOn.insert(id)
                    case .gone: break
                    case .failed: failed += 1
                    case .unbound(let counted): return failed + rest - (counted ? 1 : 0)
                    }
                }
            }
        }
        // The finished requests leave the list (never a ready find, an open trial or anything with a follow-up owed:
        // `canBeRemoved`); one stopped or let go here leaves it once its own clean-up has finished.
        guard cleanUpStillBound(plan, write: false) else { return failed }
        let list = await steps.requests()
        var following: Set<RequestID> = []
        for r in list {
            guard cleanUpStillBound(plan, write: false) else { return failed }
            if r.canBeRemoved, !r.isLibraryTrial {
                await steps.forget(r.id)
            } else if actedOn.contains(r.id) {
                following.insert(r.id)
            }
        }
        guard cleanUpStillBound(plan, write: false) else { return failed }
        if !following.isEmpty { steps.follow(following) }
        // Changes not allowed: the dialog said only the finished requests are cleared, and the finds stay with their
        // history and marks. Otherwise the let-go history, the marks of finds that are gone, and (local files only, as at
        // sign-out) the ledgers with nothing open: forgetting them only ever narrows what Magpie may change later.
        guard allowed else { return failed }
        await forgetLetGoHistory()
        guard cleanUpStillBound(plan, write: false) else { return failed }
        forgetPlayedFindMarks(letGo: letGoSongs)
        Ledger.forgetFinished(in: dataDirectory)
        return failed
    }

    enum CleanUpLetGo: Equatable {
        /// Let go (or still going): the request, and the songs that left the shelf.
        case done(RequestID, Set<String>)
        /// Nothing to let go any more (let go with another song of its release, kept, or gone meanwhile).
        case gone
        case failed
        /// The plan is no longer bound; `counted`: this find was already acted on (not counted with the rest).
        case unbound(counted: Bool)
    }

    /// One find, through Not for me's own path: asked first from a fresh read (nothing written), then let go only if the
    /// dialog's wording covered it (a permanent delete the dialog didn't announce is not done).
    private func letGoOne(_ find: CleanUpPlan.Find, plan: CleanUpPlan, steps: CleanUpSteps) async -> CleanUpLetGo {
        if case .request(let id) = find {
            let r = await steps.requests().first { $0.id == id }
            guard cleanUpStillBound(plan, write: true) else { return .unbound(counted: false) }
            guard let r, Self.isLetGoFree(r) else { return .gone }   // dismissed with its release, kept, or under way
        }
        let asked = await steps.ask(find)
        guard cleanUpStillBound(plan, write: true) else { return .unbound(counted: false) }
        guard case .confirm(let check) = asked else { return .failed }
        guard !check.permanent || plan.permanent else { return .failed }
        let songs = requests.first { $0.id == check.request }.map(letGoSongIds) ?? []
        let confirm = NotForMeConfirm(request: check.request, message: check.message, permanent: check.permanent)
        await steps.letGo(confirm)
        guard cleanUpStillBound(plan, write: false) else { return .unbound(counted: true) }
        let after = await steps.requests().first { $0.id == check.request }
        guard cleanUpStillBound(plan, write: false) else { return .unbound(counted: true) }
        guard let after else { return .done(check.request, songs) }
        return after.state == .dismissed || after.notForMe != nil ? .done(check.request, songs) : .failed
    }

    /// The live `follow` (D422; fix round 1 M2: one follow per runner, later ids merged into it): while the runner's poll
    /// finishes the clean-up of what was stopped or let go, each is removed from the list (Remove's own path, `forget`,
    /// which checks `canBeRemoved` again) once it can go; for at most `cleanUpFollowLimit` after the latest ids, and only
    /// on this runner (a sign-out or another Lidarr ends it).
    private func followUntilForgotten(_ ids: Set<RequestID>, runner: RequestRunner) {
        let state = cleanUp
        state.followDeadline = ContinuousClock.now.advanced(by: .seconds(Self.cleanUpFollowLimit))
        if state.followTask != nil, state.followRunner === runner {
            state.followIds.formUnion(ids)
            return
        }
        state.followTask?.cancel()
        state.followRunner = runner
        state.followIds = ids
        state.followGeneration += 1
        let generation = state.followGeneration
        state.followTask = Task { [weak self, weak state] in
            defer {
                if let state, state.followGeneration == generation {
                    state.followTask = nil
                    state.followRunner = nil
                    state.followIds = []
                }
            }
            while let state, !state.followIds.isEmpty, ContinuousClock.now < state.followDeadline {
                guard self?.runner === runner else { return }
                self?.pollRequests()
                let list = await runner.requests
                guard self?.runner === runner else { return }
                state.followIds.formIntersection(list.map(\.id))
                for r in list where state.followIds.contains(r.id) && r.canBeRemoved && !r.isLibraryTrial {
                    guard self?.runner === runner else { return }
                    await runner.forget(r.id)
                    state.followIds.remove(r.id)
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
    private func forgetPlayedFindMarks(letGo songs: Set<String>) {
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

    /// Fix round 1 (c1): the rows a clean-up cleared for this Aurral account; `aurralRequestRows` leaves them out.
    var aurralClearedIds: Set<String> {
        guard let account = cleanUpAurralAccount else { return [] }
        return Set(appDefaults.stringArray(forKey: Self.aurralClearedKeyPrefix + account) ?? [])
    }

    /// Stop on each of the user's requests still going, then this phone's list is forgotten and the rows cleared are
    /// hidden. A request that couldn't be stopped stays this phone's (it stays listed, with its Stop). Fix round 1:
    /// bound to the Aurral account (AM1); the activity is read again first and only a row still on its way and the
    /// user's own is stopped (AM2); if it can't be read, nothing is stopped or forgotten (AL1).
    private func runAurralCleanUp(_ plan: CleanUpPlan) async -> Int {
        guard cleanUpStillBound(plan, write: true), let account = plan.account else { return plan.itemCount }
        aurralGetting.activityFailed = false
        await loadAurralActivity()
        guard cleanUpStillBound(plan, write: true), !aurralGetting.activityFailed, let fresh = aurralGetting.activity else {
            return plan.itemCount
        }
        var failed: [AurralActivity] = []
        for (index, planned) in plan.aurralStopping.enumerated() {
            guard cleanUpStillBound(plan, write: true) else { return failed.count + plan.aurralStopping.count - index }
            // Still on its way and the user's own, as Aurral says now.
            guard let row = fresh.first(where: { $0.id == planned.id }), canStopAurralRequest(row) else { continue }
            _ = await stopAurralRequest(row)
            guard cleanUpStillBound(plan, write: false) else { return failed.count + plan.aurralStopping.count - index - 1 }
            if !aurralGetting.stopped.contains(row.id) { failed.append(row) }
        }
        guard cleanUpStillBound(plan, write: false) else { return failed.count }
        let failedIds = Set(failed.map(\.id))
        // Re-review m1: a row still on its way that this run didn't stop (it came after the dialog, or had no id to stop
        // by) is never hidden: it stays listed with its Stop.
        let cleared = aurralRequestRows.filter { !failedIds.contains($0.id) && aurralRequestState($0) != .onTheWay }.map(\.id)
        let stopped = aurralGetting.stopped
        let own = aurralGetting.own
        forgetAurralRequests()
        syncAurralOwn()
        aurralGetting.stopped = stopped   // Aurral may still list them as on their way a while
        let clearedKey = Self.aurralClearedKeyPrefix + account
        let before = appDefaults.stringArray(forKey: clearedKey) ?? []
        appDefaults.set(Array((before.filter { !cleared.contains($0) } + cleared).suffix(Self.aurralClearedCap)),
                        forKey: clearedKey)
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
