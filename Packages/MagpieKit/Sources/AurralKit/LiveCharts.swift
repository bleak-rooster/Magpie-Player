import Foundation
import MagpieCore

// Round 40 A1 (owner, 2026-12-15): live trending playlists (D584–D587). "When you create a playlist for trending …
// ensure that it is kept up to date with whatever trending shows. It should not be a static playlist."
//
// A live chart is a role an Aurral playlist of the user's plays, never a new server object, and its definition lives in
// Aurral, never on one device:
// - **Server-kept** (Aurral 3, a country's or the worldwide chart): Aurral's own synced import of the chart's Deezer
//   playlist (Add flow, `…/deezer/:id/library`). Aurral re-reads it every day with no app open and replaces its songs
//   with the chart's, keeping the files of songs that left (`keepRemovedTracks`). Its status names the chart
//   (`importSource.externalId`); 2.13's doesn't, so 2.13 never uses this path.
// - **Client-kept** (a genre chart, which Aurral can't import, or any chart on 2.13): the chart flow ("Charts", D130),
//   which any open Magpie keeps up after a status read (`LiveChartKeepUpPlan`).
// - **Old chart flow** (Aurral 3, a country's or the worldwide chart flow): offered once to be made live
//   (`LiveChartMigration`), never converted by itself.
// Everything here is pure: the app reads, decides, saves and sends (A2).

/// The charts Magpie can name: each country's and the worldwide chart's Deezer playlist (the bundled
/// `ChartPlaylists.json`), each chart's own name as its chart flow is called ("Top Australia", "Top Rap/Hip Hop"), and
/// the chart flows this device made (its `ChartFlowBook`: playlist id → chart). Keys are `TrendingChart.key`s; any
/// other key is ignored.
public struct LiveChartTable: Sendable, Equatable {
    /// Deezer playlist id → "worldwide" or "country:<ISO>".
    public var playlists: [String: String]
    /// A chart's own name → its key ("Top Australia" → "country:AU", "Top Rap/Hip Hop" → "genre:116").
    public var names: [String: String]
    /// An Aurral playlist this device made for a chart → its key (D133's book).
    public var flows: [String: String]

    public init(playlists: [String: String] = [:], names: [String: String] = [:], flows: [String: String] = [:]) {
        self.playlists = playlists; self.names = names; self.flows = flows
    }

    /// The country or worldwide chart whose Deezer playlist is `externalId`.
    func chart(externalId: String) -> TrendingChart? {
        playlists[externalId].flatMap(TrendingChart.init(key:)).flatMap { $0.isImportable ? $0 : nil }
    }

    /// The chart a chart flow holds: the book's, else by its name, case, accents and spacing folded, with Create
    /// flow's free-name number ("Top Australia 2") read past.
    func chart(flowId: String, name: String) -> TrendingChart? {
        if let key = flows[flowId], let chart = TrendingChart(key: key) { return chart }
        let folded = ChartFlowPlan.fold(name)
        var byName: [String: String] = [:]
        for (chartName, key) in names { byName[ChartFlowPlan.fold(chartName)] = key }
        if let key = byName[folded] { return TrendingChart(key: key) }
        let words = folded.split(separator: " ")
        guard words.count > 1, let last = words.last, last.count <= 4, last.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return byName[words.dropLast().joined(separator: " ")].flatMap(TrendingChart.init(key:))
    }

    /// The Deezer playlist Add flow is sent for a country's or the worldwide chart (the lowest id when two name it).
    public func deezerPlaylistId(forChartKey key: String) -> String? {
        guard let chart = TrendingChart(key: key), chart.isImportable else { return nil }
        return playlists.filter { $0.value == chart.key }.keys.sorted().first
    }
}

extension TrendingChart {
    /// A Deezer playlist Aurral can import (a country's or the worldwide chart); a genre chart is no playlist.
    var isImportable: Bool { if case .genre = self { false } else { true } }
}

/// Round 40 A1 (D584): what one of the user's Aurral playlists is as a live chart, and who keeps it.
public enum LiveChartRole: Sendable, Equatable, Hashable {
    /// Aurral keeps it (its synced import of the chart, Aurral 3 only).
    case serverKept(chartKey: String)
    /// Magpie keeps it (a chart flow: a genre chart, or any chart on 2.13).
    case clientKept(chartKey: String)
    /// A country's or the worldwide chart flow on Aurral 3: not live yet, offered to be made live.
    case oldChartFlow(chartKey: String)

