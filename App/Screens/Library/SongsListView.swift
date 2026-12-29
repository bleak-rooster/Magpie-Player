import DesignSystem
import MagpieCore
import Search
import SwiftUI

/// Library › Songs (spec §3, Task 21): every song, A–Z by title, `AppModel.songsPageSize` at a time; the next page is
/// read as the list nears its end. A row plays the songs read so far, from that song. Round 24 (owner, 2026-11-08): a
/// "Search songs" field at the top (D224), and a header per letter run past 25 songs (D225).
///
/// Round 47 A2 (owner, 2026-12-29: "you move to the position that has that letter then you can scroll up or down in the
/// alphabet"; D721, D725, D726): the whole list as one `LetterWindow`. A letter opens the window a page before its first
/// song (fix round 1, D721's fallback: the letter's page and the one before, two reads) and puts its header at the top,
/// so nothing is read above the rows straight after a jump. Above the window sits "Loading earlier songs…"; scrolling up
/// to it reads the page before. SwiftUI lets songs read above push the rows down (the spike: iOS 26.2 and 27, with or
/// without `.scrollPosition`), so the row that was first is put back only when the list is at its top and still; while
/// a finger moves it or it glides, nothing overrides the listener (D728). Scrolling down reads on. While a far letter is
/// read, "Loading B…" shows over the rows; a failure says so with Try again. Nothing is filtered.
struct SongsListView: View {
    @Environment(AppModel.self) private var model
    @State private var window: LetterWindow<Song>?
    /// The first page, before the window exists (it says how long the list is, which the letters' positions are kept by).
    @State private var first: Loadable<Void> = .loading
    @State private var removing: Song?
    /// Round 24 (D224): the list's own search, songs only.
    @State private var search: SearchModel?
    /// Round 47 A2 (D726): the letter of the last jump, for its Try again.
    @State private var lastLetter: String?
    /// A2 fix round 1 (I1, M3): at the top, still, and moved by hand.
    @State private var scroll = LetterScrollState()

    var body: some View {
        // Round 28 O3 (owner, 2026-11-15; D340): offline, the downloaded songs (LibraryLists.swift), never the server.
        if model.isOffline { OfflineSongsList() } else { online }
    }

    private var online: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let window, !window.items.isEmpty || window.phase == .loaded {
                    if window.items.isEmpty {
                        ContentUnavailableView("No songs yet", systemImage: "music.note",
                                               description: Text("Songs show up here once your server has some."))
                    } else {
                        SongLetterRows(window: window, removing: $removing, proxy: proxy, scroll: scroll)
                    }
                } else {
                    LoadableView(state: first, retry: loadFirst) { _ in ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
                }
            }
            // Round 29 E2 (D386): no letter index where the library has no A–Z list (Aurral only).
            .readsAtItsEdges(window, scroll: scroll)   // D721, D728: the page before at the top, the page after at the bottom
            .letterIndex(available: window?.availableLetters ?? [],
                         hidden: window?.items.isEmpty != false || !model.libraryOffersLetterIndex) { letter in
                lastLetter = letter
                window?.jump(to: letter)
            }
            .overlay(alignment: .top) {
                LetterJumpStatus(jumping: window?.jumping, failure: window?.jumpFailure, failedLetter: lastLetter) {
                    window?.jump(to: $0)
                }
            }
            // A2 fix round 1 (M3): moving the list by hand puts a failed letter's line away.
            .onChange(of: scroll.handScrolls) { if window?.jumping == nil { lastLetter = nil } }
        }
        // Round 24 (D224): "Search songs" at the top; not over an empty or failed list (fix round 1, M4).
        .kindSearch(.songs, search, available: window?.items.isEmpty == false)
        .navigationTitle("Songs")
        .navigationBarTitleDisplayMode(.inline)
        .magpieScreen()
        .songRemovalDialog($removing)
        // Round 44 L1 fix round 1 (M1): leaving stops a jump's read and the seeks; coming back picks them up again. The
        // list stays where it was (Round 47 A2: SwiftUI's own state; nothing is restored by letter).
        .onDisappear { window?.suspend() }
        .onAppear { window?.resume() }
        .task {
            if search == nil { search = model.kindSearchModel(.songs) }
            if window == nil { await loadFirst() }
        }
    }

    /// The first page, then the window over it (which hands that page back for its own first read and starts looking
    /// for every letter's start, D697; not where the library has no A–Z list, D386, where the seek refuses at once).
    private func loadFirst() async {
        first = .loading
        do {
            let page = try await model.songsWindow(from: 0)
            let made = model.songsLetterWindow(first: page)
            window = made
            await made.load()
            first = .loaded(())
        } catch {
            first = .failed(BrowseErrorCopy.message(for: error))
        }
    }
}

