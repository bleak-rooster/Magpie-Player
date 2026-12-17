import AurralKit
import Foundation
import MagpieCore

/// Round 40 A2 (owner, 2026-12-15): "when you create a playlists for trending … ensure that it is kept up to date with
/// whatever trending shows. It should not be a static playlist" (D588–D593). The app's half of A1's live charts
/// (`AurralKit/LiveCharts.swift`): what the screens show, Make a live playlist, keeping every client-kept chart up after
/// each status read, Update now and Delete. The old chart playlists' migration is `AppModel+LiveChartMigration.swift`.
///
/// - A live chart is a role one of the user's Aurral playlists plays (A1's `LiveChartRole`), read from each status:
///   Aurral's synced import of a country's or the worldwide chart on Aurral 3 (**server-kept**: Aurral follows it every
///   day, with no app open), or a chart flow (**client-kept**: a genre chart, or any chart on 2.13), which an open Magpie
///   follows after each status read. Nothing about it lives only on this device but the marks below (D588).
/// - A client-kept chart follows its chart here once the owner said so on this device: "Make them live" (the
///   migration's consent, asked once) or Make a live playlist on that chart. Until then its chart flow stays as it was
///   (D319's keep-up of its N, when its chart is read), because becoming live gives it the whole chart and puts hand
///   edits back in line (plan §3.1 (6), owner Q2) (D588).
/// - Every write is the owner's tap or after their consent, with Aurral set up, online and the playlist permission
///   (accessFlow / accessPlaylists); otherwise live charts show read only (four setups, plan §4). The TV links none of
///   this (PD10). No Lidarr write; no Deezer or Apple host (the chart is read through Aurral).
extension AppModel {
    // MARK: - What the screens show

    /// The chart table A1's roles read: each country's and the worldwide chart's Deezer playlist (the bundled
    /// `ChartPlaylists.json`), the charts' own names (Deezer's English "Top <Country>", the charts read this session, the
    /// server's genre charts as "Top <genre>") and the chart flows this device made (its book).
    var liveChartTable: LiveChartTable {
        var playlists: [String: String] = [:]
        for (code, id) in AurralFeeds.chartPlaylists { playlists[id] = TrendingChart.country(code).key }
        if let id = AurralFeeds.worldwideChartPlaylist { playlists[id] = TrendingChart.worldwide.key }
        var names = Self.liveChartEnglishNames
        guard let feeds = aurralFeeds else { return LiveChartTable(playlists: playlists, names: names) }
        for genre in feeds.trending?.genres ?? [] { names["Top \(genre.name)"] = TrendingChart.genre(genre.id).key }
        for page in feeds.chartPages.values { names[Self.chartFlowName(page)] = page.chart.key }
        if let chart = feeds.trending?.chart, let name = feeds.trending?.chartName {
            names[Self.chartFlowName(ChartPage(chart: chart, name: name, songs: [], playlistId: nil, libraryPlaylistId: nil))] = chart.key
        }
        var flows: [String: String] = [:]
        for flow in feeds.chartFlows.flows { flows[flow.playlistId] = flow.chartKey }
        return LiveChartTable(playlists: playlists, names: names, flows: flows)
    }

    /// Deezer names its charts in English ("Top Worldwide", "Top Australia"), whatever the phone's language.
    nonisolated static let liveChartEnglishNames: [String: String] = {
        var names = ["Top Worldwide": TrendingChart.worldwide.key]
        let english = Locale(identifier: "en")
        for code in AurralFeeds.chartPlaylists.keys {
            if let name = english.localizedString(forRegionCode: code) { names["Top \(name)"] = TrendingChart.country(code).key }
        }
        return names
    }()

    /// Each of the user's playlists in `status` (else the last read) that has a live-chart role.
    func liveChartRoles(_ status: AurralStatus? = nil) -> [LiveChartItem] {
        guard aurralSetUp, let status = status ?? discover.status else { return [] }
        return LiveChartRole.roles(in: status, user: discover.bootstrap?.user, contract: aurralContract, table: liveChartTable)
    }

