import Foundation
import MagpieCore

// Aurral 2.10.0's answers (docs/research/aurral.md), read leniently: every field optional, a bad element dropped, never
// a crash on a newer or older shape. Measured before parsing (JSONNesting), like every other client.

// The lenient readers (`object`, `string`, `int`, ...) live in AurralJSON.swift.

/// The version Magpie is built for.
public enum AurralVersion {
    public static let builtFor = (major: 2, minor: 10)

    public enum Compatibility: Sendable, Equatable {
        /// 2.10.x.
        case supported(String)
        /// Later than 2.10: tolerated (routes may be missing; each read copes).
        case newer(String)
        /// Earlier than 2.10.
        case older(String)
        /// No version said.
        case unknown
    }

    public static func compatibility(_ version: String?) -> Compatibility {
        guard var text = version?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return .unknown }
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let numbers = text.split(separator: ".").prefix(2).map { Int($0.prefix { $0.isNumber }) }
        guard numbers.count == 2, let major = numbers[0], let minor = numbers[1] else { return .unknown }
        if (major, minor) == builtFor { return .supported(text) }
        return (major, minor) > builtFor ? .newer(text) : .older(text)
    }
}

/// `GET /api/health`.
public struct AurralHealth: Sendable, Equatable {
    public var appVersion: String?
    public var compatibility: AurralVersion.Compatibility { AurralVersion.compatibility(appVersion) }

    public init(appVersion: String?) { self.appVersion = appVersion }

    static func decode(_ data: Data) -> AurralHealth {
        let o = object(data) as? [String: Any] ?? [:]
        return AurralHealth(appVersion: o.string("appVersion") ?? o.string("version"))
    }
}

/// One flow (`/api/playlists/status` `flows[]`).
public struct AurralFlow: Sendable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var enabled: Bool
    /// Round 13: the Aurral user who owns it (`ownerUserId`; nil on a flow from before Aurral had users).
    public var ownerUserId: Int?
    public var ownerUsername: String?
    public var size: Int?
    public var nextRunAt: Date?
    /// When the flow's last run happened (a change says a run finished: Refresh Flow's latch, fix I3).
    public var lastRunAt: Date?
    /// Round 14 A4: Aurral queues the flow's songs itself (`autoDownload`); false: Magpie offers Download songs. nil:
    /// not said (2.10, a synced playlist).
    public var autoDownload: Bool?
    /// Round 14 A4 fix round 1 (I2): a static playlist's source (`importSource.provider`): "deezer-playlist" for Add flow's
    /// (Discover playlists and charts), "spotify-playlist" and others for imports; nil for a flow or a hand-made one.
    public var importProvider: String?
    /// Round 15 C2 fix round (M3): a static playlist's `sourceName` ("Charts" for a chart flow Magpie made).
    public var sourceName: String?
    /// Round 16: a recipe flow's recipe (status `flows[]` only; nil for a shared playlist).
    public var recipe: FlowRecipe?
    /// Round 29 A (owner, 2026-11-23): when Aurral made it (`createdAt`, ms since 1970 or ISO 8601; Aurral 3's file
    /// names give a name's oldest owner the bare name, D359). Nil when absent or out of range. (D352)
    public var createdAt: Date?
    /// Round 29 A (owner, 2026-11-23): the flow a static playlist was made from (`sourceFlowId`, Aurral 3), at most
    /// 100 characters; nil otherwise. (D352)
    public var sourceFlowId: String?
    /// Round 29 A (owner, 2026-11-23): the Aurral users a static playlist is shared with (`members[].id`, Aurral 3),
    /// at most 100; empty when none or not said. (D352)
    public var memberUserIds: [Int] = []
    /// Round 40 A1 (owner, 2026-12-15): the chart a synced import follows (`importSource.externalId`, Aurral 3; a Deezer
    /// playlist id, 1–20 digits, a string or a whole number); nil when absent, odd, or on 2.13, whose status doesn't
    /// send it. (D584)
    public var importExternalId: String?
    /// Round 40 A1: Aurral keeps the import in sync by itself (`importSource.syncEnabled`, a JSON `true` only). (D584)
    public var syncEnabled = false
    /// Round 40 A1: when its songs last changed (`updatedAt`, ms since 1970 or ISO 8601; Aurral moves it only when the
    /// content changes). Nil when absent or out of range. (D584)
    public var updatedAt: Date?

    public init(id: String, name: String, enabled: Bool = true, ownerUserId: Int? = nil, ownerUsername: String? = nil,
                size: Int? = nil, nextRunAt: Date? = nil, lastRunAt: Date? = nil) {
        self.id = id; self.name = name; self.enabled = enabled; self.ownerUserId = ownerUserId
        self.ownerUsername = ownerUsername; self.size = size; self.nextRunAt = nextRunAt; self.lastRunAt = lastRunAt
    }

    /// Round 13: the flow is `user`'s. By its owner's id; failing that, its owner's name (case folded); a flow with no
    /// owner at all is from before Aurral had users, so an admin's (Aurral itself shows it only to admins).
    public func belongs(to user: AurralUser) -> Bool {
        if let ownerUserId { return ownerUserId == user.id }
        if let ownerUsername { return ownerUsername.lowercased() == user.username.lowercased() }
        return user.isAdmin
    }
}

