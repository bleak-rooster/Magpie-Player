import AurralKit
import Foundation
import MagpieCore

/// One of Trending's charts as read (round 15 C2, D132): its name, its songs (chart order, positions 1…), and for a
/// country's or the worldwide chart the Deezer playlist it is (read through the server).
struct ChartPage: Codable, Equatable, Sendable {
    var chart: TrendingChart
    var name: String
    var songs: [ChartSong]
    var playlistId: String?
    var libraryPlaylistId: String?
}

/// Round 15 C2 (owner items 5 and 5b, D130–D134): Trending's chart picker and each chart's own flow.
///
/// - The charts: Worldwide and each country in the bundled `ChartPlaylists.json` (Deezer's "Top <Country>" playlists,
///   read through the server: `GET /api/discover/editorial/<id>`), and the server's genre charts
///   (`GET /api/discover/trending/genres/<id>`). Nothing is asked of Deezer or Apple. Without Aurral there are no
///   charts, so Trending stays hidden as before.
/// - The default chart is the Charts country setting; Trending opens on it and "Make default" sets it.
/// - A chart flow is the user's own Aurral playlist holding the chart's top N (D130/D131, fix round): Create flow…
///   under a free name, followed until the server lists it (else Couldn't create the flow, Retry); then Edit flow
///   (Songs: N, Refresh now, Remove flow), each sending only the songs that leave (with their files) and come in. Each only on the owner's tap and only with accessFlow; Aurral downloads,
///   matches and publishes it to Navidrome. Magpie keeps each chart's flow (its playlist and N) per Navidrome account
///   and Aurral user with Discover's feeds (removed on sign-out).
/// - Round 27 D2 (owner item 16, 2026-11-14): a new flow starts at the whole chart (up to 100; existing flows keep their
///   N) (D320), and a confirmed flow keeps up with its chart once a day when the chart is read (D319).
extension AppModel {
    // MARK: - Reading a chart

    /// Reads `chart` through the server: a country's or the worldwide chart is its Deezer playlist (the editorial
    /// read), a genre's is the server's genre chart. `notFound` when there is no such chart (or it isn't ready).
    func readChart(_ chart: TrendingChart, client: AurralClient) async throws -> ChartPage {
        switch chart {
        case .worldwide, .country:
            let id: String? = switch chart {
            case .worldwide: AurralFeeds.worldwideChartPlaylist
            case .country(let code): AurralFeeds.chartPlaylists[code.uppercased()]
            case .genre: nil
            }
            guard let id else { throw AurralError.notFound }
            let p = try await client.editorialPlaylist(id)
            guard !p.tracks.isEmpty else { throw AurralError.notFound }
            songActions.remember(p.tracks)   // their previews may match a ListenBrainz song (round 14 A3)
            return ChartPage(chart: chart, name: p.name, songs: Self.ranked(p.tracks), playlistId: id,
                             libraryPlaylistId: p.libraryPlaylistId)
        case .genre(let genreId):
            guard let g = try await client.trendingGenre(genreId), !g.items.isEmpty else { throw AurralError.notFound }
            songActions.remember(g.items)
            return ChartPage(chart: chart, name: g.name, songs: Self.ranked(g.items), playlistId: nil, libraryPlaylistId: nil)
        }
    }

    /// The chart's songs in order, numbered from 1 (at most 100).
    nonisolated static func ranked(_ songs: [AurralSong]) -> [ChartSong] {
        songs.prefix(ChartFlowPlan.maxSongs).enumerated().map { index, song in
            var s = ChartSong(song)
            s.position = index + 1
            s.movement = nil
            return s
        }
    }

