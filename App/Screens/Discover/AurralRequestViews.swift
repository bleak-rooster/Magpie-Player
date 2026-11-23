import AurralKit
import DesignSystem
import MagpieCore
import Search
import SwiftUI

/// Round 29 E4 (owner, 2026-11-23, Q10; D394, D395): getting music through Aurral, in Aurral only. Get this album on an
/// outside album's page, Get this song in an outside song's ⋯ menu, and Library › Requests from Aurral's activity, with
/// Stop (after its confirmation) and Try again only on the user's own requests. Every control is text and a symbol, at
/// least 44 pt, with its VoiceOver name; offline they show "You're offline" and ask nothing; with no source or without
/// permission to add music they are hidden (Settings › Aurral › Getting new music says why).

/// Get this album, then its state: Asked for → Getting songs: d of t → In your library, or Couldn't get n songs with
/// Try again. While the page is open and the album still moving, its progress is read every 5 seconds (10 minutes at
/// most).
struct AurralGetAlbumLine: View {
    @Environment(AppModel.self) private var model
    let album: NotYetAlbum
    @State private var message: String?
    private let themed = Themed()

    var body: some View {
        let control = model.aurralAlbumControl(album)
        VStack(spacing: Tokens.Spacing.s) {
            switch control {
            case .hidden:
                EmptyView()
            case .offline:
                Label(AppModel.offlineCopy, systemImage: "wifi.slash")
                    .font(.subheadline).foregroundStyle(themed.palette.ink2Color)
                    .frame(minHeight: Tokens.minHitSize)
                    .accessibilityIdentifier("aurral-get-album-offline")
            case .offer:
                ActionBar(insetsMargins: false) {
                    ActionButton(AurralRequestCopy.getAlbum, symbol: "arrow.down.circle", prominence: .primary,
                                 busy: sending) {
                        Task { message = await model.getAurralAlbum(album) }
                    }
                    .disabled(sending)
                    .accessibilityLabel(AurralRequestCopy.getAlbum)
                    .accessibilityIdentifier("aurral-get-album")
                }
            case .asked(let phase):
                let line = AurralRequestCopy.phase(phase)
                Label(line.text, systemImage: line.symbol)
                    .font(.subheadline).foregroundStyle(themed.palette.accentInkColor)
                    .frame(minHeight: Tokens.minHitSize)
                    .accessibilityIdentifier("aurral-album-state")
                if case .couldntGet = phase, !model.isOffline, let group = album.mbid {
                    Button {
                        Task { message = await model.tryAurralAlbumAgain(group) }
                    } label: {
                        Label(AurralRequestCopy.tryAgain, systemImage: "arrow.clockwise").frame(minHeight: Tokens.minHitSize)
                    }
                    .disabled(model.aurralGetting.sending.contains("album-retry:" + group.rawValue))
                    .accessibilityIdentifier("aurral-album-try-again")
                }
            }
            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                    .accessibilityIdentifier("aurral-get-album-message")
            }
        }
        .task(id: album.mbid) { await follow() }
    }

    private var sending: Bool { album.mbid.map { model.aurralGetting.sending.contains("album:" + $0.rawValue) } ?? false }

    /// Reads the album's progress every 5 seconds while it is still moving and the page is open (the task ends with it).
    private func follow() async {
        guard let group = album.mbid else { return }
        while !Task.isCancelled {
            if model.aurralAlbumStillMoving(group) { await model.refreshAurralAlbum(group) }
            do { try await Task.sleep(for: AppModel.aurralAlbumPollInterval) } catch { return }
        }
    }
}

/// An outside song's ⋯ menu in Aurral only: Get this song (or why it can't be asked now). Lidarr's Try, Add to library
/// and Add artist never show here (D391, D395).
struct AurralSongMenuItems: View {
    @Environment(AppModel.self) private var model
    let song: OutsideSong

    var body: some View {
        if model.aurralGettingShown {
            if model.isOffline {
                Label(AppModel.offlineCopy, systemImage: "wifi.slash").accessibilityIdentifier("song-menu-aurral-offline")
            } else {
                Button { Task { await model.getAurralSong(song) } } label: {
                    Label(AurralRequestCopy.getSong, systemImage: "arrow.down.circle")
                }
                .accessibilityIdentifier("song-menu-get-song")
            }
        }
    }
}

/// Library › Requests: Aurral's in Aurral only, Lidarr's (Try's) otherwise.
struct RequestsRouteView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isAurralOnly { AurralRequestsView() } else { ActivityView() }
    }
}

/// Library › Requests in Aurral only: the user's own requests from Aurral's activity, newest first, read when opened and
/// every 10 seconds while open; each with its state as words and a symbol; Stop after its confirmation and Try again on a
/// song that failed or was stopped.
struct AurralRequestsView: View {
    @Environment(AppModel.self) private var model
    @State private var stopping: AurralActivity?
    @State private var message: String?
    private let themed = Themed()