/// A flow's song counts (`flowStats[<flowId>]`).
public struct AurralFlowStats: Sendable, Equatable {
    public var total: Int?
    public var pending: Int?
    public var downloading: Int?
    public var done: Int?
    public var failed: Int?

    public init(total: Int? = nil, pending: Int? = nil, downloading: Int? = nil, done: Int? = nil, failed: Int? = nil) {
        self.total = total; self.pending = pending; self.downloading = downloading; self.done = done; self.failed = failed
    }
}

/// How far a flow's run has got.
public struct AurralProgress: Sendable, Equatable {
    public var done: Int
    public var total: Int
    public init(done: Int, total: Int) { self.done = done; self.total = total }
}

/// `GET /api/playlists/status`, the parts Magpie reads.
public struct AurralStatus: Sendable, Equatable {
    public var flows: [AurralFlow]
    public var flowStats: [String: AurralFlowStats]
    /// The worker is downloading something now.
    public var workerProcessing: Bool
    public var workerActiveCount: Int
    /// A flow is being generated or queued (`operationQueue`).
    public var operationProcessing: Bool
    public var operationPending: Int
    /// Aurral's own line ("Next update in 5 days").
    public var hint: Hint?
    /// Round 29 A (D352): on Aurral 3 read from `staticPlaylists[]`, else `sharedPlaylists[]` (the Swift name stays).
    /// Round 14 A4 (D94): the user's synced playlists (`sharedPlaylists[]`): Add flow makes one from a Discover
    /// playlist or a chart (`POST /api/discover/editorial/:id/library`), and Aurral publishes it to Navidrome under its
    /// name like a flow. Read as flows (id, name, owner); Refresh Flow never applies to them.
    public var sharedPlaylists: [AurralFlow] = []
    /// Round 22 R22A (D184): the flows and playlists of Aurral's other users, which Aurral shows an admin. Never
    /// Discover's own (no Refresh, no songs read from them, D72), but their Navidrome playlists are Aurral's too, so
    /// they stay out of Playlists and are shown under Discover. Set by `scoped(to:)`; empty with no user.
    public var othersPlaylists: [AurralFlow] = []
    /// Round 37 A (owner, 2026-12-13, D570): this status was scoped to a known user (`scoped(to:)` with one), so it is
    /// Aurral's whole answer for that user: an item it doesn't list is gone. False for one decoded or made unscoped, and
    /// for Z1's fail-closed scoping with no user, which proves nothing.
    public var userKnown = false
    /// R37A fix round 1 (I1, M4): the answer held Aurral's whole lists: a `flows` array, and no list cut at
    /// `aurralListCap`. False for a 2xx `{}` or `{"error":…}`, which then prove nothing. True for a status made in code.
    public var listsComplete = true

