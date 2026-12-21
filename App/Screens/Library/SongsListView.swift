import DesignSystem
import MagpieCore
import Search
import SwiftUI

/// Library › Songs (spec §3, Task 21): every song, A–Z by title, `AppModel.songsPageSize` at a time; the next page is
/// read when the last row appears. A row plays the songs read so far, from that song. The letter index (P2) jumps to a
/// letter's first song (`PagedLetterList`). Round 24 (owner, 2026-11-08): a "Search songs" field at the top (D224), and
/// a header per loaded letter run past 25 songs (D225).
struct SongsListView: View {
    @Environment(AppModel.self) private var model
    @State private var list: PagedLetterList<Song>?
    @State private var removing: Song?
    /// Round 44 L1 (D698): the letter shown alone, read within its offsets; nil is the whole list.
    @State private var letterFilter: PagedLetterFilter<Song>?
    /// Round 24 (D224): the list's own search, songs only.
    @State private var search: SearchModel?

    var body: some View {
        // Round 28 O3 (owner, 2026-11-15; D340): offline, the downloaded songs (LibraryLists.swift), never the server.
        if model.isOffline { OfflineSongsList() } else { online }
    }

    private var online: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let filter = letterFilter, let letter = filter.letter {
                    filtered(filter, letter: letter)
                } else if let list {
                    LoadableView(state: list.items, retry: { await list.load() }) { songs in
                        if songs.isEmpty {
                            ContentUnavailableView("No songs yet", systemImage: "music.note",
                                                   description: Text("Songs show up here once your server has some."))
                        } else {
                            SongLetterRows(songs: songs, list: list, removing: $removing, proxy: proxy)
                        }
                    }
                }
            }
            .id(letterFilter?.letter ?? "all")   // a filter starts at the top; Show all too
            // Round 29 E2 (D386): no letter index where the library has no A–Z list (Aurral only).
            // Round 44 L1 (owner, 2026-12-21; D696): a letter shows only that letter (it used to scroll there).
            .letterIndex(available: list?.availableLetters ?? [],
                         hidden: list?.items.value?.isEmpty != false || !model.libraryOffersLetterIndex,
                         selected: letterFilter?.letter,
                         filter: LetterFilterConfig(noun: "songs", count: { letterFilter.flatMap { $0.canLoadMore ? nil : $0.items.count } },
                                                    clear: { letterFilter?.clear() })) { letter in
                pick(letter)
            }
            // The rows take the list's scroll requests: they know whether headers show (fix round 1, I2).
        }
        // Round 24 (D224): "Search songs" at the top; not over an empty or failed list (fix round 1, M4).
        .kindSearch(.songs, search, available: list?.items.value?.isEmpty == false)
        .navigationTitle("Songs")
        .navigationBarTitleDisplayMode(.inline)
        .magpieScreen()
        .songRemovalDialog($removing)
        // Round 44 L1 fix round 1 (M1): leaving stops the letter's read and the seeks; coming back picks them up again.
        .onDisappear { letterFilter?.suspend() }
        .onAppear { letterFilter?.resume() }
        .task {
            if search == nil { search = model.kindSearchModel(.songs) }
            if list == nil {
                let model = model
                list = PagedLetterList(pageSize: AppModel.songsPageSize, name: \.title, id: \.id,
                                       read: { try await model.songsWindow(from: $0) },
                                       seek: { try await model.songOffset(forLetter: $0) })
            }
            if list?.items.value == nil { await list?.load() }
            // Round 44 L1 (D697): the letters' starts, looked for in the background once the first page shows (not where
            // the library has no A–Z list, D386).
            if list?.items.value != nil, model.libraryOffersLetterIndex { ensureFilter()?.startScanning() }
        }
    }

    /// The chosen letter's songs alone (D696, D698): a quiet "Loading B…" until its first page, then the rows, which read
    /// on as the last one appears and stop at the letter's end; "No songs starting with Q" when it has none.
    @ViewBuilder private func filtered(_ filter: PagedLetterFilter<Song>, letter: String) -> some View {
        if filter.phase == .failed {
            VStack(spacing: Tokens.Spacing.s) {
                Text(BrowseErrorCopy.message(for: filter.failure ?? URLError(.unknown))).font(.footnote)
                Button("Try again") { filter.choose(letter) }.frame(minHeight: Tokens.minHitSize)
            }
            .frame(maxWidth: .infinity, minHeight: 160)
        } else if filter.phase == .loading || filter.phase == .idle {
            LetterFilterPlaceholder(kind: .loading, letter: letter, noun: "songs") { filter.clear() }
        } else if filter.items.isEmpty {
            LetterFilterPlaceholder(kind: .empty, letter: letter, noun: "songs") { filter.clear() }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(filter.items.enumerated()), id: \.element.id) { index, song in
                    SongLibraryRow(song: song, index: index, songs: filter.items, removing: $removing) {
                        if index == filter.items.count - 1 { Task { await filter.loadMore() } }
                    }
                }
                if filter.loadingMore { ProgressView().padding(.vertical, Tokens.Spacing.xl) }
            }
            .padding(.vertical, Tokens.Spacing.s)
        }
    }

    /// The letter the bar picked: it replaces the one before it (D696).
    private func pick(_ letter: String) { ensureFilter()?.choose(letter) }

    private func ensureFilter() -> PagedLetterFilter<Song>? {
        if let letterFilter { return letterFilter }
        guard let list else { return nil }
        let made = model.songsLetterFilter(total: list.total)
        letterFilter = made
        return made
    }
}

