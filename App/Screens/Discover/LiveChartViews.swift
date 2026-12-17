import AurralKit
import DesignSystem
import MagpieCore
import SwiftUI

/// Round 40 A3 (owner, 2026-12-15: "ensure that it is kept up to date with whatever trending shows"; D595–D599): the
/// screens for live charts. The model is A2's (`AppModel+LiveCharts.swift`); the words are plan §4's (`LiveChartCopy`,
/// `LiveChartWords`). Nothing here sends by itself: every write is a tap (Make a live playlist, Update now, Delete) or
/// the migration sheet's "Make them live". Each state is text beside a symbol; targets are 44 pt; VoiceOver hears
/// ", live chart" after a name and reaches Open, Update now and Delete from the actions rotor.

/// "Live" with its symbol, never colour alone (VoiceOver: "Live chart").
struct LiveChartBadge: View {
    private let themed = Themed()

    var body: some View {
        Label(LiveChartWords.badge.text, systemImage: LiveChartWords.badge.symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(themed.palette.accentInkColor)
            .accessibilityLabel(LiveChartWords.badge.spoken)
            .accessibilityIdentifier("live-chart-badge")
    }
}

/// What a Discover row says under its name for a live chart: the badge and "Changed today" (D596).
struct LiveChartRowLine: View {
    let live: LiveChart
    private let themed = Themed()

