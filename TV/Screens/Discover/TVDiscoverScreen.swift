import MagpieCore
import SwiftUI
import TVCore

/// Round 33 A1 (owner, 2026-12-08, R4): Discover on the TV (D515, D517, D518): the user's Aurral flows and Aurral
/// playlists together in one grid, six across, each with the cover of the playlist Aurral made on the music server
/// (through `TVArtwork`: no Aurral image proxy). Select opens its songs. Shown only while Aurral is signed in.
/// Nothing here downloads, retries, refreshes, creates, edits or deletes: the only buttons play music (on the page) or
/// read again (Try Again, when Discover never answered).
struct TVDiscoverScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let discover = model.discover
        TVTabStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    if model.aurral.state == .needsSignIn {
                        Label(TVDiscoverCopy.signInAgain, systemImage: "person.crop.circle.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("tv-discover-sign-in-again")
                    }
                    content(discover)
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 60)
            }
            .navigationDestination(for: TVDiscoverItem.self) { TVDiscoverPage(item: $0) }
        }
        .accessibilityIdentifier("tv-discover")
        .task(id: model.aurral.generation) { await discover.refresh() }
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
            let items = discover.split.items
            if items.isEmpty {
                TVEmptyView(title: TVDiscoverCopy.noneTitle, line: TVDiscoverCopy.noneLine, symbol: "sparkles")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(260), spacing: 40), count: 6),
                          alignment: .leading, spacing: 48) {
                    ForEach(items) { TVDiscoverCard(item: $0) }
                }
            }
        }
    }
}

/// A flow or playlist tile: its cover, its name, and what it is in words beside a symbol ("Flow · 25 songs", "Not ready
/// yet. Check back later.").
struct TVDiscoverCard: View {
    let item: TVDiscoverItem
    var size: CGFloat = 260

    var body: some View {
        NavigationLink(value: item) {
            VStack(alignment: .leading, spacing: 8) {
                TVArtwork(coverId: item.playlist?.coverArtId, size: size, symbol: item.kind == .flow ? "sparkles" : "music.note.list")
                Text(item.name).font(.callout).lineLimit(1)
                Label(item.line, systemImage: item.symbol).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(width: size)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(item.name), \(item.line)")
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
                TVLoaded(load: { try await model.library.playlist(id: playlist.id).1 }) { songs in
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
