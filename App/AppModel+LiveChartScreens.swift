import AurralKit
import Foundation
import MagpieCore

/// Round 40 A3 (owner, 2026-12-15; D595–D599): what Trending, Discover and the make and migration sheets show of live
/// charts (A2's model, D588–D594). Reads only: every send is A2's, on the owner's tap.
extension AppModel {
    /// What Trending's chart shows where Create flow… used to be (D595).
    enum LiveChartControl: Equatable, Sendable {
        /// Nothing to offer: it has a live playlist (the card shows), or none can be made now (offline, no playlist
        /// permission, no chart on this Aurral): no dead button.
        case hidden
        /// Make a live playlist.
        case make
        /// "Making it live…": a tap is asking, or something went and no status lists it yet (never a second tap).
        case making
        /// The last try failed; Make a live playlist is still there to try again.
        case failed
    }

    func liveChartControl(for chart: TrendingChart) -> LiveChartControl {
        if shownLiveChart(for: chart) != nil { return .hidden }
        if aurralFeeds.liveActivity.asking.contains(chart.key) || liveChartProgress(for: chart) == .making { return .making }
        // M5: not while the chart's flow is still being made on the server (it isn't listed or confirmed yet).
        if let flow = chartFlow(for: chart), !flow.confirmed { return .hidden }
        guard canMakeLive(chart) else { return .hidden }
        return liveChartProgress(for: chart) == .failed ? .failed : .make
    }

    /// Fix round 2 (D637): a UI test's full reset (`-MagpieResetState` with `-MagpieUITesting`) forgets what live charts
    /// keep on the device over a sign-out (D593's answer, the charts made live here), so each UI test starts with the
    /// migration sheet unanswered. The app itself never calls this.
    nonisolated static func forgetLiveChartMemory(_ defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(liveChartConsentKeyPrefix) || key.hasPrefix(liveChartsMadeHereKeyPrefix)
            || key.hasPrefix(aurralPlaylistPlacementKeyPrefix) {   // where Aurral playlists show: a test's choice isn't the next one's
            defaults.removeObject(forKey: key)
        }
    }

    /// The user's live charts in "Your live charts" order. Fix round 1 (I2, D635): one being deleted stays here, saying
    /// "Removing it…", until Aurral's status settles it (the words, the follow-up and a lost answer's note live on it).
    var shownLiveCharts: [LiveChart] { liveCharts }

    func shownLiveChart(for chart: TrendingChart) -> LiveChart? { shownLiveCharts.first { $0.chart == chart } }

    /// A live chart being deleted (queued, not yet gone): its card says so and offers nothing.
    func liveChartIsRemoving(_ live: LiveChart) -> Bool { discover.removing[live.playlistId] != nil }

    /// Fix round 1 (I2, D635): one follow-up for every live chart being deleted: Aurral's status is read, a chart it no
    /// longer lists is gone (D212's rule), and one it still lists after the time D212 allows is back, to Delete again.
    /// Trending's one "Your live charts" section runs this every 5 s while any is being removed.
    func checkLiveChartRemovals() async {
        for live in liveCharts where discover.removing[live.playlistId] != nil {
            _ = await checkAurralRemoval(itemId: live.playlistId)
        }
    }

    /// The Navidrome playlist a live chart opens (Aurral publishes it there); nil until it is there (Open is hidden:
    /// no dead button).
    func liveChartPlaylistId(_ live: LiveChart) -> String? {
        discover.playlists.first { $0.flow.id == live.playlistId }?.playlist.id
    }

    /// D317/D318 for a chart Aurral keeps: its confirmed playlist, as `chartFlowPlaylist` finds a chart flow's.
    func liveChartRowsPlaylist(for chart: TrendingChart) -> (flow: ChartFlow, playlistId: String)? {
        guard aurralSetUp, let live = shownLiveChart(for: chart), live.keeper == .server,
              let playlistId = liveChartPlaylistId(live) else { return nil }
        let stamp = live.updatedAt ?? .distantPast   // M4: the same value on every call (it is Aurral's own, not now)
        return (ChartFlow(chartKey: chart.key, playlistId: live.playlistId, name: live.name, count: ChartFlowPlan.maxSongs,
                          createdAt: stamp, refreshedAt: stamp, confirmed: true), playlistId)
    }
}