    public var chartKey: String {
        switch self {
        case .serverKept(let key), .clientKept(let key), .oldChartFlow(let key): key
        }
    }

    /// It follows its chart (by Aurral or by Magpie).
    public var isLive: Bool { if case .oldChartFlow = self { false } else { true } }

    /// The role of `item`, one of the user's own playlists as Aurral last listed it; nil when it is no live chart:
    /// another user's or an ownerless one (D212: when in doubt, don't), a playlist made by hand or imported from
    /// anything but a chart, an import Aurral doesn't keep in sync, a chart flow Magpie can't name, or any item on an
    /// Aurral Magpie can't vouch for (`.none`).
    public static func of(_ item: AurralFlow, user: AurralUser?, contract: AurralContract,
                          table: LiveChartTable) -> LiveChartRole? {
        guard let user, contract != .none, item.ownerUserId != nil || item.ownerUsername != nil,
              item.belongs(to: user) else { return nil }
        if let provider = item.importProvider {
            guard contract == .v2_3x, provider == "deezer-playlist", item.syncEnabled, let id = item.importExternalId,
                  let chart = table.chart(externalId: id) else { return nil }
            return .serverKept(chartKey: chart.key)
        }
        guard item.sourceName == AurralClient.chartFlowSourceName,
              let chart = table.chart(flowId: item.id, name: item.name) else { return nil }
        guard chart.isImportable, contract == .v2_3x else { return .clientKept(chartKey: chart.key) }
        return .oldChartFlow(chartKey: chart.key)
    }

    /// Each of the status's playlists that has a role, in the status's order.
    public static func roles(in status: AurralStatus, user: AurralUser?, contract: AurralContract,
                             table: LiveChartTable) -> [LiveChartItem] {
        status.sharedPlaylists.compactMap { item in
            of(item, user: user, contract: contract, table: table).map { LiveChartItem(item: item, role: $0) }
        }
    }
}

/// One of the user's playlists and its live-chart role.
public struct LiveChartItem: Sendable, Equatable {
    public var item: AurralFlow
    public var role: LiveChartRole

    public init(item: AurralFlow, role: LiveChartRole) { self.item = item; self.role = role }
}

/// Round 40 A1 (owner, 2026-12-15, D585; supersedes D319's "only after that chart is read" as A2 wires it): how a
/// client-kept live chart follows its chart. Every client-kept chart is due after a status read, within D319's guards
/// (online, permitted, the user's own and listed: its role says so, a day since this device last sent it, no run under
/// way, not already sending, its songs known), at most `maxPerStatusRead` per read, each read one at a time. What it
/// sends is the chart's whole list (up to 100, `ChartFlowPlan.maxSongs`), and nothing when in doubt:
/// - (a) a short read: fewer than `minimumSongs`, or fewer than 90% of what the flow holds (counted up to 100);
/// - (b) a big change: more than half the flow's songs would leave at once (Refresh now, by hand and after its
///   confirmation, may);
/// - (c) a song held twice (case, accents and spacing folded) loses its repeats (`ChartFlowPlan.changes`);
/// - the songs coming in go before the songs leaving, so the playlist is never empty between two sends.
public enum LiveChartKeepUpPlan {
    /// How long a chart waits between two keep-ups from one device (D319).
    public static let interval: TimeInterval = 24 * 60 * 60
    /// The most keep-ups one status read starts.
    public static let maxPerStatusRead = 10
    /// A chart read with fewer songs than this is no chart to follow.
    public static let minimumSongs = 10

    /// One send, in order: the songs coming in (`appendChartFlowSongs`, 1–100) or the jobs leaving
    /// (`removeChartFlowSongs`, 1–100 per send).
    public enum Send: Sendable, Equatable {
        case append([ChartFlowTrack])
        case remove([String])
    }

    public enum Decision: Sendable, Equatable {
        /// Send these, in this order.
        case send([Send])
        /// The flow holds the chart already.
        case upToDate
        /// The flow's songs weren't read (or it holds none): nothing.
        case jobsUnknown
        /// (a): the chart read short: nothing.
        case shortRead
        /// (b): `leaving` of the flow's `of` songs would go at once: nothing without the owner's tap.
        case bigChange(leaving: Int, of: Int)
    }

