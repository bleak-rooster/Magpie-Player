import MagpieCore
import Browse
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Artists, Albums and Songs with a letter rail (plan §5.6; D469). The rail is its own
/// focus section on the left (swipe left reaches it); Select on a letter jumps there. Songs and Albums are paged by
/// the server and jump with the phone's server-order seek (`TVLetterList`); Artists come whole and jump within the list.
/// Round 44 L1 (owner, 2026-12-21; D699): choosing a letter shows only that letter in the list; "Show all" at the top
/// of the rail (only while a letter is shown) and choosing the same letter again bring the whole list back. The chosen
/// letter is bold with a checkmark (never colour alone) and read as selected.
struct TVLetterRail: View {
    var selected: String?
    var clear: (() -> Void)?
    let pick: (String) -> Void
    @FocusState private var focused: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                if selected != nil, let clear {
                    // Round 44 L1 fix round 1 (M4): after Show all, focus is on the rail's first letter, not lost.
                    Button { clear(); focused = "#" } label: {
                        Text(TVLetterRule.showAll).font(.caption.weight(.semibold)).frame(width: 80, height: 36)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("tv-rail-all")
                }
                ForEach(LetterIndex.letters, id: \.self) { letter in
                    Button { pick(letter) } label: {
                        HStack(spacing: 2) {
                            if letter == selected { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
                            Text(letter).font(.caption.weight(letter == selected ? .black : .semibold))
                        }
                        .frame(width: 60, height: 36)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(TVLetterRule.label(letter))
                    .accessibilityAddTraits(letter == selected ? .isSelected : [])
                    .focused($focused, equals: letter)
                    .accessibilityIdentifier("tv-rail-\(letter)")
                }
            }
        }
        .frame(width: 90)
        .focusSection()
    }
}

/// Round 44 L1 (D699): the line above a filtered list ("Showing B"), or "No songs starting with Q" when it has nothing.
private struct TVShowing: View {
    let letter: String
    var body: some View {
        Label(TVLetterRule.showing(letter), systemImage: "line.3.horizontal.decrease")
            .font(.headline)
            .accessibilityIdentifier("tv-letter-showing")
    }
}

struct TVSongsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var window: TVPagedWindow<Song>?
    @State private var letters: TVLetterFilter<Song>?
    @FocusState private var focused: String?

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if window?.list.hasRail ?? false {   // Songs in Aurral only have no seek, so no rail (D386)
                TVLetterRail(selected: letters?.letter, clear: { letters?.showAll() }) { letter in
                    Task { await letters?.pick(letter)?.value; focused = letters?.items.first?.id }
                }
            }
            Group {
                if let letters, let letter = letters.letter {
                    VStack(alignment: .leading, spacing: 16) {
                        TVShowing(letter: letter)
                        if letters.failed {
                            TVUnreachableView { await letters.pick(letter)?.value }
                        } else if letters.isLoading {
                            TVLoadingView()
                        } else if letters.items.isEmpty {
                            TVEmptyView(title: LetterFilterCopy.empty(noun: "songs", letter: letter), line: nil, symbol: "music.note")
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 12) {
                                    let songs = letters.items
                                    ForEach(songs.indices, id: \.self) { i in
                                        TVSongRow(songs: songs, index: i)
                                            .focused($focused, equals: songs[i].id)
                                            .onAppear { if i == songs.count - 1 { Task { await letters.loadMore() } } }
                                    }
                                }
                                .padding(.vertical, 40)
                            }
                        }
                    }
                } else if let window {
                    if window.failed {
                        TVUnreachableView { await window.start() }
                    } else if window.items.isEmpty {
                        if window.loading { TVLoadingView() } else { TVEmptyView(title: TVBrowseCopy.nothingHere, line: nil, symbol: "music.note") }
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                let songs = window.items
                                ForEach(songs.indices, id: \.self) { i in
                                    TVSongRow(songs: songs, index: i)
                                        .focused($focused, equals: songs[i].id)
                                        .onAppear { if i == songs.count - 1 { Task { await window.more() } } }
                                }
                                TVMoreFailed(window: window)
                            }
                            .padding(.vertical, 40)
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
            guard window == nil, let list = try? model.library.songsList() else { return }
            let w = TVPagedWindow(list)
            window = w
            if list.hasRail {
                let l = TVLetterFilter(list: list, kind: "songs", articles: [], name: \.title, id: \.id)
                letters = l
            }
            await w.start()
            letters?.startScanning()
        }
    }
}

