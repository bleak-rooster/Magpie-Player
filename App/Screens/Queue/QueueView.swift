import DesignSystem
import MagpieCore
import Playback
import SwiftUI

/// Round 28 O3 fix round 1 (review M3): a hosted test's ear on the queue's rows: each row reports its song and whether it
/// showed "Not on this phone". Nil (nothing reported) in the app.
struct QueueRowProbe {
    let report: (String, Bool) -> Void
    init(_ report: @escaping (String, Bool) -> Void) { self.report = report }
}

extension EnvironmentValues {
    @Entry var queueRowProbe: QueueRowProbe? = nil
    @Entry var queueEditProbe: QueueEditProbe? = nil
}

/// Round 30 A fix round 1 (review I1, D400): a hosted test's ear on each queue row's edit state: the entry, its section
/// ("upNext" or "rest") and the `editMode` the row itself sees. Nil (nothing reported) in the app.
#if DEBUG
extension Notification.Name {
    /// Round 30 A fix round 1 (I1): hosted tests press the queue's Edit / Done with this (the app never posts it; Debug
    /// builds only, re-review m2).
    static let queueToggleEditForTests = Notification.Name("magpie.queue.toggleEditForTests")
}
#endif

struct QueueEditProbe {
    let report: (UUID, String, EditMode) -> Void
    init(_ report: @escaping (UUID, String, EditMode) -> Void) { self.report = report }
}

/// Reads the edit state where it is placed (a row's background) and reports it; draws nothing.
private struct QueueEditReader: View {
    let entryId: UUID
    let section: String
    let probe: QueueEditProbe
    @Environment(\.editMode) private var editMode

    var body: some View {
        let mode = editMode?.wrappedValue ?? .inactive
        probe.report(entryId, section, mode)
        return Color.clear.accessibilityHidden(true)
    }
}