    /// What follows `chart` (the chart as read, in order) for the flow holding `jobs` (its songs as Aurral lists them;
    /// nil when unread). `byHand`: Refresh now after its confirmation, which lifts (b) only.
    public static func decide(chart: [ChartFlowTrack], jobs: [AurralJob]?, byHand: Bool = false) -> Decision {
        guard let jobs else { return .jobsUnknown }
        let held = Set(jobs.filter { $0.upgradeForJobId == nil }.map { ChartFlowPlan.songKey($0.artistName, $0.trackName) }
            .filter { !$0.isEmpty })
        guard !held.isEmpty else { return .jobsUnknown }
        let wanted = ChartFlowPlan.tracks(from: chart, count: ChartFlowPlan.maxSongs)
        guard wanted.count >= minimumSongs, wanted.count * 10 >= min(held.count, ChartFlowPlan.maxSongs) * 9 else {
            return .shortRead
        }
        let leaving = held.subtracting(wanted.map { ChartFlowPlan.songKey($0.artistName, $0.trackName) }).count
        if !byHand, leaving * 2 > held.count { return .bigChange(leaving: leaving, of: held.count) }
        let change = ChartFlowPlan.changes(jobs: jobs, wanted: wanted)
        var sends: [Send] = change.add.isEmpty ? [] : [.append(change.add)]
        for start in stride(from: 0, to: change.remove.count, by: ChartFlowPlan.maxSongs) {
            sends.append(.remove(Array(change.remove[start..<min(start + ChartFlowPlan.maxSongs, change.remove.count)])))
        }
        return sends.isEmpty ? .upToDate : .send(sends)
    }

    /// D319's guards, as the app knows them for one chart now.
    public struct Gate: Sendable, Equatable {
        public var online: Bool
        /// Aurral set up and the user may change playlists (accessFlow / accessPlaylists).
        public var permitted: Bool
        /// When this device last sent this chart's keep-up (marked before the send, M6); nil: never.
        public var lastSent: Date?
        /// Its run is under way (D61).
        public var runActive: Bool
        /// A keep-up, Refresh now or delete of it is sending now.
        public var sending: Bool

        public init(online: Bool, permitted: Bool, lastSent: Date?, runActive: Bool, sending: Bool) {
            self.online = online; self.permitted = permitted; self.lastSent = lastSent
            self.runActive = runActive; self.sending = sending
        }
    }

    /// The chart may be read and kept up now: client-kept, every guard holds, and a day has passed since its last send
    /// (one marked in the future, after the clock moved back, waits).
    public static func isDue(role: LiveChartRole?, gate: Gate, now: Date) -> Bool {
        guard case .clientKept? = role, gate.online, gate.permitted, !gate.runActive, !gate.sending else { return false }
        guard let last = gate.lastSent else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// One playlist a status read lists, with its role and guards.
    public struct Candidate: Sendable, Equatable {
        public var id: String
        public var role: LiveChartRole?
        public var gate: Gate

        public init(id: String, role: LiveChartRole?, gate: Gate) { self.id = id; self.role = role; self.gate = gate }
    }

    /// The playlists to keep up after one status read: the due ones, never sent first, then the longest waiting, at
    /// most `maxPerStatusRead` (the rest wait for the next read).
    public static func due(_ candidates: [Candidate], now: Date) -> [String] {
        candidates.enumerated().filter { isDue(role: $0.element.role, gate: $0.element.gate, now: now) }
            .sorted { a, b in
                switch (a.element.gate.lastSent, b.element.gate.lastSent) {
                case (nil, nil): a.offset < b.offset
                case (nil, _): true
                case (_, nil): false
                case let (x?, y?): x == y ? a.offset < b.offset : x < y
                }
            }
            .prefix(maxPerStatusRead).map(\.element.id)
    }
}

/// Round 40 A1 (owner, 2026-12-15, Q2 and Q4; D587): making an old country or worldwide chart flow live on Aurral 3,
/// keeping its name, after the owner's "Make them live" (asked once per device, A2). Aurral 3 can't give a playlist an
/// import source, so the old one is replaced: removed first (D212's delete; Aurral 3 keeps the files, D358), then, once
/// a fresh status no longer lists it, Aurral's synced import of the chart is added (Add flow), which Aurral names after
/// the chart, the same name, because the old one is gone. Each step is saved before its send (M6). After a relaunch,
/// or any status read, `next` decides from the saved step and a fresh status that is the user's whole list (D570's
/// `userKnown`): nothing is sent again on a guess. A removal still listed after `resendAfter` is proven still there, so
/// it goes again (D212's limit); an add not listed after `resendAfter` goes again (Aurral adds one per user and chart:
/// `alreadyAdded`). A chart already live gets only the removal. Never on 2.13, never another user's, never a genre chart.
public enum LiveChartMigration {
    /// How long a sent step waits for a status to show it before it may go again.
    public static let resendAfter: TimeInterval = 120