    /// D588: it follows its chart as far as this device is concerned: Aurral keeps it, or it is a chart flow the owner
    /// made live here (or said "Make them live" for).
    func followsItsChart(_ found: LiveChartItem) -> Bool {
        switch found.role {
        case .serverKept: true
        case .clientKept: liveChartConsent == .accepted || liveChartsMadeHere.contains(found.item.id)
        case .oldChartFlow: false
        }
    }

    /// Round 40 A2 (D588): the chart flow `playlistId` is a live chart here (so D319's keep-up of its N leaves it to
    /// the live keep-up).
    func liveChartFollowsHere(playlistId: String) -> Bool {
        liveChartRoles().contains { $0.item.id == playlistId && followsItsChart($0) }
    }

    /// The user's live charts as last read, Aurral's first, then in the status's order ("Your live charts", D591).
    var liveCharts: [LiveChart] {
        let found = liveChartRoles().filter(followsItsChart)
        let ordered = found.filter { if case .serverKept = $0.role { true } else { false } }
            + found.filter { if case .serverKept = $0.role { false } else { true } }
        return ordered.compactMap(liveChart)
    }

    /// The chart's live playlist, if it has one (Aurral's own first).
    func liveChart(for chart: TrendingChart) -> LiveChart? { liveCharts.first { $0.chart == chart } }

    private func liveChart(_ found: LiveChartItem) -> LiveChart? {
        guard let chart = TrendingChart(key: found.role.chartKey) else { return nil }
        let id = found.item.id
        let keeper: LiveChartKeeper = if case .serverKept = found.role { .server } else { .client }
        let activity = aurralFeeds.liveActivity
        let failure: String? = activity.keepUpFailed.contains(id) ? LiveChartCopy.keepUpFailed
            : activity.makeFailed.contains(chart.key) ? LiveChartCopy.makeFailed : nil
        return LiveChart(chart: chart, playlistId: id, name: found.item.name, keeper: keeper, updatedAt: found.item.updatedAt,
                         stateLine: keeper == .server ? LiveChartCopy.serverKept : LiveChartCopy.clientKept,
                         lastChange: LiveChartCopy.lastChange(found.item.updatedAt, now: aurralFeeds.now(), calendar: .current),
                         busy: activity.updating.contains(id), failure: failure)
    }

    /// D588: making it live is under way ("Making it live…"), or its last try failed ("Couldn't make it live just
    /// now…"); nil otherwise. Fix round 1 (I3, D594): under way only once something went: a migration step marked as
    /// sent, or an add or create Aurral took that no status lists yet. Never for a tap still asking or an entry only
    /// waiting, and never for longer than a set-up may take (`addFlowSetUpLimit`).
    func liveChartProgress(for chart: TrendingChart) -> LiveChartProgress? {
        let activity = aurralFeeds.liveActivity, key = chart.key, now = aurralFeeds.now()
        if activity.makeFailed.contains(key) { return .failed }
        func underWay(_ since: Date?) -> Bool { since.map { abs(now.timeIntervalSince($0)) < Self.addFlowSetUpLimit } ?? false }
        let step = aurralFeeds.liveChartBook.migration.values.contains {
            $0.chartKey == key && $0.step != .done && underWay($0.sentAt)
        }
        if step || (underWay(activity.accepted[key]) && liveChart(for: chart) == nil) { return .making }
        return nil
    }

    /// Fix round 1 (I1, D594): `status` is the known user's whole list, so a chart playlist it doesn't name isn't there
    /// (D570). Anything less proves nothing: no playlist is made and no answer saved on it.
    func isWholeList(_ status: AurralStatus) -> Bool {
        status.userKnown && status.listsComplete && discover.bootstrap?.user != nil
    }

    /// Make a live playlist, Update now and the migration may show: Aurral set up, online, its charts there and the
    /// user's playlist permission (plan §4); otherwise live charts show read only.
    var canMakeLiveCharts: Bool {
        liveChartsMayWrite && aurralContract != .none && aurralCapabilities.trending
    }