struct TVAlbumsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var window: TVPagedWindow<Album>?
    @State private var letters: TVLetterFilter<Album>?
    @FocusState private var focused: String?

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if window?.list.hasRail ?? false {
                TVLetterRail(selected: letters?.letter, clear: { letters?.showAll() }) { letter in
                    Task { await letters?.pick(letter)?.value; focused = letters?.items.first?.id }
                }
            }
            Group {
                if let letters, let letter = letters.letter {
                    VStack(alignment: .leading, spacing: 16) {
                        TVShowing(letter: letter)
                        if letters.failed {
                            TVUnreachableView { await letters.pick(letter)?.value }
                        } else if letters.isLoading {
                            TVLoadingView()
                        } else if letters.items.isEmpty {
                            TVEmptyView(title: LetterFilterCopy.empty(noun: "albums", letter: letter), line: nil, symbol: "square.stack")
                        } else {
                            ScrollView {
                                LazyVGrid(columns: Array(repeating: GridItem(.fixed(240), spacing: 40), count: 6),
                                          alignment: .leading, spacing: 48) {
                                    let albums = letters.items
                                    ForEach(albums.indices, id: \.self) { i in
                                        TVAlbumCard(album: albums[i], size: 240)
                                            .focused($focused, equals: albums[i].id)
                                            .onAppear { if i == albums.count - 1 { Task { await letters.loadMore() } } }
                                    }
                                }
                                .padding(.vertical, 40)
                            }
                        }
                    }
                } else if let window {
                    if window.failed {
                        TVUnreachableView { await window.start() }
                    } else if window.items.isEmpty {
                        if window.loading { TVLoadingView() } else { TVEmptyView(title: TVBrowseCopy.nothingHere, line: nil, symbol: "square.stack") }
                    } else {
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(240), spacing: 40), count: 6),
                                      alignment: .leading, spacing: 48) {
                                let albums = window.items
                                ForEach(albums.indices, id: \.self) { i in
                                    TVAlbumCard(album: albums[i], size: 240)
                                        .focused($focused, equals: albums[i].id)
                                        .onAppear { if i == albums.count - 1 { Task { await window.more() } } }
                                }
                            }
                            TVMoreFailed(window: window)
                            .padding(.vertical, 40)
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
            guard window == nil, let list = try? model.library.albumsList() else { return }
            let w = TVPagedWindow(list)
            window = w
            letters = TVLetterFilter(list: list, kind: "albums", articles: LetterIndex.navidromeArticles, name: \.name, id: \.id)
            await w.start()
            letters?.startScanning()
        }
    }
}

struct TVArtistsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var letter: String?
    @FocusState private var focused: String?

    var body: some View {
        TVLoaded(load: { try await model.library.artists().uniqued(by: \.id) }) { artists in
            // Round 44 L1 (D699): the chosen letter's artists alone; focus goes to the first.
            let shown = TVLetterRule.artists(artists, letter: letter) { $0.name }
            HStack(alignment: .top, spacing: 24) {
                TVLetterRail(selected: letter, clear: { letter = nil }) { picked in
                    letter = TVLetterRule.choice(current: letter, picked: picked)
                    focused = TVLetterRule.artists(artists, letter: letter) { $0.name }.first?.id
                }
                VStack(alignment: .leading, spacing: 16) {
                    if let letter { TVShowing(letter: letter) }
                    if let letter, shown.isEmpty {
                        TVEmptyView(title: LetterFilterCopy.empty(noun: "artists", letter: letter), line: nil, symbol: "person.2")
                    }
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(220), spacing: 40), count: 7),
                                  alignment: .leading, spacing: 48) {
                            ForEach(shown, id: \.id) { artist in
                                TVArtistCard(artist: artist).focused($focused, equals: artist.id)
                            }
                        }
                        .padding(.vertical, 40)
                    }
                }
                .focusSection()
            }
            .padding(.horizontal, 60)
        }
        .navigationTitle(TVBrowseCopy.artists)
        .accessibilityIdentifier("tv-artists")
    }
}

/// Fix round 1 (M3): a later page that couldn't be read says so at the end of the list, with Try Again.
private struct TVMoreFailed<Item: Sendable>: View {
    let window: TVPagedWindow<Item>

    var body: some View {
        if window.moreFailed {
            VStack(spacing: 16) {
                Label(TVBrowseCopy.unreachableTitle, systemImage: "wifi.exclamationmark")
                Button(TVBrowseCopy.tryAgain) { Task { await window.more() } }
                    .accessibilityIdentifier("tv-more-try-again")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }
}