    var body: some View {
        HStack(spacing: Tokens.Spacing.s) {
            LiveChartBadge()
            if let changed = LiveChartWords.rowSubtitle(live) {
                Text(changed).font(.footnote).foregroundStyle(themed.palette.ink2Color)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Update now and Delete (the taps, shared by the card and the row)

/// One live chart's Update now and Delete: what is under way, what to say, and the two questions (a big change; the
/// delete's confirmation). A double tap is ignored while one is going.
@MainActor @Observable final class LiveChartActions {
    var updating = false
    var note: (text: String, symbol: String)?
    var bigChange: (leaving: Int, of: Int)?
    var deleting: AurralItemToDelete?
    var deleteWorking = false

    func update(_ live: LiveChart, model: AppModel, confirmed: Bool = false) async {
        guard !updating, !deleteWorking else { return }   // M2: not during a delete
        updating = true
        note = nil
        defer { updating = false }
        do {
            switch try await model.updateLiveChart(live, confirmed: confirmed) {
            case .updated: note = (LiveChartWords.updated, LiveChartWords.doneSymbol)
            case .upToDate: note = (LiveChartWords.upToDate, LiveChartWords.doneSymbol)
            case .bigChange(let leaving, let of): bigChange = (leaving, of)   // asks first: never a silent refusal
            case .couldnt: note = (LiveChartWords.failed, LiveChartWords.failedSymbol)
            }
        } catch let big as LiveChartBigChange {
            bigChange = (big.leaving, big.of)
        } catch {
            note = LiveChartWords.updateMessage(for: error)
        }
    }

    func delete(_ live: LiveChart, confirmed: AurralItemToDelete, model: AppModel) async {
        guard !deleteWorking, !updating else { return }   // M2: not during an update
        deleteWorking = true
        note = nil
        defer { deleteWorking = false }
        do {
            if try await model.deleteLiveChart(live, confirmed: confirmed) == .unheard {
                note = (LiveChartWords.unheard, "questionmark.circle")
            }
        } catch {
            note = (LiveChartWords.deleteMessage(for: error), LiveChartWords.failedSymbol)
        }
    }
}

/// The big change's "Update now?" and Delete's confirmation, for one live chart.
private struct LiveChartDialogs: ViewModifier {
    @Environment(AppModel.self) private var model
    let live: LiveChart
    let actions: LiveChartActions

    func body(content: Content) -> some View {
        content
            .alert(LiveChartWords.bigChangeTitle, isPresented: Binding(get: { actions.bigChange != nil },
                                                                        set: { if !$0 { actions.bigChange = nil } }),
                   presenting: actions.bigChange.map { LiveChartWords.bigChangeMessage(leaving: $0.leaving, of: $0.of) }) { _ in
                Button(LiveChartWords.updateNow) {
                    actions.bigChange = nil
                    Task { await actions.update(live, model: model, confirmed: true) }
                }
                .accessibilityIdentifier("live-chart-update-confirm")
                Button(LiveChartWords.cancel, role: .cancel) { actions.bigChange = nil }
            } message: { Text($0) }
            .confirmationDialog(AurralDeleteCopy.title(live.name),
                                isPresented: Binding(get: { actions.deleting != nil }, set: { if !$0 { actions.deleting = nil } }),
                                titleVisibility: .visible, presenting: actions.deleting) { item in
                Button(AurralDeleteCopy.confirm, role: .destructive) {
                    Task { await actions.delete(live, confirmed: item, model: model) }
                }
                .disabled(actions.deleteWorking)
                .accessibilityIdentifier("live-chart-delete-confirm")
                Button(AurralDeleteCopy.keep, role: .cancel) {}
            } message: { item in
                Text(LiveChartWords.deleteConfirmation(item))
            }
    }
}

extension View {
    fileprivate func liveChartDialogs(_ live: LiveChart, _ actions: LiveChartActions) -> some View {
        modifier(LiveChartDialogs(live: live, actions: actions))
    }
}

// MARK: - A chart with a live playlist (Trending's chart control)

/// The chart's live playlist on Trending: Live, how it follows the chart, "Changed …", then Open, Update now and
/// Delete. Update now and Delete are hidden without the playlist permission or offline (read only, no dead button).
struct LiveChartCard: View {
    @Environment(AppModel.self) private var model
    let live: LiveChart
    /// A client-kept chart's own set-up state (Setting up…, Downloading 3/10), when it has one.
    var status: (text: String, symbol: String)?
    @State private var actions = LiveChartActions()
    private let themed = Themed()

    var body: some View {
        let removing = model.liveChartIsRemoving(live)
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            LiveChartBadge()
            Text(live.stateLine).font(.footnote).foregroundStyle(themed.palette.ink2Color)
                .accessibilityIdentifier("live-chart-state")
            if let changed = live.lastChange {
                Text(changed).font(.footnote).foregroundStyle(themed.palette.ink2Color)
                    .accessibilityIdentifier("live-chart-changed")
            }
            if let note = actions.note {   // outside the branch: a lost delete's note stays with the chart being removed
                Label(note.text, systemImage: note.symbol).font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("live-chart-note")
            }
            if removing {
                Label(LiveChartWords.removing, systemImage: "trash").font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("live-chart-removing")
            } else {
                if let status {
                    Label(status.text, systemImage: status.symbol).font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("chart-flow-state")
                }
                if let failure = live.failure {
                    Label(failure, systemImage: LiveChartWords.failedSymbol).font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("live-chart-failure")
                }
                if model.liveChartPlaylistId(live) == nil {   // M1: why there is no Open yet
                    Label(LiveChartWords.notReady, systemImage: LiveChartWords.busySymbol).font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("live-chart-not-ready")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Tokens.Spacing.s) { buttons }
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s) { buttons }
                }
            }
        }
        .liveChartDialogs(live, actions)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-chart-card")
    }

    @ViewBuilder private var buttons: some View {
        if let id = model.liveChartPlaylistId(live) {
            NavigationLink(value: Route.playlist(id: id)) {
                Label(LiveChartWords.open, systemImage: "arrow.up.right").frame(minHeight: Tokens.minHitSize)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("\(LiveChartWords.open) \(live.name)")
            .accessibilityIdentifier("live-chart-open")
        }
        if model.liveChartsMayWrite {
            Button {
                Task { await actions.update(live, model: model) }
            } label: {
                Label(actions.updating ? LiveChartWords.updating : LiveChartWords.updateNow,
                      systemImage: "arrow.triangle.2.circlepath").frame(minHeight: Tokens.minHitSize)
            }
            .buttonStyle(.bordered)
            .disabled(actions.updating || live.busy || actions.deleteWorking)   // M2
            .accessibilityLabel("\(LiveChartWords.updateNow): \(live.name)")
            .accessibilityIdentifier("live-chart-update")
            if let item = model.liveChartToDelete(live) {
                Button {
                    actions.deleting = item
                } label: {
                    Label(AurralDeleteCopy.confirm, systemImage: "trash").frame(minHeight: Tokens.minHitSize)
                }
                .buttonStyle(.bordered)
                .disabled(actions.deleteWorking || actions.updating || live.busy)   // M2
                .accessibilityLabel("\(AurralDeleteCopy.confirm) \(live.name)")
                .accessibilityIdentifier("live-chart-delete")
            }
        }
    }
}

// MARK: - Make a live playlist (a chart with none)

/// Make a live playlist on the chart on screen: a sheet first (what a live playlist does), then the tap. Between the tap
/// and something being sent the button has its own busy state ("Making it live…"), so a double tap is ignored; a
/// failure or a busy server says so in plain words and keeps a Try again.
struct LiveChartMakeControl: View {
    @Environment(AppModel.self) private var model
    let page: ChartPage
    @State private var asking = false
    @State private var explaining = false
    @State private var busy = false
    @State private var note: (text: String, symbol: String)?
    private let themed = Themed()

    var body: some View {
        let control = model.liveChartControl(for: page.chart)
        if busy || control != .hidden || note != nil {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                if busy || control == .making {
                    Label(LiveChartCopy.making, systemImage: LiveChartWords.makingSymbol)
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("live-chart-making")
                } else {
                    if let note {
                        Label(note.text, systemImage: note.symbol).font(.footnote.weight(.semibold))
                            .accessibilityIdentifier("live-chart-make-note")
                    } else if control == .failed {
                        Label(LiveChartCopy.makeFailed, systemImage: LiveChartWords.failedSymbol)
                            .font(.footnote.weight(.semibold))
                            .accessibilityIdentifier("live-chart-make-note")
                    }
                    Button {
                        if note != nil || control == .failed { Task { await make() } }
                        else if model.aurralHasDownloader == false { explaining = true }   // D94 / A4's words, as Create flow… had
                        else { asking = true }
                    } label: {
                        Label(note != nil || control == .failed ? LiveChartWords.tryAgain : LiveChartCopy.makeLive,
                              systemImage: "plus.circle").frame(minHeight: Tokens.minHitSize)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("live-chart-make")
                }
            }
            .alert(DiscoverPagesCopy.noDownloaderTitle, isPresented: $explaining) {
                Button(LiveChartCopy.makeLive) { asking = true }
                Button(LiveChartWords.cancel, role: .cancel) {}
            } message: {
                Text(DiscoverPagesCopy.noDownloader)
            }
            .sheet(isPresented: $asking) {
                LiveChartMakeSheet(chartName: model.chartTitle(page.chart), keepsSongs: model.aurralPlaylistDeleteKeepsSongs) {
                    Task { await make() }
                }
            }
        }
    }

    private func make() async {
        guard !busy else { return }
        busy = true
        note = nil
        defer { busy = false }
        do { _ = try await model.makeLive(page) } catch { note = LiveChartWords.makeMessage(for: error) }
    }
}

/// What a live playlist does, before it is made (plan §4's words), with Make a live playlist and Cancel.
struct LiveChartMakeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let chartName: String
    let keepsSongs: Bool
    let make: () -> Void
    private let themed = Themed()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    Label(chartName, systemImage: LiveChartCopy.liveSymbol).font(.headline)
                    Text(LiveChartWords.makeNote(keepsSongs: keepsSongs))
                        .accessibilityIdentifier("live-chart-make-note-sheet")
                    Text(LiveChartCopy.handEdits).foregroundStyle(themed.palette.ink2Color)
                    Button {
                        dismiss()
                        make()
                    } label: {
                        Text(LiveChartCopy.makeLive).frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("live-chart-make-confirm")
                }
                .padding(Tokens.Spacing.margin)
            }
            .navigationTitle(LiveChartCopy.makeLive)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LiveChartWords.cancel) { dismiss() }.accessibilityIdentifier("live-chart-make-cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Your live charts (the top of Trending)

/// "Your live charts": one row per live chart; a row opens its playlist. Nothing when there are none.
struct LiveChartsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let charts = model.shownLiveCharts
        if !charts.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                PageSectionTitle(title: LiveChartCopy.yourLiveCharts)
                    .accessibilityIdentifier("live-charts-title")
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(charts) { LiveChartRow(live: $0) }
                }
                .padding(.horizontal, Tokens.Spacing.margin)
            }
            // (No identifier on this container: it would replace its children's, the title's and every row's.)
            // Fix round 1 (I2, D635): the one follow-up for every chart being removed (D212's, as a page's ⋯ does):
            // Aurral's status every 5 s until it has settled them.
            .task(id: charts.filter { model.liveChartIsRemoving($0) }.map(\.playlistId)) {
                while !Task.isCancelled, charts.contains(where: { model.liveChartIsRemoving($0) }) {
                    await model.checkLiveChartRemovals()
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
        }
    }
}