    public enum Step: String, Codable, Sendable { case removing, adding, done }

    /// One chart flow being made live (saved with the device's book).
    public struct Entry: Codable, Sendable, Equatable {
        public var chartKey: String
        /// The old chart flow's Aurral playlist.
        public var oldId: String
        public var step: Step
        /// When the step's send was marked (before it went); nil: not sent yet.
        public var sentAt: Date?

        public init(chartKey: String, oldId: String, step: Step = .removing, sentAt: Date? = nil) {
            self.chartKey = chartKey; self.oldId = oldId; self.step = step; self.sentAt = sentAt
        }
    }

    public enum Action: Sendable, Equatable {
        /// Save `mark(_:for:at:)`, then send D212's delete of the old playlist.
        case remove(playlistId: String)
        /// Save `mark(_:for:at:)`, then send Add flow for the chart's Deezer playlist.
        case add(deezerPlaylistId: String)
        /// The chart is live: save it done.
        case finish
        /// Wait for the next status read.
        case wait
        /// Nothing to do, ever (done, not on this Aurral, not the user's, not that chart's flow any more).
        case nothing
    }

    /// The old chart flows to offer ("Keep your chart playlists up to date?"), one entry each, in the status's order.
    public static func offer(status: AurralStatus, user: AurralUser?, contract: AurralContract,
                             table: LiveChartTable) -> [Entry] {
        guard contract == .v2_3x else { return [] }
        return LiveChartRole.roles(in: status, user: user, contract: contract, table: table).compactMap { found in
            guard case .oldChartFlow(let key) = found.role else { return nil }
            return Entry(chartKey: key, oldId: found.item.id)
        }
    }

    /// What `entry` does next, from a fresh status read now.
    public static func next(_ entry: Entry, status: AurralStatus, user: AurralUser?, contract: AurralContract,
                            table: LiveChartTable, now: Date) -> Action {
        guard contract == .v2_3x, let user, entry.step != .done,
              let chart = TrendingChart(key: entry.chartKey), chart.isImportable,
              let deezerId = table.deezerPlaylistId(forChartKey: chart.key) else { return .nothing }
        guard status.userKnown else { return .wait }
        let live = LiveChartRole.roles(in: status, user: user, contract: contract, table: table)
            .contains { $0.role == .serverKept(chartKey: chart.key) }
        func waiting() -> Bool { entry.sentAt.map { now.timeIntervalSince($0) < resendAfter } ?? false }
        switch entry.step {
        case .removing:
            if let old = (status.sharedPlaylists + status.flows).first(where: { $0.id == entry.oldId }) {
                guard LiveChartRole.of(old, user: user, contract: contract, table: table) == .oldChartFlow(chartKey: chart.key)
                else { return .nothing }
                return waiting() ? .wait : .remove(playlistId: entry.oldId)
            }
            return live ? .finish : .add(deezerPlaylistId: deezerId)
        case .adding:
            if live { return .finish }
            return waiting() ? .wait : .add(deezerPlaylistId: deezerId)
        case .done:
            return .nothing
        }
    }

    /// The entry to save before `action` is sent (M6).
    public static func mark(_ entry: Entry, for action: Action, at now: Date) -> Entry {
        var marked = entry
        switch action {
        case .remove: marked.step = .removing; marked.sentAt = now
        case .add: marked.step = .adding; marked.sentAt = now
        case .finish: marked.step = .done
        case .wait, .nothing: break
        }
        return marked
    }
}