    public struct Hint: Sendable, Equatable {
        public var phase: String?
        public var message: String?
    }

    public init(flows: [AurralFlow], flowStats: [String: AurralFlowStats] = [:], workerProcessing: Bool = false,
                workerActiveCount: Int = 0, operationProcessing: Bool = false, operationPending: Int = 0, hint: Hint? = nil) {
        self.flows = flows; self.flowStats = flowStats; self.workerProcessing = workerProcessing
        self.workerActiveCount = workerActiveCount; self.operationProcessing = operationProcessing
        self.operationPending = operationPending; self.hint = hint
    }

    /// Round 13: only `user`'s flows and their counts (Aurral shows an admin every user's flows; Magpie's playlists
    /// are the signed-in user's). Aurral's own progress (worker, operation queue, hint) is shared and stays.
    /// Fails closed: with no user (signed out meanwhile), no flows.
    public func scoped(to user: AurralUser?) -> AurralStatus {
        var scoped = self
        scoped.flows = user.map { user in flows.filter { $0.belongs(to: user) } } ?? []
        scoped.sharedPlaylists = user.map { user in sharedPlaylists.filter { $0.belongs(to: user) } } ?? []   // round 14 A4
        scoped.othersPlaylists = user.map { user in (flows + sharedPlaylists).filter { !$0.belongs(to: user) } } ?? []   // D184
        let ids = Set((scoped.flows + scoped.sharedPlaylists).map(\.id))
        scoped.flowStats = flowStats.filter { ids.contains($0.key) }
        scoped.userKnown = user != nil && listsComplete   // Round 37 A (D570); fix round 1 (I1, M4)
        return scoped
    }

    /// A run is under way for this flow (or Aurral is busy generating one): Refresh Flow is refused. A flow is busy
    /// while it has songs pending or downloading; Aurral as a whole while its operation queue works or waits.
    public func isRunActive(flowId: String) -> Bool {
        if operationProcessing || operationPending > 0 { return true }
        guard let stats = flowStats[flowId] else { return false }
        return (stats.pending ?? 0) + (stats.downloading ?? 0) > 0
    }

    /// The flow's run so far, while one is under way and its counts are known.
    public func progress(flowId: String) -> AurralProgress? {
        guard isRunActive(flowId: flowId), let stats = flowStats[flowId], let total = stats.total, total > 0 else { return nil }
        return AurralProgress(done: min(total, max(0, stats.done ?? 0)), total: total)
    }