    /// Make a live playlist on `chart`: it has none, none is being made, and no tap on it is still asking.
    func canMakeLive(_ chart: TrendingChart) -> Bool {
        guard canMakeLiveCharts, liveChart(for: chart) == nil, liveChartProgress(for: chart) != .making,
              !aurralFeeds.liveActivity.asking.contains(chart.key) else { return false }
        if aurralContract == .v2_3x, Self.isImportable(chart) {
            return liveChartTable.deezerPlaylistId(forChartKey: chart.key) != nil
        }
        return true
    }

    /// Writes for live charts may go: Aurral set up, online, the playlist permission (D319's guards).
    var liveChartsMayWrite: Bool { aurralSetUp && !isOffline && aurralCanAddFlow && aurralClient != nil }

    nonisolated static func isImportable(_ chart: TrendingChart) -> Bool { if case .genre = chart { false } else { true } }

    // MARK: - Make a live playlist (the owner's tap)

    /// Round 40 A2 (D588): Make a live playlist on the chart `page` shows, after its sheet. From a fresh status read:
    /// - the chart has a live playlist already: that one (Aurral adds one per user and chart);
    /// - Aurral 3, a country's or the worldwide chart: its old chart flow, if it has one, is made live as the migration
    ///   does (removed, then Aurral's import under the same name, D592); else Add flow for the chart's Deezer playlist
    ///   (`addFlow`, D94), followed with A4's phases;
    /// - a genre chart, or any chart on 2.13: its chart flow follows the whole chart here from now on; with none, a new
    ///   one of the whole chart (up to 100, `createChartFlow`).
    /// "Making it live…" once something went (`liveChartProgress`); a failure says "Couldn't make it live just now…" and
    /// throws. Fix round 1 (D594): a status that isn't the user's whole list sends and saves nothing (I1); a chart still
    /// being made, or a tap still asking, refuses another (`runActive`); the migration runs in its turn (I2) and is
    /// `.migrating` only when a step of it went (I3).
    @discardableResult
    func makeLive(_ page: ChartPage) async throws -> LiveChartMade {
        guard !isOffline else { throw Self.forcedOfflineError }
        guard canMakeLiveCharts, let client = aurralClient else { throw AurralError.notPermitted }
        let chart = page.chart, key = chart.key
        if let live = liveChart(for: chart) { return .alreadyLive(playlistId: live.playlistId) }
        guard !aurralFeeds.liveActivity.asking.contains(key), liveChartProgress(for: chart) != .making else {
            throw AurralError.runActive
        }
        aurralFeeds.liveActivity.asking.insert(key)
        aurralFeeds.liveActivity.makeFailed.remove(key)
        defer { aurralFeeds.liveActivity.asking.remove(key) }
        var busy = false   // R40 A3 (m1): a refusal because something is being sent isn't a failure
        do {
            let status = try await client.status()   // when in doubt, read: never a second playlist for the chart
            guard isWholeList(status) else { throw AurralError.decoding }   // I1: "none found" would prove nothing
            noteStatus(status)
            let found = liveChartRoles(status).filter { $0.role.chartKey == key }
            if let live = found.first(where: followsItsChart) { return .alreadyLive(playlistId: live.item.id) }
            if aurralContract == .v2_3x, Self.isImportable(chart) {
                let old = found.first { if case .oldChartFlow = $0.role { true } else { false } }?.item.id
                if let oldId = old ?? liveChartMigrationLeft(key, status: status) {
                    guard beginLiveChartMigration([LiveChartMigration.Entry(chartKey: key, oldId: oldId)]) else {
                        throw AurralError.aurralChanged   // M6: not saved, so nothing is sent (A3 M3: a failure, not busy)
                    }
                    guard await migrateLiveChartInTurn(oldId, status: status) else {
                        // Saved, but nothing went. A3 fix round 1 (M3): busy only while the old flow is really being sent
                        // (held in D319's guard, a Refresh now); Aurral refusing is a failure with its own words.
                        if chartFlowsSending.contains(oldId) {
                            busy = true
                            throw AurralError.runActive
                        }
                        throw AurralError.aurralChanged
                    }
                    return .migrating
                }
                guard let deezerId = liveChartTable.deezerPlaylistId(forChartKey: key) else { throw AurralError.notFound }
                let added = try await addFlow(deezerPlaylistId: deezerId)
                aurralFeeds.liveActivity.accepted[key] = aurralFeeds.now()
                return .adding(playlistId: added.playlistId)
            }
            if let flow = found.first(where: { if case .clientKept = $0.role { true } else { false } }) {
                noteLiveChartMadeHere(flow.item.id)
                return .followed(playlistId: flow.item.id)
            }
            let flow = try await createChartFlow(page, count: Self.newChartFlowCount(chartLength: page.songs.count))
            noteLiveChartMadeHere(flow.playlistId)
            aurralFeeds.liveActivity.accepted[key] = aurralFeeds.now()
            return .created(playlistId: flow.playlistId)
        } catch {
            // m1: busy says so (the screen: "Try again when it's done"); m2: noteAurralError only reacts to a sign-in
            // refusal, so the partial status's `decoding` raises no banner and keeps the try-again state.
            if !busy { aurralFeeds.liveActivity.makeFailed.insert(key) }
            noteAurralError(error)
            throw error
        }
    }