private struct LiveChartRow: View {
    @Environment(AppModel.self) private var model
    let live: LiveChart
    @State private var actions = LiveChartActions()
    private let themed = Themed()

    var body: some View {
        let id = model.liveChartPlaylistId(live)
        let removing = model.liveChartIsRemoving(live)
        let deletable = removing ? nil : model.liveChartToDelete(live)
        let canUpdate = model.liveChartsMayWrite && !removing
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            Group {
                if let id, !removing {
                    NavigationLink(value: Route.playlist(id: id)) { rowContent(removing: removing, opens: true) }
                        .buttonStyle(.plain)
                } else {
                    rowContent(removing: removing, opens: false)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(LiveChartWords.spokenName(live.name))
            .accessibilityValue([live.stateLine, live.lastChange, live.failure].compactMap { $0 }.joined(separator: ". "))
            .accessibilityAddTraits(id != nil && !removing ? .isButton : [])
            .accessibilityAction(named: LiveChartWords.updateNow) {
                if canUpdate { Task { await actions.update(live, model: model) } }
            }
            .accessibilityAction(named: AurralDeleteCopy.confirm) {
                if let deletable { actions.deleting = deletable }
            }
            .contextMenu {
                if canUpdate {
                    Button(LiveChartWords.updateNow, systemImage: "arrow.triangle.2.circlepath") {
                        Task { await actions.update(live, model: model) }
                    }
                    .disabled(actions.updating || live.busy || actions.deleteWorking)
                }
                if let deletable {
                    Button(AurralDeleteCopy.confirm, systemImage: "trash", role: .destructive) { actions.deleting = deletable }
                        .disabled(actions.deleteWorking || actions.updating || live.busy)
                }
            }
            if let note = actions.note {
                Label(note.text, systemImage: note.symbol).font(.footnote).foregroundStyle(themed.palette.ink2Color)
            }
        }
        .liveChartDialogs(live, actions)
        .accessibilityIdentifier("live-chart-row-\(live.chart.key)")
    }

    private func rowContent(removing: Bool, opens: Bool) -> some View {
        HStack(spacing: Tokens.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(live.name).font(.body.weight(.semibold))
                HStack(spacing: Tokens.Spacing.s) {
                    LiveChartBadge()
                    if let changed = live.lastChange {
                        Text(changed).font(.footnote).foregroundStyle(themed.palette.ink2Color)
                    }
                }
                if removing {
                    Label(LiveChartWords.removing, systemImage: "trash").font(.footnote).foregroundStyle(themed.palette.ink2Color)
                } else if !opens {
                    Label(LiveChartWords.notReady, systemImage: LiveChartWords.busySymbol)
                        .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                } else {
                    Text(live.stateLine).font(.footnote).foregroundStyle(themed.palette.ink2Color)
                }
            }
            Spacer(minLength: 0)
            if opens { Image(systemName: "chevron.right").font(.footnote).foregroundStyle(themed.palette.ink2Color).accessibilityHidden(true) }
        }
        .frame(minHeight: Tokens.minHitSize)
        .contentShape(Rectangle())
    }
}

