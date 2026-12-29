import MagpieCore
import Browse
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Artists, Albums and Songs with a letter rail (plan §5.6; D469). The rail is its own
/// focus section on the left (swipe left reaches it); Select on a letter jumps there.
/// Round 47 A3 (owner, 2026-12-29; D729–D731, supersedes D699): a letter **jumps into the whole list** and the list reads on
/// up and down from there; nothing is filtered, so there is no clear button, no chosen-letter mark and no filter line. The
/// rail ends with a globe, "Other alphabets" (names after Z). The chosen letter's first item takes focus. Songs and Albums
/// are a `LetterWindow` (the window opens at the letter; focus moving up off its first row reads the page above); Artists
/// come whole and scroll to the letter's first artist.
struct TVLetterRail: View {
    let pick: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(TVLetterRule.marks, id: \.self) { letter in
                    Button { pick(letter) } label: {
                        Group {
                            if letter == LetterIndex.otherAlphabets {
                                Image(systemName: "globe")
                            } else {
                                Text(letter)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .frame(width: 60, height: 36)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(TVLetterRule.label(letter))
                    .accessibilityIdentifier("tv-rail-\(letter == LetterIndex.otherAlphabets ? "other" : letter)")
                }
            }
        }
        .frame(width: 90)
        .focusSection()
    }
}

/// A far letter being read ("Loading B…" with a progress mark), or what failed with Try Again: a jump, the page above, a
/// later page. Never a silent stop (D731). It sits above the list; the rows stay.
private struct TVLetterStatus<Item: Sendable>: View {
    let jump: TVLetterJump<Item>
    let focusedId: String?

    var body: some View {
        if let letter = jump.window.jumping {
            HStack(spacing: 12) {
                ProgressView()
                Text(TVLetterRule.loading(letter)).font(.headline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tv-letter-loading")
        } else if let problem = jump.problem, problem != .first {
            HStack(spacing: 16) {
                Label(TVBrowseCopy.unreachableTitle, systemImage: "wifi.exclamationmark").font(.headline)
                Button(TVBrowseCopy.tryAgain) { Task { await jump.tryAgain(focusedId: focusedId) } }
                    .accessibilityIdentifier("tv-more-try-again")
            }
        }
    }
}

/// The paged body shared by Songs and Albums: the status line, then the rows from the window.
private struct TVLetterPaged<Item: Sendable, Rows: View>: View {
    let jump: TVLetterJump<Item>
    let emptySymbol: String
    var focused: FocusState<String?>.Binding
    @ViewBuilder let rows: ([Item]) -> Rows

    var body: some View {
        let window = jump.window
        VStack(alignment: .leading, spacing: 16) {
            TVLetterStatus(jump: jump, focusedId: focused.wrappedValue)
            if window.phase == .failed {
                TVUnreachableView { await window.load() }
            } else if window.items.isEmpty {
                if window.phase == .loaded {
                    TVEmptyView(title: TVBrowseCopy.nothingHere, line: nil, symbol: emptySymbol)
                } else {
                    TVLoadingView()
                }
            } else {
                // A letter's first row can be inside the window already (no read), far down a lazy list: scroll to it first,
                // then give it focus once it is laid out.
                ScrollViewReader { proxy in
                    ScrollView { rows(window.items).padding(.vertical, 40) }
                        .onChange(of: jump.focus) { _, request in
                            guard let request else { return }
                            proxy.scrollTo(request.id, anchor: .top)
                            DispatchQueue.main.async { focused.wrappedValue = request.id }
                        }
                        // A3 fix round 1 (M2): rows read above keep the row focus was on in view. Round 47 A4 (m2): only
                        // while focus is still on that row or nowhere in the list.
                        .onChange(of: window.prepended) { _, prepend in
                            guard let prepend, TVLetterJump<Item>.keepsInView(anchorId: prepend.anchorId,
                                                                              focusedId: focused.wrappedValue) else { return }
                            proxy.scrollTo(prepend.anchorId, anchor: .top)
                        }
                }
            }
        }
        // Focus reaching the window's first row reads the page above. Round 47 A4 (m1): focus landing in the list uses up
        // the letter's focus request, so a row laid out again never pulls focus back.
        .onChange(of: focused.wrappedValue) { _, id in
            jump.focusSettled(on: id)
            jump.focusMoved(to: id)
        }
    }
}

struct TVSongsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var jump: TVLetterJump<Song>?
    @State private var hasRail = false
    @FocusState private var focused: String?

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if hasRail {   // Songs in Aurral only have no seek, so no rail (D386)
                TVLetterRail { letter in Task { await jump?.pick(letter) } }
            }
            Group {
                if let jump {
                    TVLetterPaged(jump: jump, emptySymbol: "music.note", focused: $focused) { songs in
                        LazyVStack(spacing: 12) {
                            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                                TVSongRow(songs: songs, index: i)
                                    .focused($focused, equals: song.id)
                                    .onAppear {
                                        if focused == nil, jump.focus?.id == song.id { focused = song.id }   // M1: focus once laid out
                                        if i == songs.count - 1 { Task { await jump.window.loadMore() } }
                                    }
                            }
                        }
                    }
                } else {
                    TVLoadingView()
                }
            }
            .focusSection()
        }
        .padding(.horizontal, 60)
        .navigationTitle(TVBrowseCopy.songs)
        .accessibilityIdentifier("tv-songs")
        .task {
            guard jump == nil, let list = try? model.library.songsList() else { return }
            let j = TVLetterJump(list: list, kind: "songs", articles: [], name: \.title, id: \.id)
            jump = j
            hasRail = list.hasRail
            await j.window.load()
        }
        .onAppear { jump?.window.resume() }
        .onDisappear { jump?.window.suspend() }
    }
}

