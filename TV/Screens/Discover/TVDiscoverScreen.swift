import MagpieCore
import NavidromeKit
import SwiftUI
import TVCore

/// Round 33 A1 (owner, 2026-12-08, R4): Discover on the TV (D515, D517, D518): the user's Aurral flows and Aurral
/// playlists together in one grid, six across, each with the cover of the playlist Aurral made on the music server
/// (through `TVArtwork`: no Aurral image proxy). Select opens its songs.
/// Fix round 1 (controller ruling, tab bar): the tab is always there while signed in; without Aurral it says plainly
/// that connecting Aurral in Settings › Aurral shows your flows and Aurral playlists here (nothing to press), and with
/// an Aurral library that Discover isn't available. Asked to sign in again before anything was read, it shows only
/// that (task review M2).
/// Nothing here downloads, retries, refreshes, creates, edits or deletes: the only buttons play music (on the page) or
/// read again (Try Again, when Discover never answered).
/// Round 34 D1 (owner, 2026-12-08; proposed D528): every Aurral flow and playlist, one tile per name (another user's says
/// whose it is under its line), and the same "Show" All / Yours picker as Playlists: one stored choice
/// (`magpie.tv.playlistShow`), so changing it on either tab changes both.
struct TVDiscoverScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let discover = model.discover
        TVTabStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    if model.session?.source == .aurral {
                        TVEmptyView(title: TVDiscoverCopy.aurralLibraryTitle, line: TVDiscoverCopy.aurralLibraryLine,
                                    symbol: "sparkles")
                            .accessibilityIdentifier("tv-discover-aurral-library")
                    } else if let hub = model.discoverHubState {   // Round 44 T1 (D707): through a Magpie server
                        hubContent(hub)
                    } else if !discover.isActive {
                        TVEmptyView(title: TVDiscoverCopy.notConnectedTitle, line: TVDiscoverCopy.notConnectedLine,
                                    symbol: "sparkles")
                            .accessibilityIdentifier("tv-discover-not-connected")
                    } else if discover.needsSignInOnly {
                        TVEmptyView(title: model.discoverSignInAgainTitle, line: model.discoverSignInAgainLine,   // Round 44 T1
                                    symbol: "person.crop.circle.badge.exclamationmark")
                            .accessibilityIdentifier("tv-discover-sign-in-again")
                    } else {
                        if discover.phase == .loaded { showPicker }   // Round 34 D1; fix round 1 (F8): only with a list
                        if model.aurral.state == .needsSignIn {
                            Label(model.discoverSignInAgainLine, systemImage: "person.crop.circle.badge.exclamationmark")
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("tv-discover-sign-in-again")
                        }
                        content(discover)
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
            .navigationDestination(for: TVDiscoverItem.self) { TVDiscoverPage(item: $0) }
        }
        .accessibilityIdentifier("tv-discover")
        .task(id: model.aurral.generation) { await discover.refresh() }
    }

    /// Round 44 T1 (D707): Aurral through a Magpie server that can't be read: waiting for the account answer, the
    /// answer unread (Try Again reads it again), or not ready there ("Set this up on your Magpie server.", D680).
    @ViewBuilder
    private func hubContent(_ state: TVDiscoverHubState) -> some View {
        switch state {
        case .waiting:
            TVLoadingView()
        case .unreachable:
            TVEmptyView(title: TVBrowseCopy.unreachableTitle, line: TVDiscoverCopy.unreachableLine, symbol: "wifi.exclamationmark")
            Button(TVBrowseCopy.tryAgain) { Task { await model.refreshHub() } }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("tv-try-again")
        case .setUpThere:
            TVEmptyView(title: TVDiscoverCopy.notConnectedTitle, line: TVHubCopy.setUpThere,
                        symbol: "person.crop.circle.badge.exclamationmark")
                .accessibilityIdentifier("tv-discover-set-up-there")
        }
    }

    /// Round 34 D1: Playlists' own picker, on the same stored choice.
    private var showPicker: some View {
        let library = model.library
        return Picker("Show", selection: Binding(get: { library.layout.playlistShow }, set: { library.setPlaylistShow($0) })) {
            ForEach(TVPlaylistShow.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 600)
        .accessibilityIdentifier("tv-discover-show")
    }

    @ViewBuilder
    private func content(_ discover: TVDiscoverModel) -> some View {
        switch discover.phase {
        case .loading:
            TVLoadingView()
        case .failed:
            TVEmptyView(title: TVBrowseCopy.unreachableTitle, line: TVDiscoverCopy.unreachableLine, symbol: "wifi.exclamationmark")
            if model.aurral.state == .signedIn {
                Button(TVBrowseCopy.tryAgain) { Task { await discover.refresh(force: true) } }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("tv-try-again")
            }
        case .notPermitted:
            TVEmptyView(title: TVDiscoverCopy.noneTitle, line: TVDiscoverCopy.notPermitted, symbol: "sparkles")
        case .loaded:
            let show = model.library.layout.playlistShow
            let items = discover.items(for: show)   // Round 34 D1: All or Yours
            if items.isEmpty, show == .yours, !discover.items(for: .all).isEmpty {
                TVEmptyView(title: TVDiscoverCopy.noneOfYoursTitle, line: TVDiscoverCopy.noneOfYoursLine, symbol: "person")
                    .accessibilityIdentifier("tv-discover-none-of-yours")
            } else if items.isEmpty {
                TVEmptyView(title: TVDiscoverCopy.noneTitle, line: TVDiscoverCopy.noneLine, symbol: "sparkles")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(260), spacing: 40, alignment: .top), count: 6),
                          alignment: .leading, spacing: 48) {
                    ForEach(items) { TVDiscoverCard(item: $0) }
                }
            }
        }
    }
}