/// One song row of Library › Songs: plays the songs read so far from here.
private struct SongLibraryRow: View {
    @Environment(AppModel.self) private var model
    let song: Song
    let index: Int
    let songs: [Song]
    @Binding var removing: Song?
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        // Round 47 A2: one view (the row and its divider), so a run's first row reports one frame (D722).
        VStack(spacing: 0) {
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
            Divider().overlay(p.sepColor).padding(.leading, 76)
        }
        .id(song.id)
    }
}

/// The songs the window holds, in a `LazyVStack` whose letter headers pin at the top (D225: more than 25 songs and the
/// A–Z bar on screen; only the held runs, so a header never claims songs not read yet). Round 47 A2 (D721, D722, D728):
/// the list's edges read the pages before and after (`readsAtItsEdges`); a jump's landing row is scrolled to the top
/// (its header when it starts a run) and checked (`LetterLanding`). Fix round 1 (D728): "Loading earlier songs…" sits
/// above the window; when songs arrive above, the row that was first is put back only if the list is at its top and
/// still. A failed read at either edge says so with Try again.
private struct SongLetterRows: View {
    let window: LetterWindow<Song>
    @Binding var removing: Song?
    let proxy: ScrollViewProxy
    let scroll: LetterScrollState
    @Environment(\.letterIndexShown) private var barShown
    @Environment(\.letterLanding) private var landing
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        let songs = window.items
        let base = window.windowStart
        let runs = LetterSectionHeader.runs(window.sections, itemCount: songs.count, barShown: barShown)
        return LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            if let failure = window.earlierFailure {
                LetterEdgeFailure(failure: failure, identifier: "songs-earlier-error") {
                    window.retryEarlier(letterOf: \.title)
                }
            } else if !window.atStart {
                LetterEarlierRow(noun: "songs", identifier: "songs-earlier")
            }
            if runs.isEmpty {
                rows(songs.indices, runs: [])
            } else {
                // Keyed by server offset, so a run keeps its identity when songs are read above it.
                ForEach(runs.map { (offset: base + $0.range.lowerBound, run: $0) }, id: \.offset) { item in
                    Section { rows(item.run.range, runs: runs) } header: {
                        LetterSectionHeader(run: item.run, pinned: true, base: base)
                    }
                }
            }
            if let failure = window.moreFailure {
                LetterEdgeFailure(failure: failure, identifier: "songs-more-error") { Task { await window.loadMore() } }
            } else if window.loadingMore {
                ProgressView().padding(.vertical, Tokens.Spacing.xl)
            }
        }
        .padding(.vertical, Tokens.Spacing.s)
        .foregroundStyle(p.inkColor)
        .onChange(of: window.landing) { _, landed in
            guard let landed else { return }
            land(on: landed.id, songs: songs, runs: runs, base: base)
        }
        // D728 (fix round 1): songs read above the window push the rows down. Only when the list is at its top and still
        // is the row that was first put back there; never over a finger or a glide.
        .onChange(of: window.prepended) { _, prepended in
            guard let prepended, prepended.count > 0, scroll.nearTop, scroll.still else { return }
            land(on: prepended.anchorId, songs: songs, runs: runs, base: base)
        }
    }

    /// Puts the song `id` at the top: its header when it starts a run, else the row before it (the header pins over it).
    private func land(on id: String, songs: [Song], runs: [LetterIndex.Section], base: Int) {
        guard let index = songs.firstIndex(where: { $0.id == id }) else { return }
        switch LetterSectionHeader.scrollTarget(index: index, runs: runs, base: base) {
        case .header(let header): landing?.land(on: header, header: header, via: id, proxy: proxy)
        case .item(let i): landing?.land(on: songs[i].id, header: nil, proxy: proxy)
        }
    }

    /// The rows at `indices` (their index in the songs held: what plays, and the UI tests' "song-N").
    private func rows(_ indices: Range<Int>, runs: [LetterIndex.Section]) -> some View {
        let songs = window.items
        let base = window.windowStart
        return ForEach(Array(zip(indices, songs[indices])), id: \.1.id) { index, song in
            SongLibraryRow(song: song, index: index, songs: songs, removing: $removing)
            .letterRunFirstRow(LetterSectionHeader.firstRowHeader(index: index, runs: runs, base: base))
        }
    }
}