    // MARK: - This device's word (device-wide, kept over sign-out)

    nonisolated static let liveChartsMadeHereKeyPrefix = "magpie.liveChartsMadeHere."

    /// D588: the chart flows the owner made live on this device (Make a live playlist), per account (the feeds' scope:
    /// a hash, never a name), kept over a sign-out as the consent is.
    var liveChartsMadeHere: Set<String> {
        guard let scope = aurralFeedsScope else { return [] }
        return Set(appDefaults.stringArray(forKey: Self.liveChartsMadeHereKeyPrefix + scope) ?? [])
    }

    func noteLiveChartMadeHere(_ playlistId: String) {
        guard let scope = aurralFeedsScope else { return }
        var made = liveChartsMadeHere
        made.insert(playlistId)
        appDefaults.set(Array(made.sorted().suffix(ChartFlowBook.maxRemembered)), forKey: Self.liveChartsMadeHereKeyPrefix + scope)
    }

    // MARK: - Keeping up (after each status read)

    /// Round 40 A2 (D589): hook from each Discover read (`performDiscoverRead`, `performAurralOnlyDiscoverRead`, beside
    /// D186's `autoDownloadNewFlows`): the migration's next steps, then every client-kept live chart that is due, in
    /// their own task (one run at a time; a run waiting behind another is skipped for the newer status). Nil when
    /// nothing may be written (no Aurral, offline, no permission).
    @discardableResult
    func afterLiveChartStatusRead(_ status: AurralStatus) -> Task<Void, Never>? {
        guard liveChartsMayWrite, let feeds = aurralFeeds else { return nil }
        if !feeds.liveActivity.accepted.isEmpty {   // listed now: no longer being made (I3)
            let listed = Set(liveCharts.map(\.chart.key))
            feeds.liveActivity.accepted = feeds.liveActivity.accepted.filter { !listed.contains($0.key) }
        }
        feeds.liveChartsGeneration += 1
        let generation = feeds.liveChartsGeneration, previous = feeds.liveChartsRun, readAt = feeds.now()
        let task = Task { [weak self] in
            await previous?.value
            guard let self, self.aurralFeeds.liveChartsGeneration == generation else { return }
            await self.runLiveChartMigrations(status, readAt: readAt)
            _ = await self.keepLiveChartsUp(status)
        }
        feeds.liveChartsRun = task
        return task
    }