/// A flow or playlist tile: its cover, its name, and what it is in words beside a symbol ("Flow · 25 songs", "Not ready
/// yet. Check back later."). Round 34 D1: another user's shows their name beside a person under the line.
struct TVDiscoverCard: View {
    let item: TVDiscoverItem
    var size: CGFloat = 260

    var body: some View {
        NavigationLink(value: item) {
            VStack(alignment: .leading, spacing: 8) {
                TVArtwork(coverId: item.playlist?.coverArtId, size: size, symbol: item.kind == .flow ? "sparkles" : "music.note.list")
                Text(item.name).font(.callout).lineLimit(1)
                Label(item.line, systemImage: item.symbol).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let owner = item.owner {   // Round 34 D1 (D205's caption: text beside a person)
                    Label(owner, systemImage: "person").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: size)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(item.accessibilityLabel)   // fix round 1 (task review M6): the kind first
        .accessibilityIdentifier("tv-discover-\(item.id)")
    }
}

/// A Discover item's page: its songs that are in the library (the playlist Aurral made, as the music server lists it)
/// with Play and Shuffle (`TVSongsPage`, which starts music through `TVPlay`). A flow with no playlist or no songs yet
/// says so plainly, with nothing to press.
struct TVDiscoverPage: View {
    @Environment(TVModel.self) private var model
    let item: TVDiscoverItem

    var body: some View {
        Group {
            if let playlist = item.playlist {
                TVLoaded(load: {
                    do { return try await model.library.playlist(id: playlist.id).1 } catch {
                        // Round 37 A (D573): gone from the server: Discover reads again, so its tile goes too.
                        if NavidromeError.isGone(error) { Task { await model.discover.refresh(force: true) } }
                        throw error
                    }
                }) { songs in
                    if songs.isEmpty {
                        empty
                    } else {
                        TVSongsPage(coverId: playlist.coverArtId, title: item.name,
                                    line: TVBrowseCopy.pageLine(kind: TVDiscoverCopy.kindName(item.kind), songs: songs.count,
                                                                duration: songs.reduce(0) { $0 + $1.duration }),
                                    songs: songs, symbol: item.kind == .flow ? "sparkles" : "music.note.list")
                    }
                }
            } else {
                empty
            }
        }
        .accessibilityIdentifier("tv-discover-page")
    }

    private var empty: some View {
        VStack(spacing: 24) {
            TVEmptyView(title: TVDiscoverCopy.emptyTitle(item.kind), line: item.playlist == nil ? item.line : TVDiscoverCopy.emptyLine,
                        symbol: item.kind == .flow ? "sparkles" : "music.note.list")
            Text(item.name).font(.headline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("tv-discover-empty")
    }
}