/// Round 40 A3 (D596): the screens' own words, beside A2's `LiveChartCopy` (plan §4, verbatim). No service names; every
/// state is text beside a symbol. Messages for what can go wrong: plain, and each leaves a way to try again.
enum LiveChartWords {
    static let open = "Open"
    static let updateNow = "Update now"
    static let tryAgain = "Try again"
    static let cancel = "Cancel"
    static let updating = "Updating\u{2026}"
    static let updated = "Updated."
    static let upToDate = "It already holds the chart."
    static let removing = "Removing it\u{2026}"
    static let notReady = "Setting up. Check back soon."
    static let bigChangeTitle = "Update now?"
    static func bigChangeMessage(leaving: Int, of: Int) -> String {
        "\(leaving) of its \(of) songs have left the chart and will leave this playlist."
    }
    static let busy = DiscoverCopy.runActive
    static let failed = "That didn\u{2019}t go through. Try again in a moment."
    static let notPermitted = "Your account can\u{2019}t change playlists."
    static let gone = "It\u{2019}s no longer in your library."
    static let offline = "You\u{2019}re offline. Try again when you\u{2019}re back."
    static let migrationFailed = "Couldn\u{2019}t make them live just now. Try again in a moment."
    static let unheard = "Magpie couldn\u{2019}t hear back. It will check whether it\u{2019}s gone."
    static let deleteChanged = "This page changed before it was deleted. Nothing was deleted."
    static let deleteFailed = "Couldn\u{2019}t delete it just now. Nothing was changed. Try again in a moment."
    static let busySymbol = "clock"
    static let failedSymbol = "exclamationmark.triangle"
    static let doneSymbol = "checkmark.circle"
    static let makingSymbol = "arrow.triangle.2.circlepath"

    /// The make sheet's first line: what happens to songs that leave the chart (D134's words where the server deletes
    /// their files), then `LiveChartCopy.handEdits`.
    static func makeNote(keepsSongs: Bool) -> String {
        keepsSongs ? LiveChartCopy.makeSheet
            : "A live playlist follows this chart. Songs that leave the chart are deleted unless another of your playlists uses them."
    }

    /// The badge: text and a symbol, never colour alone; VoiceOver hears "live chart".
    static let badge = (text: LiveChartCopy.live, symbol: LiveChartCopy.liveSymbol, spoken: "Live chart")

    /// A row's or page's VoiceOver name: "Top Australia, live chart".
    static func spokenName(_ name: String) -> String { name + LiveChartCopy.liveAccessibility }

    /// A Discover row's subtitle beside the Live badge: "Changed today", or nothing when Aurral didn't say.
    static func rowSubtitle(_ live: LiveChart) -> String? { live.lastChange }

    /// Make a live playlist went wrong: busy is not a failure (m1), anything else is the plan's words.
    static func makeMessage(for error: Error) -> (text: String, symbol: String) {
        switch error as? AurralError {
        case .runActive?: (busy, busySymbol)
        case .notPermitted?: (notPermitted, failedSymbol)
        default: AppModel.isConnectionError(error) ? (offline, failedSymbol) : (LiveChartCopy.makeFailed, failedSymbol)
        }
    }

    /// Update now went wrong.
    static func updateMessage(for error: Error) -> (text: String, symbol: String) {
        switch error as? AurralError {
        case .runActive?: (busy, busySymbol)
        case .notPermitted?: (notPermitted, failedSymbol)
        case .notFound?: (gone, failedSymbol)
        default: AppModel.isConnectionError(error) ? (offline, failedSymbol) : (failed, failedSymbol)
        }
    }

    /// Delete went wrong (nothing was deleted).
    static func deleteMessage(for error: Error) -> String {
        if (error as? AurralDeleteRefusal) == .changed { return deleteChanged }
        return AppModel.isConnectionError(error) ? offline : deleteFailed
    }

    /// The delete confirmation's message: Aurral 3 keeps the songs (D358); 2.13 deletes the files nothing else uses.
    static func deleteConfirmation(_ item: AurralItemToDelete) -> String {
        item.songsStayInLibrary ? AurralDeleteCopy.songsStay
            : "The playlist goes, and its songs go from your library unless another playlist uses them. This can\u{2019}t be undone."
    }

    /// Every string the live chart screens can show (for the words tests: no service names).
    static var everyWord: [String] {
        [open, updateNow, AurralDeleteCopy.confirm, tryAgain, cancel, updating, updated, upToDate, removing, notReady, bigChangeTitle,
         bigChangeMessage(leaving: 3, of: 5), busy, failed, notPermitted, gone, offline, migrationFailed, unheard,
         deleteChanged, deleteFailed, badge.text, badge.spoken, spokenName("Top Australia"),
         makeNote(keepsSongs: true), makeNote(keepsSongs: false), deleteConfirmation(AurralItemToDelete(id: "x", name: "x", kind: .playlist, songsStayInLibrary: true)),
         deleteConfirmation(AurralItemToDelete(id: "x", name: "x", kind: .playlist, songsStayInLibrary: false)),
         LiveChartCopy.makeLive, LiveChartCopy.live, LiveChartCopy.liveAccessibility, LiveChartCopy.serverKept,
         LiveChartCopy.clientKept, LiveChartCopy.makeSheet, LiveChartCopy.handEdits, LiveChartCopy.migrationTitle,
         LiveChartCopy.migrationBody, LiveChartCopy.makeThemLive, LiveChartCopy.notNow, LiveChartCopy.making,
         LiveChartCopy.makeFailed, LiveChartCopy.keepUpFailed, LiveChartCopy.yourLiveCharts]
    }
}