    /// A chart picked on Trending: the default's songs as the feed holds them, another's as read this session, else
    /// read now (`fresh`: read again anyway).
    func chartPage(_ chart: TrendingChart, fresh: Bool = false) async throws -> ChartPage {
        if !fresh, let t = aurralFeeds.trending, t.chart == chart, let songs = t.songs, !songs.isEmpty {
            return ChartPage(chart: chart, name: t.chartName ?? chartTitle(chart), songs: songs, playlistId: t.chartPlaylistId,
                             libraryPlaylistId: t.libraryPlaylistId)
        }
        if !fresh, let page = aurralFeeds.chartPages[chart.key] { return page }
        guard let client = aurralClient, !isOffline else { throw AurralError.signInNeeded }
        do {
            let page = try await readChart(chart, client: client)
            aurralFeeds.noteChartPage(page, for: chart)
            return page
        } catch {
            noteAurralError(error)
            throw error
        }
    }

    /// A chart's name in the phone's language: "Worldwide", the country's name, or the genre's.
    func chartTitle(_ chart: TrendingChart) -> String {
        switch chart {
        case .worldwide: DiscoverPagesCopy.worldwide
        case .country(let code): DiscoverPagesCopy.regionName(code)
        case .genre(let id):
            aurralFeeds.trending?.genres.first { $0.id == id }?.name ?? aurralFeeds.chartPages[chart.key]?.name
                ?? DiscoverPagesCopy.genreChart
        }
    }