    /// Fix round 1 (I2, D594): Make a live playlist's migration, in the live charts' one line of runs (behind one under
    /// way, ahead of any later one), so two never send at once. Answers whether a step of `oldId`'s entry went meanwhile
    /// (this run's or the one before it), and didn't fail.
    private func migrateLiveChartInTurn(_ oldId: String, status: AurralStatus) async -> Bool {
        guard let feeds = aurralFeeds else { return false }
        let before = feeds.liveChartBook.migration[oldId], scope = aurralFeedsScope
        let previous = feeds.liveChartsRun, readAt = feeds.now()
        let task = Task { [weak self] in
            await previous?.value
            guard let self, self.aurralFeedsScope == scope else { return }
            await self.runLiveChartMigrations(status, readAt: readAt)
        }
        feeds.liveChartsRun = task
        await task.value
        guard aurralFeedsScope == scope, let after = feeds.liveChartBook.migration[oldId] else { return false }
        return after != before && !feeds.liveActivity.makeFailed.contains(after.chartKey)
    }

    /// The live charts' latest run (tests wait for it).
    var liveChartsWork: Task<Void, Never>? { aurralFeeds?.liveChartsRun }

    /// D589 (supersedes D319's "only after that chart is read" for live charts): every client-kept live chart `status`
    /// lists that is due (A1's `LiveChartKeepUpPlan.due`: D319's guards, a day since this device last looked, at most
    /// ten), one at a time: its chart read through Aurral, its songs read fresh, and A1's plan decides (whole chart, the
    /// short-read and big-change guards, repeats out). The day's mark is saved before anything is sent (M6); a failed
    /// send says "Couldn't update just now…" and waits for tomorrow. Answers the playlists it sent.
    func keepLiveChartsUp(_ status: AurralStatus) async -> [String] {
        guard liveChartsMayWrite, let client = aurralClient else { return [] }
        let found = liveChartRoles(status).filter { if case .clientKept = $0.role { followsItsChart($0) } else { false } }
        let due = LiveChartKeepUpPlan.due(found.map {
            LiveChartKeepUpPlan.Candidate(id: $0.item.id, role: $0.role, gate: liveChartGate($0.item.id))
        }, now: aurralFeeds.now())
        var sent: [String] = []
        for id in due {
            guard let one = found.first(where: { $0.item.id == id }), let chart = TrendingChart(key: one.role.chartKey) else { continue }
            if case .updated? = try? await sendLiveChart(one, chart: chart, client: client, byHand: false, confirmed: false) {
                sent.append(id)
            }
        }
        return sent
    }

    /// D319's guards for one client-kept chart now (A1's `Gate`): the last look is this device's mark, or D319's on the
    /// chart's flow when this device made it.
    func liveChartGate(_ playlistId: String) -> LiveChartKeepUpPlan.Gate {
        let marks = [aurralFeeds.liveChartBook.keptUpAt[playlistId],
                     aurralFeeds.chartFlows.flows.first { $0.playlistId == playlistId }?.refreshedAt].compactMap { $0 }
        return LiveChartKeepUpPlan.Gate(online: !isOffline, permitted: liveChartsMayWrite, lastSent: marks.max(),
                                        runActive: isFlowRunActive(playlistId), sending: chartFlowsSending.contains(playlistId))
    }

