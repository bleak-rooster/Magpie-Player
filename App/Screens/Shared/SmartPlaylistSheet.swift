import DesignSystem
import MagpieCore
import SwiftUI

/// Round 41 A3 (owner, 2026-12-16; plan decisions 14, 15, 29, 30; D609, D612): the smart playlist's page: the song first,
/// then songs that sound like it, with Play, Shuffle and Save as playlist. It doesn't start by itself; closing it forgets
/// it. Every state has a way on: Try again, or Open Settings when signed out.
struct SmartPlaylistSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: SmartPlaylistRequest
    @State private var maker: SmartPlaylistMaker?
    @State private var showsSettings = false
    @State private var removing: Song?
    private let themed = Themed()

    var body: some View {
        NavigationStack {
            List {
                if let maker { content(maker) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle(SmartPlaylistCopy.title(request.song.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("smart-playlist-done")
                }
            }
            .songRemovalDialog($removing)
        }
        .magpieScreen()
        .sheet(isPresented: $showsSettings) { SettingsView(opening: [.audioMuse]) }
        .task {
            let made = model.makeSmartPlaylist(from: request.song)
            maker = made
            await made.make()
        }
        .onDisappear { maker?.stop() }
    }

    @ViewBuilder private func content(_ maker: SmartPlaylistMaker) -> some View {
        let p = themed.palette
        switch maker.phase {
        case .making:
            HStack(spacing: Tokens.Spacing.s) {
                ProgressView()
                Text(SmartPlaylistCopy.making).foregroundStyle(p.ink2Color)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("smart-playlist-making")
        case .none:
            Text(SmartPlaylistCopy.none).foregroundStyle(p.ink2Color).accessibilityIdentifier("smart-playlist-none")
        case .failed:
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                Text(SmartPlaylistCopy.failed).foregroundStyle(p.ink2Color)
                Button(SmartPlaylistCopy.tryAgain) { maker.start() }
                    .frame(minHeight: Tokens.minHitSize)
                    .accessibilityIdentifier("smart-playlist-try-again")
            }
        case .signedOut:
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                Text(SmartPlaylistCopy.signedOut).foregroundStyle(p.ink2Color)
                Button(SmartPlaylistCopy.openSettings) { showsSettings = true }
                    .frame(minHeight: Tokens.minHitSize)
                    .accessibilityIdentifier("smart-playlist-open-settings")
            }
        case .ready(let songs):
            if let line = maker.countLine {
                Text(line).font(.footnote).foregroundStyle(p.ink2Color).accessibilityIdentifier("smart-playlist-count")
            }
            ActionBar {
                // QueueActions' own play and shuffle: the "ask before replacing the queue" question is theirs.
                PlayShuffleActions {
                    model.play(songs, startAt: 0)
                } shuffle: {
                    model.shuffle(songs)
                }
                if let saved = maker.saved {
                    Label(SmartPlaylistCopy.saved(saved), systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(p.ink2Color)
                        .accessibilityIdentifier("smart-playlist-saved")
                } else {
                    ActionButton(SmartPlaylistCopy.save, symbol: "plus", busy: maker.isSaving) {
                        Task { await maker.save() }
                    }
                    .disabled(maker.isSaving)
                    .accessibilityIdentifier("smart-playlist-save")
                }
            }
            if let notice = maker.saveNotice {
                Label(notice, systemImage: "exclamationmark.triangle").font(.footnote)
                    .accessibilityIdentifier("smart-playlist-save-notice")
            }
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                VStack(spacing: 0) {
                    Button {
                        model.play(songs, startAt: index)
                    } label: {
                        Artwork(song.coverArtId, side: 48) { image in
                            SongRow(song: song, state: .library, artwork: image)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("smart-row-\(index)")
                    Divider().overlay(p.sepColor).padding(.leading, 76)
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .contextMenu {
                    // Not "Smart playlist" here: a sheet over this one would not open.
                    SongQueueMenuItems(song: song, offersSmartPlaylist: false)
                    SongDownloadMenuItem(song: song, removing: $removing)
                }
                .songSwipeActions(song, in: .list)
            }
        }
    }
}