    /// The charts Trending offers: Worldwide, every country with a chart (by name), and the server's genre charts.
    var trendingCharts: (worldwide: Bool, countries: [(code: String, name: String)], genres: [GenreTile]) {
        let countries = AurralFeeds.chartPlaylists.keys.map { ($0, DiscoverPagesCopy.regionName($0)) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
        return (AurralFeeds.worldwideChartPlaylist != nil, countries, aurralFeeds.trending?.genres ?? [])
    }

    /// Make default: Trending opens on `chart` from now on (the Default chart setting); Trending reads it at once.
    /// Fix round M5: when the setting was Automatic (following the phone's region) and `chart` is a fixed country, the
    /// note saying Trending now stays on it (nil otherwise).
    @discardableResult
    func makeDefaultChart(_ chart: TrendingChart) async -> String? {
        let wasAutomatic = preferences.layout.chartsCountry == .automatic
        updatePreferences { $0.layout.chartsCountry = ChartsCountry(chart: chart) }
        await aurralFeeds.refresh(.trending)
        homeFeedSlot?.sectionsChanged([.trending])
        guard wasAutomatic, case .country = chart else { return nil }
        return DiscoverPagesCopy.pinnedNote(chartTitle(chart))
    }

    /// Fix round M4: Home's Trending shelf names its chart ("Trending · Worldwide").
    var homeTrendingTitle: String {
        guard let chart = aurralFeeds?.trending?.chart else { return HomeSection.trending.title }
        return "\(HomeSection.trending.title) \u{00B7} \(chartTitle(chart))"
    }

    // MARK: - The chart's flow (the owner's taps)

    func chartFlow(for chart: TrendingChart) -> ChartFlow? { aurralFeeds.chartFlows.flow(for: chart.key) }

    /// The playlist name for a chart's flow: the chart's own ("Top Worldwide", "Top Australia"), "Top <genre>".
    nonisolated static func chartFlowName(_ page: ChartPage) -> String {
        if case .genre = page.chart { return "Top \(page.name)" }
        return page.name
    }

    nonisolated static func flowTracks(_ songs: [ChartSong]) -> [ChartFlowTrack] {
        songs.map { ChartFlowTrack(artistName: $0.artist, trackName: $0.title, albumName: $0.album, durationMs: $0.durationMs) }
    }

    private func chartFlowClient() throws -> AurralClient {
        guard !isOffline else { throw Self.forcedOfflineError }
        guard aurralCanAddFlow, let client = aurralClient else { throw AurralError.notPermitted }
        return client
    }

    /// The names the user's playlists and flows have on the server now (fix round I1: a create with one of them would
    /// be accepted, then fail in the server's worker). Re-review M-c: read fresh; a failed read throws (no create is
    /// sent on a guess), as a failed read of a flow's songs sends nothing.
    private func takenFlowNames(_ client: AurralClient) async throws -> [String] {
        let status: AurralStatus
        do { status = try await client.status() } catch {
            noteAurralError(error)
            throw error
        }
        return status.flows.map(\.name) + status.sharedPlaylists.map(\.name) + aurralFeeds.chartFlows.flows.map(\.name)
    }

    /// Create flow: the chart's top `count` songs as a new playlist of the user's on the server, under the first free
    /// name ("Top Worldwide", else "Top Worldwide 2"…), sent once. The server queues it; `checkChartFlow` follows it.
    @discardableResult
    func createChartFlow(_ page: ChartPage, count: Int) async throws -> ChartFlow {
        let client = try chartFlowClient()
        let tracks = ChartFlowPlan.tracks(from: Self.flowTracks(page.songs), count: count)
        guard !tracks.isEmpty else { throw AurralError.notFound }
        let name = ChartFlowPlan.freeName(Self.chartFlowName(page), taken: try await takenFlowNames(client))
        let created: AurralChartFlowCreated
        do { created = try await client.createChartFlow(name: name, tracks: tracks) } catch {
            noteAurralError(error)
            throw error
        }
        let now = aurralFeeds.now()
        let flow = ChartFlow(chartKey: page.chart.key, playlistId: created.playlistId, name: name, count: tracks.count,
                             createdAt: now, refreshedAt: now)
        aurralFeeds.noteChartFlow(flow)
        afterChartFlowChange()
        return flow
    }

    /// Couldn't create the flow → Retry: the same N again, under a name picked afresh (anything the server made late
    /// is removed first).
    @discardableResult
    func retryChartFlow(_ page: ChartPage) async throws -> ChartFlow {
        let old = chartFlow(for: page.chart)
        if let old {
            if let client = try? chartFlowClient() { try? await client.deleteChartFlow(playlistId: old.playlistId) }
            aurralFeeds.forgetChartFlow(page.chart.key, removed: true)   // a late retry of it is never taken back
        }
        return try await createChartFlow(page, count: old?.count ?? Self.newChartFlowCount(chartLength: page.songs.count))
    }

    /// The chart's flow as the server has it now (Trending's state line), or nil when there is none:
    /// - no flow here: one found on the server is taken back (fix round M3: a playlist of the user's with source
    ///   "Charts" named after the chart);
    /// - a flow the server has listed (once is enough: `confirmed`): A4's phase (Downloading 3/10, In your flows…);
    /// - one not listed yet: Setting up…, until the server's queue has been idle for two reads without making it, or
    ///   `addFlowSetUpLimit` passed: then Couldn't create the flow (fix round I1: a create the worker failed).
    func checkChartFlow(_ page: ChartPage) async -> ChartFlowPhase? {
        guard aurralCanAddFlow else { return nil }
        guard let flow = chartFlow(for: page.chart) else {
            return await adoptChartFlow(page) ? await checkChartFlow(page) : nil
        }
        let (phase, listed) = await addFlowRead(playlistId: flow.playlistId)
        if listed {
            aurralFeeds.unlistedIdleReads[flow.playlistId] = nil
            if !flow.confirmed {
                var seen = flow
                seen.confirmed = true
                aurralFeeds.noteChartFlow(seen)
            }
            return .live(phase)
        }
        guard !flow.confirmed else { return .live(phase) }
        if aurralFeeds.now().timeIntervalSince(flow.createdAt) >= Self.addFlowSetUpLimit { return .couldntCreate }
        guard let status = discover.status else { return .settingUp }
        // Re-review M-d: 2.13 retries a failed create after 60 s (three tries), and a waiting retry isn't in the
        // queue's count (`getHonkerQueueDepth` counts `run_at <= now`), so an idle queue means nothing before then.
        let pastRetries = aurralFeeds.now().timeIntervalSince(flow.createdAt) >= Self.chartFlowRetryWindow
        if pastRetries, !status.operationProcessing, status.operationPending == 0 {
            let reads = (aurralFeeds.unlistedIdleReads[flow.playlistId] ?? 0) + 1
            aurralFeeds.unlistedIdleReads[flow.playlistId] = reads
            if reads >= Self.chartFlowIdleReads { return .couldntCreate }
        }
        return .settingUp
    }

    /// Reads with the server's queue idle and the new flow still unlisted before it counts as not made.
    nonisolated static let chartFlowIdleReads = 2
    /// How long after a create an idle queue still may hide its retries (2.13: up to three tries, 60 s apart).
    nonisolated static let chartFlowRetryWindow: TimeInterval = 150

    /// Fix round M3: takes back the chart's flow from the server (a lost book, or a flow made on another phone).
    private func adoptChartFlow(_ page: ChartPage) async -> Bool {
        await refreshDiscoverStatus()
        let base = Self.chartFlowName(page).lowercased()
        func named(_ name: String) -> Bool {
            let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard n.hasPrefix(base) else { return false }
            let rest = n.dropFirst(base.count)
            return rest.isEmpty || (rest.first == " " && rest.dropFirst().allSatisfy(\.isNumber) && rest.count > 1)
        }
        let taken = Set(aurralFeeds.chartFlows.playlistIds)
        let book = aurralFeeds.chartFlows
        guard let found = discover.status?.sharedPlaylists.first(where: {
            $0.sourceName == AurralClient.chartFlowSourceName && named($0.name) && !taken.contains($0.id)
                && !book.wasRemoved($0.id)   // re-review I3: removed or dropped here: its queued delete hasn't run yet
        }) else { return false }
        let now = aurralFeeds.now()
        let count = min(ChartFlowPlan.maxSongs, max(1, found.size ?? Self.newChartFlowCount(chartLength: page.songs.count)))
        aurralFeeds.noteChartFlow(ChartFlow(chartKey: page.chart.key, playlistId: found.id, name: found.name, count: count,
                                            createdAt: now, refreshedAt: now, confirmed: true))
        return true
    }

    /// Follows the chart's flow while Trending is open: every `every` until it settles (in your flows, couldn't create).
    func followChartFlow(_ page: ChartPage, every: Duration = .seconds(30), onPhase: @MainActor (ChartFlowPhase?) -> Void) async {
        while !Task.isCancelled {
            let phase = await checkChartFlow(page)
            onPhase(phase)
            switch phase {
            case .settingUp?, .live(.preparing)?, .live(.downloading)?, .live(.waitingForDownloader)?, .live(.unreadable)?: break
            default: return
            }
            do { try await Task.sleep(for: every) } catch { return }
        }
    }

    /// Songs: N: the flow now holds the top `count` of `page` (the songs on screen): the songs that leave are taken out
    /// with their files, the ones that come in are added.
    @discardableResult
    func resizeChartFlow(_ page: ChartPage, count: Int) async throws -> ChartFlow {
        // Round 40 A2 (D589, owner Q1): a live chart holds the whole chart; Songs: N goes for it.
        if let flow = chartFlow(for: page.chart), liveChartFollowsHere(playlistId: flow.playlistId) { throw AurralError.notPermitted }
        return try await whileSendingByHand(page.chart) { try await sendChartFlow(page, count: count) }
    }

    /// Refresh now: the chart is read again and the flow given its top N as they are now.
    @discardableResult
    func refreshChartFlow(_ chart: TrendingChart) async throws -> ChartFlow {
        guard let flow = chartFlow(for: chart) else { throw AurralError.notFound }
        guard flow.confirmed else { throw AurralError.runActive }
        // Round 40 A2 (D590): on a live chart, Refresh now is Update now (the whole chart); a big change asks first.
        if let live = liveChart(for: chart), live.playlistId == flow.playlistId {
            if case .bigChange(let leaving, let of) = try await updateLiveChart(live) {
                throw LiveChartBigChange(leaving: leaving, of: of)
            }
            return chartFlow(for: chart) ?? flow
        }
        _ = try chartFlowClient()
        return try await whileSendingByHand(chart) {
            let page = try await chartPage(chart, fresh: true)
            if aurralFeeds.trending?.chart == chart { await aurralFeeds.refresh(.trending, force: true) }
            return try await sendChartFlow(page, count: flow.count)
        }
    }

    /// Fix round I2: the changes between the flow's songs (its jobs on the server) and the top `count`, sent as one
    /// removal (Aurral deletes the leaving songs' files it alone holds) and one append; nothing when nothing changed.
    private func sendChartFlow(_ page: ChartPage, count: Int) async throws -> ChartFlow {
        guard var flow = chartFlow(for: page.chart) else { throw AurralError.notFound }
        guard flow.confirmed else { throw AurralError.runActive }   // M2: still being made on the server
        let client = try chartFlowClient()
        let tracks = ChartFlowPlan.tracks(from: Self.flowTracks(page.songs), count: count)
        guard !tracks.isEmpty else { throw AurralError.notFound }
        do {
            guard let jobs = try await client.playlistJobs(flow.playlistId) else { throw AurralError.notFound }
            let change = ChartFlowPlan.changes(jobs: jobs, wanted: tracks)
            for batch in stride(from: 0, to: change.remove.count, by: ChartFlowPlan.maxSongs) {
                let ids = Array(change.remove[batch..<min(batch + ChartFlowPlan.maxSongs, change.remove.count)])
                _ = try await client.removeChartFlowSongs(playlistId: flow.playlistId, jobIds: ids)
            }
            if !change.add.isEmpty { _ = try await client.appendChartFlowSongs(playlistId: flow.playlistId, tracks: change.add) }
        } catch AurralError.notFound {
            aurralFeeds.forgetChartFlow(page.chart.key, removed: true)   // removed on the server: Create flow… again
            throw AurralError.notFound
        } catch {
            noteAurralError(error)
            await noteAurralChanged(error)   // round 29 A fix round 2 (m1): kept, and the bootstrap read again
            throw error
        }
        flow.count = tracks.count
        flow.refreshedAt = aurralFeeds.now()
        aurralFeeds.noteChartFlow(flow)
        afterChartFlowChange()
        return flow
    }

    /// Remove flow: the playlist is removed from the server (with the songs only it brought in), and the chart has no
    /// flow. Not while the server is still making it (M2).
    func removeChartFlow(_ chart: TrendingChart) async throws {
        guard let flow = chartFlow(for: chart) else { return }
        guard flow.confirmed else { throw AurralError.runActive }
        let client = try chartFlowClient()
        do { try await client.deleteChartFlow(playlistId: flow.playlistId) } catch {
            noteAurralError(error)
            await noteAurralChanged(error)   // round 29 A fix round 2 (m1)
            throw error
        }
        aurralFeeds.forgetChartFlow(chart.key, removed: true)
        afterChartFlowChange()
    }

    // MARK: - New flows and keeping up (round 27 D2)

    /// Round 27 D2 (per owner Q4, D320; supersedes D134's "25 to start"): Create flow… starts at the whole chart, up to
    /// 100 songs.
    nonisolated static func newChartFlowCount(chartLength: Int) -> Int { max(1, min(chartLength, ChartFlowPlan.maxSongs)) }

    /// How long a flow waits between keeping up with its chart.
    nonisolated static let chartFlowKeepUpInterval: TimeInterval = 24 * 60 * 60

    /// Round 27 D2 (owner item 16, D319; amends D134, whose Refresh now stays for "now"): the chart was read (Trending,
    /// or its Home shelf), so its flow follows it, at most once a day. Sent only when:
    /// - Aurral is set up, online, with accessFlow, and the chart has a **confirmed** flow that the user's own list
    ///   (the status, scoped to them) still holds: never another user's;
    /// - its songs were last sent at least `chartFlowKeepUpInterval` ago, and nothing is sending it now (a Refresh now,
    ///   Songs: N or another keep-up: `chartFlowsSending`, fix round 1 I3);
    /// - its run isn't under way (D61's `isFlowRunActive`);
    /// - the chart still lists at least the flow's N songs (fix round 1 M3: a short read never shrinks the flow), and
    ///   its top N (artist and title, `ChartFlowPlan.tracks`) differ from the flow's songs as Discover last read them
    ///   (its jobs: the songs Magpie sent). Unknown jobs: nothing (when in doubt, don't write).
    /// Then the time is saved as "sent" before anything goes (M6: a failed send waits for the next day), and the
    /// existing update goes: the songs that left are removed, the new ones added (`sendChartFlow`, the same routes and
    /// bodies as Refresh now; it reads the flow's songs fresh and sends nothing if they already match). A 404 forgets
    /// the flow (D131). Answers whether it sent. Screens call `keepChartFlowUpInBackground` (fix round 1 I2).
    @discardableResult
    func keepChartFlowUp(_ page: ChartPage) async -> Bool {
        guard aurralSetUp, !isOffline, aurralCanAddFlow, aurralClient != nil else { return false }
        guard var flow = chartFlow(for: page.chart), flow.confirmed else { return false }
        // Round 40 A2 (D589): a live chart is kept up after each status read, to the whole chart (`keepLiveChartsUp`).
        guard !liveChartFollowsHere(playlistId: flow.playlistId) else { return false }
        guard discover.status?.sharedPlaylists.contains(where: { $0.id == flow.playlistId }) == true else { return false }
        let now = aurralFeeds.now()
        guard now.timeIntervalSince(flow.refreshedAt) >= Self.chartFlowKeepUpInterval,
              !chartFlowsSending.contains(flow.playlistId), !isFlowRunActive(flow.playlistId) else { return false }
        let wanted = ChartFlowPlan.tracks(from: Self.flowTracks(page.songs), count: flow.count)
        let jobs = discover.jobs.filter { $0.flowId == flow.playlistId }
        guard !wanted.isEmpty, wanted.count >= flow.count, !jobs.isEmpty else { return false }
        let change = ChartFlowPlan.changes(jobs: jobs, wanted: wanted)
        guard !change.remove.isEmpty || !change.add.isEmpty else { return false }
        // M6: saved as sent before it goes (no await between the checks above and this mark); held as sending until
        // it's done, so a Refresh now or Songs: N waits its turn (I3).
        flow.refreshedAt = now
        aurralFeeds.noteChartFlow(flow)
        chartFlowsSending.insert(flow.playlistId)
        defer { chartFlowsSending.remove(flow.playlistId) }
        Log.logger("discover").info("chart flow keeps up: \(change.remove.count, privacy: .public) out, \(change.add.count, privacy: .public) in")
        do {
            _ = try await sendChartFlow(page, count: flow.count)
            return true
        } catch {
            return false   // noted by the send; a 404 forgot the flow
        }
    }

    /// Fix round 1 (I2): keeps the chart's flow up in its own task, so leaving the page, switching charts or a pull to
    /// refresh never cancels a send half way (its songs out but not yet in, marked as sent for a day).
    @discardableResult
    func keepChartFlowUpInBackground(_ page: ChartPage) -> Task<Bool, Never> {
        Task { [weak self] in await self?.keepChartFlowUp(page) ?? false }
    }

    /// Runs a Refresh now or Songs: N with the flow marked as sending; refused (`runActive`, "try again in a moment")
    /// while a keep-up or another change is sending it (fix round 1 I3: never two sends of one flow at once).
    private func whileSendingByHand<T>(_ chart: TrendingChart, _ work: () async throws -> T) async throws -> T {
        guard let id = chartFlow(for: chart)?.playlistId else { return try await work() }
        guard !chartFlowsSending.contains(id) else { throw AurralError.runActive }
        chartFlowsSending.insert(id)
        defer { chartFlowsSending.remove(id) }
        return try await work()
    }

    /// Your flows and Home's shelf read again behind the change (the playlist joins, changes or leaves as the server
    /// publishes it).
    private func afterChartFlowChange() {
        Task { [weak self] in
            await self?.refreshDiscover(force: true)
            self?.homeFeedSlot?.sectionsChanged([.discover])
        }
    }
}

/// A chart flow's state on Trending (fix round I1): being made on the server, not made (Retry), or A4's phases once
/// the server lists it.
enum ChartFlowPhase: Equatable, Sendable {
    case settingUp
    case couldntCreate
    case live(AddFlowPhase)
}