    /// One client-kept chart, kept up (`byHand` false: only when due) or updated now (`byHand`: Update now; `confirmed`
    /// after the big-change confirmation). Reads the chart and the flow's songs, then (no await between) checks its
    /// guards again, saves the mark (M6) and sends A1's plan in order, holding the flow as sending throughout.
    private func sendLiveChart(_ one: LiveChartItem, chart: TrendingChart, client: AurralClient, byHand: Bool,
                               confirmed: Bool) async throws -> LiveChartUpdate {
        let id = one.item.id
        let page: ChartPage
        let jobs: [AurralJob]?
        do {
            page = try await readChart(chart, client: client)
            aurralFeeds.noteChartPage(page, for: chart)
            jobs = try await client.playlistJobs(id)
        } catch {
            noteAurralError(error)
            if !byHand, aurralFeeds.markLiveChartLooked(id, at: aurralFeeds.now()) { aurralFeeds.liveActivity.keepUpFailed.insert(id) }
            throw error
        }
        let decision = LiveChartKeepUpPlan.decide(chart: Self.flowTracks(page.songs), jobs: jobs, byHand: confirmed)
        let now = aurralFeeds.now()
        // The guards again (the reads awaited): nothing else is sending it, its run isn't under way, it is still due.
        guard liveChartsMayWrite else { throw AurralError.notPermitted }
        guard !chartFlowsSending.contains(id), !isFlowRunActive(id) else { throw AurralError.runActive }
        if !byHand, !LiveChartKeepUpPlan.isDue(role: one.role, gate: liveChartGate(id), now: now) { return .upToDate }
        guard let steps = decision.steps else {
            if !byHand { _ = aurralFeeds.markLiveChartLooked(id, at: now) }   // looked at today, nothing to send
            switch decision {
            case .upToDate:
                aurralFeeds.liveActivity.keepUpFailed.remove(id)
                return .upToDate
            case .bigChange(let leaving, let of): return .bigChange(leaving: leaving, of: of)
            default:
                aurralFeeds.liveActivity.keepUpFailed.insert(id)   // a short read, or its songs unknown
                return .couldnt
            }
        }
        guard aurralFeeds.markLiveChartLooked(id, at: now) else { return .couldnt }   // M6: not saved, nothing sent
        chartFlowsSending.insert(id)
        aurralFeeds.liveActivity.updating.insert(id)
        defer {
            chartFlowsSending.remove(id)
            aurralFeeds.liveActivity.updating.remove(id)
        }
        Log.logger("discover").info("live chart keeps up: \(steps.count, privacy: .public) steps")
        do {
            for step in steps {
                switch step {
                case .append(let tracks): _ = try await client.appendChartFlowSongs(playlistId: id, tracks: tracks)
                case .remove(let jobIds): _ = try await client.removeChartFlowSongs(playlistId: id, jobIds: jobIds)
                }
            }
        } catch {
            aurralFeeds.liveActivity.keepUpFailed.insert(id)
            if (error as? AurralError) == .notFound, aurralFeeds.chartFlows.flow(for: chart.key)?.playlistId == id {
                aurralFeeds.forgetChartFlow(chart.key, removed: true)   // gone from the server (D131)
            }
            noteAurralError(error)
            await noteAurralChanged(error)
            throw error
        }
        aurralFeeds.liveActivity.keepUpFailed.remove(id)
        return .updated
    }

    // MARK: - Update now and Delete (the owner's taps)

    /// Round 40 A2 (D590): Update now. From a fresh status read, the user's own live chart `live` still:
    /// - Aurral keeps it: Aurral 3's one sync (owner Q3, A1's `staticPlaylistSync`), once;
    /// - Magpie keeps it: the whole chart now (the existing Refresh now); `.bigChange` when more than half its songs
    ///   would leave, sent only once the owner `confirmed`.
    /// Refused while it is sending ("A refresh is already under way…": `runActive`); `notPermitted` without the playlist
    /// permission (live charts are then read only).
    @discardableResult
    func updateLiveChart(_ live: LiveChart, confirmed: Bool = false) async throws -> LiveChartUpdate {
        guard !isOffline else { throw Self.forcedOfflineError }
        guard liveChartsMayWrite, let client = aurralClient else { throw AurralError.notPermitted }
        let id = live.playlistId
        // D319's one guard; a Magpie-kept chart's run (D61) is checked again by its send.
        guard !chartFlowsSending.contains(id) else { throw AurralError.runActive }
        let status: AurralStatus
        do { status = try await client.status() } catch {
            noteAurralError(error)
            throw error
        }
        noteStatus(status)
        guard let one = liveChartRoles(status).first(where: { $0.item.id == id && followsItsChart($0) }),
              let chart = TrendingChart(key: one.role.chartKey) else { throw AurralError.notFound }
        guard case .serverKept = one.role else {
            return try await sendLiveChart(one, chart: chart, client: client, byHand: true, confirmed: confirmed)
        }
        guard !chartFlowsSending.contains(id) else { throw AurralError.runActive }
        chartFlowsSending.insert(id)
        aurralFeeds.liveActivity.updating.insert(id)
        defer {
            chartFlowsSending.remove(id)
            aurralFeeds.liveActivity.updating.remove(id)
        }
        do { try await client.syncLiveChart(playlistId: id) } catch {
            noteAurralError(error)
            await noteAurralChanged(error)
            throw error
        }
        await refreshDiscoverStatus()   // its "Changed today"
        return .updated
    }