    var body: some View {
        let rows = model.aurralRequestRows
        List {
            if model.isOffline {
                OfflineNotice().listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(rows) { row($0) }
        }
        .listStyle(.plain)
        .overlay {
            if rows.isEmpty, model.aurralGetting.activity != nil || model.isOffline {
                ContentUnavailableView(AurralRequestCopy.nothingYet, systemImage: "tray",
                                       description: Text(AurralRequestCopy.nothingYetDetail))
                    .accessibilityIdentifier("aurral-requests-empty")
            } else if rows.isEmpty, model.aurralGetting.activityFailed {
                ContentUnavailableView(AurralRequestCopy.failed, systemImage: "exclamationmark.circle")
            }
        }
        .navigationTitle("Requests")
        .navigationBarTitleDisplayMode(.inline)
        .magpieScreen()
        .refreshable { await model.loadAurralActivity() }
        .task { await follow() }
        .confirmationDialog(stopping.map { $0.isAlbum ? AurralRequestCopy.stopAlbumTitle : AurralRequestCopy.stopSongTitle } ?? "",
                            isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
                            titleVisibility: .visible, presenting: stopping) { item in
            Button(AurralRequestCopy.stop, role: .destructive) {
                Task { message = await model.stopAurralRequest(item) }
            }
            .accessibilityIdentifier("aurral-request-stop-confirm")
            Button(AurralRequestCopy.keepGoing, role: .cancel) {}
        } message: { _ in
            Text(AurralRequestCopy.stopMessage)
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func follow() async {
        while !Task.isCancelled {
            await model.loadAurralActivity()
            do { try await Task.sleep(for: AppModel.aurralActivityPollInterval) } catch { return }
        }
    }

    private func row(_ item: AurralActivity) -> some View {
        let state = AurralRequestCopy.state(model.aurralRequestState(item), album: item.isAlbum)
        let title = item.isAlbum ? (item.albumName ?? item.title ?? "") : (item.trackName ?? item.title ?? "")
        return HStack(alignment: .top, spacing: Tokens.Spacing.m) {
            Image(systemName: item.isAlbum ? "square.stack" : "music.note").font(.title3)
                .foregroundStyle(themed.palette.accentInkColor).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                if let artist = item.artistName { Text(artist).font(.subheadline).foregroundStyle(themed.palette.ink2Color) }
                Label(state.text, systemImage: state.symbol).font(.subheadline).foregroundStyle(themed.palette.ink2Color)
            }
            Spacer(minLength: 0)
            if model.canTryAurralRequestAgain(item) {
                Button { Task { message = await model.tryAurralRequestAgain(item) } } label: {
                    Label(AurralRequestCopy.tryAgain, systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(AurralRequestCopy.tryAgain)
                .accessibilityIdentifier("aurral-request-try-again-\(item.id)")
            }
        }
        .frame(minHeight: Tokens.minHitSize)
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("aurral-request-\(item.id)")
        .swipeActions {
            if model.canStopAurralRequest(item) {
                Button(AurralRequestCopy.stop, systemImage: "stop.circle") { stopping = item }.tint(.red)
            }
        }
        .accessibilityActions {
            if model.canStopAurralRequest(item) {
                Button(item.isAlbum ? "Stop getting this album" : "Stop getting this song") { stopping = item }
            }
            if model.canTryAurralRequestAgain(item) {
                Button(AurralRequestCopy.tryAgain) { Task { message = await model.tryAurralRequestAgain(item) } }
            }
        }
    }
}

/// Settings › Aurral › Getting new music (Aurral only): where new music comes from, or why it can't come yet, and that
/// Magpie's own Lidarr and Soulseek pages step aside. The only place this round names those services (plan §8).
struct AurralGettingSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let footer = model.aurralGettingFooter {
            Section {
                Label(footer.text, systemImage: footer == .throughLidarr || footer == .ownSources ? "arrow.down.circle" : "info.circle")
                    .accessibilityIdentifier("aurral-getting-line")
            } header: {
                Text(AurralRequestCopy.sectionTitle)
            } footer: {
                Text(AurralRequestCopy.footerHidden).accessibilityIdentifier("aurral-getting-hidden")
            }
        }
    }
}

/// Settings › Lidarr and Settings › Soulseek in Aurral only: why their pages are empty (D391).
struct StepsAsideNotice: View {
    var body: some View {
        Section {
            Label(AurralRequestCopy.footerHidden, systemImage: "info.circle")
                .accessibilityIdentifier("steps-aside-notice")
        }
    }
}

/// Round 29 E4 controller ruling (2026-11-24, option A; D391, D394): a song not in the library, on a row that offers Try
/// outside Aurral only (Search's not-yet songs, Made for you's, an outside album's tracks). In Aurral only Try never shows
/// (nothing is sent to Lidarr): the row offers Get this song where Aurral can get music, and otherwise says only that the
/// song isn't in the library, with no button.
struct AurralNotYetSongRow: View {
    @Environment(AppModel.self) private var model
    let song: Song
    let recording: ExternalRecording
    var artwork: Image? = nil
    var detail: String? = nil
    var label: String? = nil
    private let themed = Themed()

    var body: some View {
        if model.aurralGettingShown, !model.isOffline {
            SongRow(song: song, state: .notYet, artwork: artwork, detail: detail, label: label,
                    tryTitle: AurralRequestCopy.getSong,
                    onTry: { Task { await model.getAurralSong(OutsideSong(recording)) } })
                .accessibilityIdentifier("aurral-notyet-get-song")
        } else {
            HStack(spacing: Tokens.Spacing.m) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.body)
                    Text(detail ?? song.artist).font(.subheadline).foregroundStyle(themed.palette.ink2Color)
                }
                Spacer(minLength: 0)
                Label(RowState.notYet.statusText, systemImage: RowState.notYet.statusSymbol ?? "record.circle")
                    .font(.footnote).foregroundStyle(themed.palette.ink2Color)
            }
            .padding(.horizontal, Tokens.Spacing.margin)
            .frame(minHeight: Tokens.minHitSize)
            .accessibilityElement(children: .combine)
            .accessibilityLabel((label ?? "\(song.title), \(song.artist)") + ", " + RowState.notYet.statusText)
            .accessibilityIdentifier("aurral-notyet-plain")
        }
    }
}
