import DesignSystem
import MagpieCore
import SwiftUI

/// Round 41 A3 (owner, 2026-12-16: "8 suggested songs at the bottom of Navidrome playlists, playable like any other, a +
/// on the right that adds after a confirmation, a button beside the heading that refreshes"; plan decisions 7–13, 28–30;
/// D608–D612): "Songs that would fit", under a playlist's songs. It asks nothing until it scrolls into view and stops when
/// the page is left. A row is a song row with the same tap, menu and swipes as any song; a tap plays the set shown from that
/// song. The + (the user's own playlist only) asks first, then adds through `add(_:to:)` and its proof.
struct SuggestedSongs: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    let songs: [Song]
    /// The user's own playlist, on the server's page: the + shows.
    let editable: Bool
    @State private var started = SuggestionStart.off   // set from every check, so a later failure hides it again (M4)
    @State private var confirming: Song?
    @State private var failure: String?
    @State private var showsSettings = false
    @State private var removing: Song?
    private let themed = Themed()

    var body: some View {
        let entry = model.suggestionEntry(for: playlist.id)
        VStack(spacing: 0) {
            if songs.isEmpty {
                if editable { note(SuggestionCopy.emptyPlaylist, id: "suggest-empty") }
            } else if started == .started || started == .couldntRead {
                section(entry)
            }
            // Always there (one point high): a row that shows nothing is never made, and then nothing would start the
            // section when it scrolls into view.
            Color.clear.frame(height: 1).accessibilityHidden(true)
        }
        // Started when the section scrolls into view (a lazy row), and again after a pull to refresh (`generation`) or
        // when the playlist's songs change; its sets are kept, so a re-read after an add never rebuilds them. Round 43
        // (D695): the songs themselves, not their count: an add here and a removal elsewhere still clear the sets.
        .task(id: Self.start(entry: entry, offered: model.suggestionsOffered, songs: songs)) {
            started = await model.startSuggestions(for: playlist, songs: songs)
        }
        .onDisappear { entry.stop() }
    }

    /// What starts the section again (tests read it).
    static func start(entry: SuggestionEntry, offered: Bool, songs: [Song]) -> Start {
        Start(sets: entry.key, generation: entry.generation, offered: offered, songs: songs.map(\.id))
    }

    struct Start: Hashable {
        /// The entry's key, not only the playlist: the libraries read (or chosen) after the page opened start its new sets.
        var sets: String
        var generation: Int
        var offered: Bool
        var songs: [String]
    }

    @ViewBuilder private func section(_ entry: SuggestionEntry) -> some View {
        let p = themed.palette
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(SuggestionCopy.heading).font(.headline).foregroundStyle(p.inkColor)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("suggest-heading")
                Spacer()
                if entry.phase == .ready, entry.canRefresh {
                    Button { entry.newSongs() } label: {
                        Label(SuggestionCopy.newSongs, systemImage: "arrow.clockwise").font(.subheadline)
                            .frame(minHeight: Tokens.minHitSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(entry.isWorking)
                    .accessibilityLabel(SuggestionCopy.showNewSongs)
                    .accessibilityIdentifier("suggest-new-songs")
                }
            }
            .padding(.horizontal, Tokens.Spacing.margin)
            .padding(.top, Tokens.Spacing.m)
            switch entry.phase {
            case .idle, .loading:
                HStack(spacing: Tokens.Spacing.s) {
                    ProgressView()
                    Text(SuggestionCopy.loading).font(.footnote).foregroundStyle(p.ink2Color)
                }
                .padding(.horizontal, Tokens.Spacing.margin).padding(.vertical, Tokens.Spacing.s)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("suggest-loading")
            case .none:
                note(SuggestionCopy.none, id: "suggest-none")
            case .failed:
                VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
                    note(SuggestionCopy.failed, id: "suggest-failed")
                    Button(SuggestionCopy.tryAgain) { Task { await retry() } }
                        .buttonStyle(.borderless).frame(minHeight: Tokens.minHitSize)
                        .padding(.horizontal, Tokens.Spacing.margin)
                        .accessibilityIdentifier("suggest-try-again")
                }
            case .signedOut:
                VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
                    note(SuggestionCopy.signedOut, id: "suggest-signed-out")
                    Button(SuggestionCopy.openSettings) { showsSettings = true }
                        .buttonStyle(.borderless).frame(minHeight: Tokens.minHitSize)
                        .padding(.horizontal, Tokens.Spacing.margin)
                        .accessibilityIdentifier("suggest-open-settings")
                }
            case .ready:
                if entry.refreshFailed {   // Review fix round 1 (I4): the set on show stays; say why and offer Try again
                    VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
                        note(SuggestionCopy.failed, id: "suggest-refresh-failed")
                        Button(SuggestionCopy.tryAgain) { entry.newSongs() }
                            .buttonStyle(.borderless).frame(minHeight: Tokens.minHitSize)
                            .padding(.horizontal, Tokens.Spacing.margin)
                            .accessibilityIdentifier("suggest-refresh-try-again")
                    }
                }
                ForEach(Array(entry.songs.enumerated()), id: \.element.id) { index, song in
                    row(song, index: index, entry: entry)
                }
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsView(opening: [.audioMuse]) }
        .songRemovalDialog($removing)
        .confirmationDialog(confirming.map { SuggestionCopy.addPrompt(song: $0.title, playlist: playlist.name) } ?? "",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { song in
            Button(SuggestionCopy.add) { add(song, entry: entry) }
                .accessibilityIdentifier("suggest-add-confirm")
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't change the playlist", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(themed.palette.ink2Color)
            .padding(.horizontal, Tokens.Spacing.margin).padding(.vertical, Tokens.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(id)
    }

    private func row(_ song: Song, index: Int, entry: SuggestionEntry) -> some View {
        let p = themed.palette
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    model.play(entry.songs, startAt: index)   // the set shown, from this song (QueueActions' play)
                } label: {
                    Artwork(song.coverArtId, side: 48) { image in
                        SongRow(song: song, state: .library, artwork: image)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("suggest-row-\(index)")
                if SuggestionSection.showsPlus(editable: editable && !model.suggestionsState.fileSynced.contains(playlist.id), source: .server, fromPhone: false) {
                    Button { confirming = song } label: {
                        Image(systemName: "plus.circle").font(.title3)
                            .frame(width: Tokens.minHitSize, height: Tokens.minHitSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.trailing, Tokens.Spacing.s)
                    .disabled(entry.addingId != nil)
                    .accessibilityLabel(SuggestionCopy.addLabel(song: song.title, playlist: playlist.name))
                    .accessibilityIdentifier("suggest-add-\(index)")
                }
            }
            Divider().overlay(p.sepColor).padding(.leading, 76)
        }
        .foregroundStyle(p.inkColor)
        .contextMenu { SongQueueMenuItems(song: song); SongDownloadMenuItem(song: song, removing: $removing) }
        .songSwipeActions(song, in: .list)
    }

    private func add(_ song: Song, entry: SuggestionEntry) {
        Task {
            if let message = await model.addSuggestion(song, to: playlist, in: entry) { failure = message }
        }
    }

    private func retry() async {
        started = await model.startSuggestions(for: playlist, songs: songs, retry: true)
    }
}