    /// Round 40 A2 (D590): what Delete on a live chart removes (D212's own-item rule and confirmation words), or nil
    /// when it isn't offered.
    func liveChartToDelete(_ live: LiveChart) -> AurralItemToDelete? { deletableAurralItem(itemId: live.playlistId) }

    /// Delete, after D212's confirmation: D212's one delete (Aurral 3 keeps the songs, D358). Once Aurral took it, the
    /// chart's flow is forgotten here (never taken back) and Make a live playlist shows again.
    func deleteLiveChart(_ live: LiveChart, confirmed: AurralItemToDelete) async throws -> AurralRemovalState {
        let state = try await deleteAurralItem(itemId: live.playlistId, confirmed: confirmed)
        aurralFeeds.liveActivity.accepted[live.chart.key] = nil
        if state != .unheard, aurralFeeds.chartFlows.flow(for: live.chart.key)?.playlistId == live.playlistId {
            aurralFeeds.forgetChartFlow(live.chart.key, removed: true)
        }
        return state
    }
}

/// Round 40 A2 (D589, D592): what this device keeps about live charts, saved with Discover's feeds (per Navidrome
/// account and Aurral user, removed on sign-out). An entry this build can't read is dropped on its own.
struct LiveChartBook: Codable, Equatable, Sendable {
    /// Each old chart playlist being made live, by its Aurral id (D592: each step saved before its send).
    var migration: [String: LiveChartMigration.Entry] = [:]
    /// When this device last looked at (and, if needed, sent) each client-kept chart's keep-up, by Aurral id (M6).
    var keptUpAt: [String: Date] = [:]

    /// Marks older than this are dropped (a chart flow long gone).
    static let forgetMarksAfter: TimeInterval = 30 * 24 * 60 * 60

    init(migration: [String: LiveChartMigration.Entry] = [:], keptUpAt: [String: Date] = [:]) {
        self.migration = migration; self.keptUpAt = keptUpAt
    }

    enum CodingKeys: String, CodingKey { case migration, keptUpAt }

