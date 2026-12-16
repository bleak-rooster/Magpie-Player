import AurralKit
import Foundation
import MagpieCore

/// Round 40 A2: what this device keeps about live charts, saved with Discover's feeds (per Navidrome account and Aurral
/// user, removed on sign-out).
struct LiveChartBook: Codable, Equatable, Sendable {
    /// Each old chart playlist being made live, by its Aurral id (D592: saved before each send).
    var migration: [String: LiveChartMigration.Entry] = [:]
    /// When this device last looked at (and, if needed, sent) each client-kept chart's keep-up, by Aurral id.
    var keptUpAt: [String: Date] = [:]
}

/// Who keeps a live chart following its chart.
enum LiveChartKeeper: Sendable, Equatable { case server, client }

/// One live chart, as the screens show it.
struct LiveChart: Identifiable, Equatable, Sendable {
    var id: String { playlistId }
    var chart: TrendingChart
    var playlistId: String
    var name: String
    var keeper: LiveChartKeeper
    var updatedAt: Date?
    var stateLine: String
    var lastChange: String?
    var busy: Bool
    var failure: String?
}

enum LiveChartMade: Equatable, Sendable {
    case adding(playlistId: String)
    case created(playlistId: String)
    case migrating
    case followed(playlistId: String)
    case alreadyLive(playlistId: String)
}

enum LiveChartUpdate: Equatable, Sendable {
    case updated
    case upToDate
    case bigChange(leaving: Int, of: Int)
    case couldnt
}

enum LiveChartCopy {
    static let makeLive = "Make a live playlist"
    static let live = "Live"
    static let liveSymbol = "dot.radiowaves.left.and.right"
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

    static func lastChange(_ date: Date?, now: Date, calendar: Calendar) -> String? { nil }
}

extension AppModel {
    var liveCharts: [LiveChart] { [] }
    func liveChart(for chart: TrendingChart) -> LiveChart? { nil }
    var canMakeLiveCharts: Bool { false }
    func canMakeLive(_ chart: TrendingChart) -> Bool { false }
    func makeLive(_ page: ChartPage) async throws -> LiveChartMade { throw AurralError.notPermitted }
    func updateLiveChart(_ live: LiveChart, confirmed: Bool = false) async throws -> LiveChartUpdate {
        throw AurralError.notPermitted
    }
    func keepLiveChartsUp(_ status: AurralStatus) async -> [String] { [] }
    @discardableResult
    func afterLiveChartStatusRead(_ status: AurralStatus) -> Task<Void, Never>? { nil }
    var liveChartsWork: Task<Void, Never>? { nil }
}