// MARK: - "Keep your chart playlists up to date?" (asked once on each device)

extension View {
    /// The migration sheet, on the first Trending or Discover visit that finds old chart playlists (D593). It shows on
    /// the screen in front only, and an answer is needed: swiping it away asks nothing and saves nothing.
    func liveChartMigrationSheet() -> some View { modifier(LiveChartMigrationHost()) }
}

private struct LiveChartMigrationHost: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var inFront = false
    /// Fix round 2 (D637): the owner's answer is in UserDefaults, which Observation can't see, so nothing re-drew the
    /// screen after "Not now" and the sheet stayed. The sheet says when it is answered, and this screen closes it.
    @State private var answered = false

    func body(content: Content) -> some View {
        content
            .onAppear { inFront = true }
            .onDisappear { inFront = false }
            .sheet(isPresented: Binding(get: { inFront && !answered && model.liveChartMigrationOffer != nil }, set: { _ in })) {
                if let offer = model.liveChartMigrationOffer { LiveChartMigrationSheet(offer: offer) { answered = true } }
            }
    }
}

struct LiveChartMigrationSheet: View {
    @Environment(AppModel.self) private var model
    let offer: LiveChartMigrationOffer
    /// Called once the question is answered and saved ("Not now", or "Make them live" saved), so its screen closes it.
    var answered: () -> Void = {}
    @State private var working = false
    @State private var failed = false
    private let themed = Themed()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    Text(LiveChartCopy.migrationTitle).magpieDisplay(.title2)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("live-migration-title")
                    Text(LiveChartCopy.migrationBody)
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                        ForEach(offer.items, id: \.playlistId) { item in
                            Label(item.name, systemImage: "music.note.list")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if failed {
                        Label(LiveChartWords.migrationFailed, systemImage: LiveChartWords.failedSymbol)
                            .font(.footnote.weight(.semibold))
                            .accessibilityIdentifier("live-migration-failed")
                    }
                    if working {
                        Label(LiveChartCopy.making, systemImage: LiveChartWords.makingSymbol).font(.footnote.weight(.semibold))
                    }
                    Button {
                        Task { await accept() }
                    } label: {
                        Text(LiveChartCopy.makeThemLive).frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(working)
                    .accessibilityIdentifier("live-migration-accept")
                    Button {
                        model.declineLiveChartMigration()
                        answered()
                    } label: {
                        Text(LiveChartCopy.notNow).frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
                    }
                    .buttonStyle(.bordered)
                    .disabled(working)
                    .accessibilityIdentifier("live-migration-not-now")
                }
                .padding(Tokens.Spacing.margin)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .presentationDetents([.large])
    }

    /// "Make them live": a double tap is ignored; if the answer couldn't be saved the question stays, and it says so.
    private func accept() async {
        guard !working else { return }
        working = true
        failed = false
        await model.acceptLiveChartMigration()
        working = false
        failed = model.liveChartMigrationOffer != nil
        if !failed { answered() }
    }
}