/// One song row of Library › Songs: plays the songs read so far from here; the same in the whole list and in a letter's.
private struct SongLibraryRow: View {
    @Environment(AppModel.self) private var model
    let song: Song
    let index: Int
    let songs: [Song]
    @Binding var removing: Song?
    var onAppearRow: () -> Void = {}
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        Button { model.play(songs, startAt: index) } label: {
            Artwork(song.coverArtId, side: 48) { image in
                SongRow(song: song, state: .library, artwork: image)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("song-\(index)")
        .contextMenu { SongQueueMenuItems(song: song); SongDownloadMenuItem(song: song, removing: $removing) }
        .songSwipeActions(song, in: .stack)   // R12
        .onAppear { onAppearRow() }
        .id(song.id)
        Divider().overlay(p.sepColor).padding(.leading, 76)
    }
}

/// The songs read so far, in a `LazyVStack` whose letter headers pin at the top (D225: more than 25 songs and the A–Z
/// bar on screen; only the loaded runs, so a header never claims songs not read yet). It takes the list's scroll
/// requests, so a jump lands on the letter's header, never under it (fix round 1, I2).
private struct SongLetterRows: View {
    @Environment(AppModel.self) private var model
    let songs: [Song]
    let list: PagedLetterList<Song>
    @Binding var removing: Song?
    let proxy: ScrollViewProxy
    @Environment(\.letterIndexShown) private var barShown
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        let runs = LetterSectionHeader.runs(list.sections, itemCount: songs.count, barShown: barShown)
        return LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            if list.windowStart > 0 {
                Button(list.loadingEarlier ? "Loading…" : "Show earlier songs") { Task { await list.loadEarlier() } }
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
                    .tint(p.accentInkColor)
                    .accessibilityIdentifier("songs-earlier")
            }
            if runs.isEmpty {
                rows(songs.indices)
            } else {
                ForEach(runs, id: \.range.lowerBound) { run in
                    Section { rows(run.range) } header: { LetterSectionHeader(run: run, pinned: true) }
                }
            }
            if let moreError = list.moreError {
                VStack(spacing: Tokens.Spacing.s) {
                    Text(moreError).font(.footnote).multilineTextAlignment(.center)
                    Button("Try again") { Task { await list.loadMore() } }
                        .frame(minHeight: Tokens.minHitSize)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Tokens.Spacing.xl)
                .accessibilityIdentifier("songs-more-error")
            } else if list.loadingMore {
                ProgressView().padding(.vertical, Tokens.Spacing.xl)
            }
        }
        .padding(.vertical, Tokens.Spacing.s)
        .foregroundStyle(p.inkColor)
        .onChange(of: list.scrollRequest) { _, request in
            guard let request else { return }
            guard let index = songs.firstIndex(where: { $0.id == request.id }) else {
                return proxy.scrollTo(request.id, anchor: .top)
            }
            let jump = { [songs, sections = list.sections, barShown] in
                proxy.scrollToLetter(index: index, sections: sections, itemCount: songs.count, barShown: barShown) {
                    songs[$0].id
                }
            }
            jump()
            // Round 30 F fix round 1 (D425): again once the rows jumped through are laid out (see AlbumLetterGrid).
            DispatchQueue.main.async { jump() }
        }
    }

    /// The rows at `indices` (their index in the songs read so far: what plays, and the UI tests' "song-N").
    private func rows(_ indices: Range<Int>) -> some View {
        ForEach(Array(zip(indices, songs[indices])), id: \.1.id) { index, song in
            SongLibraryRow(song: song, index: index, songs: songs, removing: $removing) {
                if index == songs.count - 1 { Task { await list.loadMore() } }
            }
        }
    }
}