/// The queue: what's playing, Shuffle and Repeat, Up Next (plays before the rest), then the rest
/// of what's queued. Edit turns on drag handles; swipe a row to remove it; Clear drops everything
/// after the current song.
struct QueueView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.queueRowProbe) private var queueRowProbe
    @Environment(\.queueEditProbe) private var queueEditProbe
    @State private var confirmClear = false
    /// Round 30 A (owner item 12, 2026-11-30; D400): the queue's own Edit state. The toolbar's `EditButton` and the list
    /// in this sheet could disagree (the delete controls came and went while editing, and Up Next kept its minus after
    /// Done); one state drives both now.
    @State private var editMode: EditMode = .inactive
    /// Round 30 A fix round 1 (review I1): whether Up Next's placeholder showed when Edit began. While editing it stays
    /// as it was (no row is inserted or removed under the edit controls); Done lets it follow the queue again.
    @State private var placeholderWhileEditing: Bool?
    private let themed = Themed()

    var body: some View {
        let player = model.player
        let queue = player.queue
        let rest = Array(queue.upcoming.dropFirst(queue.upNext.count))
        // The rows as drawn: swipes and drags act on these entries, looked up in the live queue (QueueRowEdits).
        let upNextRows = queue.upNext.map(\.id), restRows = rest.map(\.id)
        let offline = model.isOffline   // Round 30 A (D400): read once, not by every row
        NavigationStack {
            List {
                if let current = queue.current?.song {
                    Section {
                        Artwork(current.coverArtId, side: 48) { SongRow(song: current, state: .library, artwork: $0) }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .moveDisabled(true)
                            .deleteDisabled(true)
                    } header: { header("Now playing") }
                    Section { modes(player) }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section {
                    if placeholderWhileEditing ?? queue.upNext.isEmpty {
                        Text("Songs you add with Play Next land here, ahead of the rest.")
                            .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                            .listRowBackground(Color.clear)
                            .moveDisabled(true)
                            .deleteDisabled(true)
                    }
                    ForEach(queue.upNext) { row($0, offline: offline).background(editReader($0, "upNext")) }
                        .onMove { QueueRowEdits.move($0, to: $1, in: upNextRows, player: player) }
                        .onDelete { QueueRowEdits.remove($0, of: upNextRows, player: player) }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        header("Up Next")
                        Text("Plays before the rest of the queue").font(.footnote)
                            .foregroundStyle(themed.palette.ink2Color).textCase(nil)
                    }
                }
                .environment(\.editMode, $editMode)   // R30 A fix round 1 (I1): rows moving in take the current state
                if !rest.isEmpty {
                    Section {
                        ForEach(rest) { row($0, offline: offline).background(editReader($0, "rest")) }
                            .onMove { QueueRowEdits.move($0, to: $1, in: restRows, player: player) }
                            .onDelete { QueueRowEdits.remove($0, of: restRows, player: player) }
                    } header: { header("Playing next") }
                    .environment(\.editMode, $editMode)
                }
                if let line = model.keepPlaying.line { keepPlayingLine(line) }   // Round 41 A4 (D620)
                if queue.current == nil {
                    ContentUnavailableView("Nothing in the queue", systemImage: "list.bullet")
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .listRowSeparatorTint(themed.palette.sepColor)
            .environment(\.editMode, $editMode)
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { confirmClear = true }
                        .disabled(queue.upcomingCount == 0)
                        .accessibilityIdentifier("queue-clear")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Round 30 A (D400): Edit / Done, as `EditButton` titles them, on the queue's own state.
                    // Done is the tick the system's Edit button showed; VoiceOver reads "Edit" / "Done".
                    Button { toggleEdit(upNextEmpty: queue.upNext.isEmpty) } label: {
                        if editMode.isEditing {
                            Label("Done", systemImage: "checkmark").labelStyle(.iconOnly)
                        } else {
                            Text("Edit")
                        }
                    }
                    .accessibilityIdentifier("queue-edit")
                }
            }
            .confirmationDialog("Clear everything after this song?", isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("Clear", role: .destructive) { player.clearUpcoming() }
            } message: {
                Text("The song that's playing keeps playing.")
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .queueToggleEditForTests)) { _ in
                toggleEdit(upNextEmpty: queue.upNext.isEmpty)   // fix round 1 (I1): hosted tests' Edit / Done
            }
            #endif
            .magpieScreen()
        }
        .presentationDetents([.medium, .large])
    }

    /// Round 30 A (D400), fix round 1 (I1): Edit holds the section layout (Up Next's placeholder) as it is; Done lets
    /// it follow the queue again.
    private func toggleEdit(upNextEmpty: Bool) {
        withAnimation {
            if editMode.isEditing {
                editMode = .inactive
                placeholderWhileEditing = nil
            } else {
                placeholderWhileEditing = upNextEmpty
                editMode = .active
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).magpieDisplay(.title3).foregroundStyle(themed.palette.inkColor)
            .textCase(nil).accessibilityAddTraits(.isHeader)
    }

    /// Round 28 O3 (owner, 2026-11-15; D342): offline, an entry not on the phone is dimmed with "Not on this phone"
    /// under it (text plus symbol, D3), and VoiceOver says it's skipped; `SongRow` itself is unchanged (a wrapper). Back
    /// online the label goes. No animation either way. Round 30 A (D400): only that change is drawn without animation
    /// (the row's own edit controls keep theirs), and `offline` is read once by the list.
    private func row(_ entry: QueueEntry, offline: Bool) -> some View {
        let skipped = Self.skippedOffline(entry.song.id, offline: offline,
                                          onPhone: { model.downloads?.localFiles[$0] != nil })
        queueRowProbe?.report(entry.song.id, skipped)   // fix round 1 (review M3): what each row showed, for tests
        return Group {
            if skipped {
                VStack(alignment: .leading, spacing: 0) {
                    Artwork(entry.song.coverArtId, side: 48) { SongRow(song: entry.song, state: .library, artwork: $0) }
                        .opacity(0.45)
                    Label(OfflinePageCopy.notOnThisPhone, systemImage: OfflinePageCopy.notOnThisPhoneSymbol)
                        .font(.caption)
                        .foregroundStyle(themed.palette.ink2Color)
                        .padding(.leading, 76)
                        .padding(.bottom, Tokens.Spacing.xs)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(OfflinePageCopy.notOnThisPhoneValue)
                .accessibilityIdentifier("queue-not-on-phone")
            } else {
                Artwork(entry.song.coverArtId, side: 48) { SongRow(song: entry.song, state: .library, artwork: $0) }
            }
        }
        .animation(nil, value: skipped)
        .environment(\.editMode, $editMode)   // R30 A fix round 1 (I1): a row promoted or moved mid-edit
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .accessibilityAction(named: "Remove") { QueueRowEdits.remove(entry.id, player: model.player) }
    }

    /// Round 41 A4 (plan decision 24; D620): the queue's one line about keep playing, text plus symbol, after the last song.
    private func keepPlayingLine(_ line: KeepPlaying.Line) -> some View {
        Section {
            Group {
                switch line {
                case .coming: Label(KeepPlayingCopy.coming, systemImage: KeepPlayingCopy.comingSymbol)
                case .noneFound: Label(KeepPlayingCopy.noneFound, systemImage: KeepPlayingCopy.noneFoundSymbol)
                }
            }
            .font(.footnote)
            .foregroundStyle(themed.palette.ink2Color)
            .accessibilityIdentifier("queue-keep-playing")
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .moveDisabled(true)
        .deleteDisabled(true)
    }

    private func modes(_ player: Player) -> some View {
        HStack(spacing: Tokens.Spacing.m) {
            Button { player.setShuffled(!player.isShuffled) } label: {
                modeLabel("Shuffle", symbol: "shuffle", on: player.isShuffled)
            }
            .accessibilityValue(player.isShuffled ? "On" : "Off")
            .accessibilityAddTraits(player.isShuffled ? .isSelected : [])
            .accessibilityIdentifier("queue-shuffle")
            Button { player.repeatMode = player.repeatMode.next } label: {
                modeLabel(player.repeatMode == .one ? "Repeat one" : "Repeat",
                          symbol: player.repeatMode == .one ? "repeat.1" : "repeat", on: player.repeatMode != .off)
            }
            .accessibilityValue(Self.spoken(player.repeatMode))
            .accessibilityHint("Changes between off, all and one")
            .accessibilityAddTraits(player.repeatMode != .off ? .isSelected : [])
            .accessibilityIdentifier("queue-repeat")
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: player.repeatMode)
        .sensoryFeedback(.selection, trigger: player.isShuffled)
    }

    /// Text plus symbol, and a filled pill when on, so state doesn't rest on colour alone.
    private func modeLabel(_ title: String, symbol: String, on: Bool) -> some View {
        let p = themed.palette
        return Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
            .foregroundStyle(on ? p.onAccentColor : p.inkColor)
            .background(on ? p.accentColor : p.surfaceColor, in: Capsule())
    }

    /// Round 28 O3 (D342): an entry offline that isn't on the phone: it stays in the queue, dimmed and labelled, and the
    /// player skips it (Task 14). Online, never.
    static func skippedOffline(_ songId: String, offline: Bool, onPhone: (String) -> Bool) -> Bool {
        offline && !onPhone(songId)
    }

    static func spoken(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: "Off"
        case .all: "All"
        case .one: "One song"
        }
    }

    /// Round 30 A fix round 1 (I1): what a row reports of its edit state, for hosted tests only.
    @ViewBuilder private func editReader(_ entry: QueueEntry, _ section: String) -> some View {
        if let queueEditProbe { QueueEditReader(entryId: entry.id, section: section, probe: queueEditProbe) }
    }
}