    public static func decode(_ data: Data) throws -> AurralStatus {
        guard let o = object(data) as? [String: Any] else { throw AurralError.decoding }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        func date(_ text: String?) -> Date? { text.flatMap { iso.date(from: $0) ?? plain.date(from: $0) } }
        /// Round 29 A fix round 1 (security L4): ms since 1970 or ISO 8601, through this decode's one pair of formatters.
        func stamp(_ f: [String: Any], _ key: String) -> Date? {
            if let n = f[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                let ms = n.doubleValue
                return ms.isFinite && ms > 0 && ms < 1e15 ? Date(timeIntervalSince1970: ms / 1000) : nil
            }
            return date(f.string(key))
        }
        func flowList(_ key: String) -> [AurralFlow] {
            (o[key] as? [Any] ?? []).prefix(aurralListCap).compactMap { item -> AurralFlow? in
                guard let f = item as? [String: Any], let id = f.string("id") ?? f.int("id").map(String.init),
                      let name = f.string("name") else { return nil }
                var flow = AurralFlow(id: id, name: name, enabled: f.bool("enabled") ?? true, ownerUserId: f.int("ownerUserId"),
                                      ownerUsername: f.string("ownerUsername"), size: f.int("size") ?? f.int("trackCount"),
                                      nextRunAt: date(f.string("nextRunAt")), lastRunAt: date(f.string("lastRunAt")))
                flow.autoDownload = f.bool("autoDownload")
                flow.importProvider = f.dict("importSource")?.string("provider").map { String($0.prefix(64)) }
                // Round 40 A1 (D584): the chart a synced import follows, whether Aurral keeps it, when it last changed.
                if let source = f.dict("importSource") {
                    flow.importExternalId = source.idText("externalId").flatMap { AurralRoute.isDigits(Substring($0), max: 20) ? $0 : nil }
                    flow.syncEnabled = source.bool("syncEnabled") == true
                }
                flow.updatedAt = stamp(f, "updatedAt")
                flow.sourceName = f.string("sourceName").map { String($0.prefix(64)) }
                flow.createdAt = stamp(f, "createdAt")   // round 29 A (D352)
                flow.sourceFlowId = f.idText("sourceFlowId")
                flow.memberUserIds = f.objects("members", cap: 100).compactMap { $0.int("id") }
                if key == "flows" { flow.recipe = FlowRecipe.decode(f) }   // round 16
                return flow
            }
        }
        let flows = flowList("flows")
        var stats: [String: AurralFlowStats] = [:]
        for (id, value) in o.dict("flowStats") ?? [:] {
            guard let s = value as? [String: Any] else { continue }
            stats[id] = AurralFlowStats(total: s.int("total"), pending: s.int("pending"), downloading: s.int("downloading"),
                                        done: s.int("done"), failed: s.int("failed"))
        }
        let worker = o.dict("worker") ?? [:]
        let queue = o.dict("operationQueue") ?? [:]
        let hint = o.dict("hint").map { Hint(phase: $0.string("phase"), message: $0.string("message")) }
        var status = AurralStatus(flows: flows, flowStats: stats, workerProcessing: worker.bool("processing") ?? false,
                                  workerActiveCount: worker.int("activeCount") ?? 0,
                                  operationProcessing: queue.bool("processing") ?? false,
                                  operationPending: queue.int("pending") ?? 0, hint: hint)
        // Round 29 A (owner, 2026-11-23): Aurral 3 (app contract 2) names them `staticPlaylists`; 2.13 `sharedPlaylists`.
        // Both present: one per id, `staticPlaylists`'s copy first and winning. (D352)
        let staticLists = flowList("staticPlaylists")
        let staticIds = Set(staticLists.map(\.id))
        status.sharedPlaylists = staticLists + flowList("sharedPlaylists").filter { !staticIds.contains($0.id) }
        // R37A fix round 1 (I1, M4): only a body holding the flows list, with no list cut short, is the whole answer.
        let capped = ["flows", "staticPlaylists", "sharedPlaylists"].contains { ((o[$0] as? [Any])?.count ?? 0) >= aurralListCap }
        status.listsComplete = o["flows"] is [Any] && !capped
        return status
    }
}

/// One flow song (`GET /api/playlists/jobs`).
public struct AurralJob: Sendable, Equatable, Hashable {
    public var id: String
    /// The flow it belongs to (`playlistId`, else `playlistType`).
    public var flowId: String?
    public var artistName: String
    public var trackName: String
    public var albumName: String?
    public var artistMBID: MBID?
    public var trackMBID: MBID?
    public var durationMs: Int?
    /// Where Aurral put the file (container path).
    public var finalPath: String?
    public var status: String?
    /// Round 15 C2 re-review (M-a): a quality-upgrade job's original (2.13 `upgradeForJobId`); such a job is never the
    /// song's own in a chart flow.
    public var upgradeForJobId: String?
    /// Round 24 C fix round 1 (I4, D213): how far along it is, 0–100, when Aurral says (2.13's public job has no
    /// progress; `progress` is read for a later one), and Aurral's words about it (2.13: `error`; `message` and
    /// `statusMessage` first if present), trimmed, at most 200 characters. Nil when absent or odd.
    public var progress: Int?
    public var message: String?