    init(from decoder: Decoder) throws {
        struct Lenient: Decodable {
            let entry: LiveChartMigration.Entry?
            init(from decoder: Decoder) throws { entry = try? LiveChartMigration.Entry(from: decoder) }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        migration = (((try? c.decodeIfPresent([String: Lenient].self, forKey: .migration)) ?? nil) ?? [:])
            .compactMapValues(\.entry)
        keptUpAt = ((try? c.decodeIfPresent([String: Date].self, forKey: .keptUpAt)) ?? nil) ?? [:]
    }
}

/// Round 40 A2: what is under way or failed this session (memory only).
struct LiveChartActivity: Equatable, Sendable {
    /// Charts (keys) whose Make a live playlist tap is still asking (one tap at a time; not yet "Making it live…").
    var asking: Set<String> = []
    /// Charts (keys) whose add or create Aurral took, and when, until a status lists them (fix round 1 I3).
    var accepted: [String: Date] = [:]
    /// Charts (keys) whose making live failed.
    var makeFailed: Set<String> = []
    /// Live charts (Aurral ids) sending now (a keep-up or Update now).
    var updating: Set<String> = []
    /// Live charts (Aurral ids) whose last keep-up couldn't go.
    var keepUpFailed: Set<String> = []
}

/// Who keeps a live chart following its chart (D584): Aurral, or an open Magpie.
enum LiveChartKeeper: Sendable, Equatable { case server, client }

/// Round 40 A2 (D591): one live chart, as the screens show it (A3).
struct LiveChart: Identifiable, Equatable, Sendable {
    var id: String { playlistId }
    var chart: TrendingChart
    /// Its Aurral playlist.
    var playlistId: String
    var name: String
    var keeper: LiveChartKeeper
    /// When its songs last changed (Aurral's `updatedAt`).
    var updatedAt: Date?
    /// "Follows the chart every day" (Aurral keeps it) or "… while Magpie is open".
    var stateLine: String
    /// "Changed today" / "Changed yesterday" / "Changed 3 days ago"; nil when Aurral didn't say.
    var lastChange: String?
    /// A keep-up or Update now is sending it.
    var busy: Bool
    /// "Couldn't update just now…" or "Couldn't make it live just now…"; nil when nothing failed.
    var failure: String?
}

/// A chart being made live (D588).
enum LiveChartProgress: Equatable, Sendable { case making, failed }

/// What Make a live playlist did (D588).
enum LiveChartMade: Equatable, Sendable {
    /// Aurral's import of the chart, being set up (A4's phases follow it).
    case adding(playlistId: String)
    /// A new chart flow of the whole chart.
    case created(playlistId: String)
    /// The chart's old playlist is being replaced (D592).
    case migrating
    /// The chart's flow follows the whole chart here from now on.
    case followed(playlistId: String)
    /// The chart had a live playlist already.
    case alreadyLive(playlistId: String)
}

/// What Update now (or a keep-up) did (D590).
enum LiveChartUpdate: Equatable, Sendable {
    case updated
    case upToDate
    /// More than half its songs would leave: sent only after the owner confirms.
    case bigChange(leaving: Int, of: Int)
    /// The chart read short or its songs couldn't be read: nothing sent.
    case couldnt
}

/// Round 40 (plan §4, final copy, verbatim): no service names; every state is text plus a symbol.
enum LiveChartCopy {
    static let makeLive = "Make a live playlist"
    static let live = "Live"
    static let liveSymbol = "dot.radiowaves.left.and.right"
    /// VoiceOver, after the playlist's name.
    static let liveAccessibility = ", live chart"
    static let serverKept = "Follows the chart every day"
    static let clientKept = "Follows the chart every day while Magpie is open"
    static let makeSheet = "A live playlist follows this chart. Songs that leave the chart stay in your library."
    static let handEdits = "Songs you add or remove by hand follow the chart again."
    static let migrationTitle = "Keep your chart playlists up to date?"
    static let migrationBody = "These playlists stay as they were on the day you made them. Make them live and they\u{2019}ll follow their charts every day. Each will hold the whole chart, and songs you changed by hand follow the chart again. Songs stay in your library."
    static let makeThemLive = "Make them live"
    static let notNow = "Not now"
    static let making = "Making it live\u{2026}"
    static let makeFailed = "Couldn\u{2019}t make it live just now. It\u{2019}ll try again later."
    static let keepUpFailed = "Couldn\u{2019}t update just now. It\u{2019}ll try again tomorrow."
    static let yourLiveCharts = "Your live charts"

    /// "Changed today", "Changed yesterday", "Changed 3 days ago" (by calendar day; a time ahead of the phone's clock
    /// is today); nil when unknown.
    static func lastChange(_ date: Date?, now: Date, calendar: Calendar) -> String? {
        guard let date else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Changed today"
        case 1: return "Changed yesterday"
        default: return "Changed \(days) days ago"
        }
    }
}

/// Round 40 A2 (D590): Refresh now on a live chart would take out more than half its songs at once: the screen asks
/// ("Update now?") and, once confirmed, sends `updateLiveChart(_:confirmed: true)`.
struct LiveChartBigChange: Error, Equatable {
    var leaving: Int
    var of: Int
}

extension LiveChartKeepUpPlan.Decision {
    /// The sends A1's plan wants, in order; nil when it sends nothing. (Spelt `Self.…` so check-writes' gate-receiver
    /// pin, which reads any `.send(` as a write, sees the case for what it is.)
    var steps: [LiveChartKeepUpPlan.Send]? { if case Self.send(let steps) = self { steps } else { nil } }
}