struct TVAlbumsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var jump: TVLetterJump<Album>?
    @FocusState private var focused: String?

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if jump != nil {
                TVLetterRail { letter in Task { await jump?.pick(letter) } }
            }
            Group {
                if let jump {
                    TVLetterPaged(jump: jump, emptySymbol: "square.stack", focused: $focused) { albums in
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(240), spacing: 40), count: 6),
                                  alignment: .leading, spacing: 48) {
                            ForEach(Array(albums.enumerated()), id: \.element.id) { i, album in
                                TVAlbumCard(album: album, size: 240)
                                    .focused($focused, equals: album.id)
                                    .onAppear {
                                        if focused == nil, jump.focus?.id == album.id { focused = album.id }   // M1: focus once laid out
                                        if i == albums.count - 1 { Task { await jump.window.loadMore() } }
                                    }
                            }
                        }
                    }
                } else {
                    TVLoadingView()
                }
            }
            .focusSection()
        }
        .padding(.horizontal, 60)
        .navigationTitle(TVBrowseCopy.albums)
        .accessibilityIdentifier("tv-albums")
        .task {
            guard jump == nil, let list = try? model.library.albumsList() else { return }
            let j = TVLetterJump(list: list, kind: "albums", articles: LetterIndex.navidromeArticles, name: \.name, id: \.id)
            jump = j
            await j.window.load()
        }
        .onAppear { jump?.window.resume() }
        .onDisappear { jump?.window.suspend() }
    }
}

struct TVArtistsScreen: View {
    @Environment(TVModel.self) private var model
    @FocusState private var focused: String?
    /// A3 fix round 1 (M1): the artist a letter asked for; it takes focus when its card appears (and at once if it's there).
    @State private var wanted: String?

    var body: some View {
        TVLoaded(load: { try await model.library.artists().uniqued(by: \.id) }) { artists in
            // Round 47 A3 (D730): the grid stays whole; a letter scrolls to its first artist and gives it focus.
            ScrollViewReader { proxy in
                HStack(alignment: .top, spacing: 24) {
                    TVLetterRail { letter in
                        guard let id = TVLetterRule.artistFocus(letter, in: artists, name: { $0.name })?.id else { return }
                        wanted = id
                        proxy.scrollTo(id, anchor: .top)
                        DispatchQueue.main.async { focused = id }
                    }
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(220), spacing: 40), count: 7),
                                  alignment: .leading, spacing: 48) {
                            ForEach(artists, id: \.id) { artist in
                                TVArtistCard(artist: artist).focused($focused, equals: artist.id).id(artist.id)
                                    .onAppear { if wanted == artist.id { focused = artist.id } }
                            }
                        }
                        .padding(.vertical, 40)
                    }
                    // Round 47 A4 (A3 re-review m3): one watcher for the grid, not one per card.
                    .onChange(of: focused) { _, now in if now == wanted { wanted = nil } }
                    .focusSection()
                }
                .padding(.horizontal, 60)
            }
        }
        .navigationTitle(TVBrowseCopy.artists)
        .accessibilityIdentifier("tv-artists")
    }
}