    public init(id: String, flowId: String?, artistName: String, trackName: String, albumName: String? = nil,
                artistMBID: MBID? = nil, trackMBID: MBID? = nil, durationMs: Int? = nil, finalPath: String? = nil,
                status: String? = nil) {
        self.id = id; self.flowId = flowId; self.artistName = artistName; self.trackName = trackName
        self.albumName = albumName; self.artistMBID = artistMBID; self.trackMBID = trackMBID; self.durationMs = durationMs
        self.finalPath = finalPath; self.status = status
    }

    public var duration: TimeInterval? { durationMs.map { TimeInterval($0) / 1000 } }

    /// The file is Aurral's own download in its flow folder (`…/_flows/<flowId>/…`), not a Lidarr file it reused.
    public var isAurralsOwnFile: Bool {
        guard let path = finalPath else { return false }
        return path.split(separator: "/").contains("_flows")
    }

    /// A progress as a whole percent: a number (or a short numeric string), 0–1 read as a fraction, clamped to 0–100;
    /// nil for anything else (never a trapping conversion).
    static func percent(_ value: Any?) -> Int? {
        var number: Double?
        // Follow-up m2: a JSON 0, 1 or 1.0 also bridges to Bool; only a real true/false is refused.
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { number = n.doubleValue }
        if let text = value as? String, text.count <= 20 { number = Double(text.trimmingCharacters(in: .whitespaces)) }
        guard var v = number, v.isFinite else { return nil }
        if v > 0, v < 1 { v *= 100 }
        return Int(min(100, max(0, v)).rounded())
    }

    /// Aurral's words: a string, trimmed, at most 200 characters; nil when empty or not a string.
    static func words(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(200))
    }

    /// The jobs array, bare or as `{"jobs": [...]}`; jobs without an id, artist or track are dropped.
    public static func decodeList(_ data: Data) throws -> [AurralJob] {
        let root = object(data)
        guard let items = (root as? [Any]) ?? ((root as? [String: Any])?["jobs"] as? [Any]) else {
            throw AurralError.decoding
        }
        return items.compactMap { item in
            guard let j = item as? [String: Any], let id = j.string("id") ?? j.int("id").map(String.init),
                  let artist = j.string("artistName"), let track = j.string("trackName") else { return nil }
            var job = AurralJob(id: id, flowId: j.string("playlistId") ?? j.string("playlistType"), artistName: artist,
                                trackName: track, albumName: j.string("albumName"), artistMBID: j.mbid("artistMbid"),
                                trackMBID: j.mbid("trackMbid"), durationMs: j.int("durationMs"), finalPath: j.string("finalPath"),
                                status: j.string("status"))
            job.upgradeForJobId = j.string("upgradeForJobId").flatMap { $0.isEmpty ? nil : String($0.prefix(100)) }
            job.progress = Self.percent(j["progress"])
            job.message = ["message", "statusMessage", "error"].lazy.compactMap { Self.words(j[$0]) }.first
            return job
        }
    }
}

/// `GET /api/library/lookup/:mbid`.
public struct AurralArtistLookup: Sendable, Equatable {
    public var exists: Bool
    public init(exists: Bool) { self.exists = exists }

    static func decode(_ data: Data) -> AurralArtistLookup {
        AurralArtistLookup(exists: (object(data) as? [String: Any])?.bool("exists") ?? false)
    }
}

/// `POST /api/playlists/start/:flowId`'s answer.
public struct AurralStartResult: Sendable, Equatable {
    public var queued: Bool
    public init(queued: Bool) { self.queued = queued }

    static func decode(_ data: Data) -> AurralStartResult {
        let o = object(data) as? [String: Any] ?? [:]
        return AurralStartResult(queued: o.bool("queued") ?? o.bool("success") ?? true)
    }
}
