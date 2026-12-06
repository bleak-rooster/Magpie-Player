import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Artists, Albums and Songs with a letter rail (plan §5.6; D469). The rail is its own
/// focus section on the left (swipe left reaches it); Select on a letter jumps there. Songs and Albums are paged by
/// the server and jump with the phone's server-order seek (`TVLetterList`); Artists come whole and jump within the list.
struct TVLetterRail: View {
    let pick: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(LetterIndex.letters, id: \.self) { letter in
                    Button { pick(letter) } label: {
                        Text(letter).font(.caption.weight(.semibold)).frame(width: 60, height: 36)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(letter == "#" ? "Numbers and symbols" : letter)
                    .accessibilityIdentifier("tv-rail-\(letter)")
                }
            }
        }
        .frame(width: 90)
        .focusSection()
    }
}

/// A server-paged list from one offset on: the rail's jump replaces the window; reaching the end reads the next page.
@MainActor @Observable
final class TVPagedWindow<Item: Sendable> {
    private(set) var items: [Item] = []
    private(set) var failed = false
    private(set) var loading = false
    private var next = 0
    private var end = false
    private var jumps = 0
    let list: TVLetterList<Item>

    init(_ list: TVLetterList<Item>) { self.list = list }

    func start(at offset: Int = 0) async {
        jumps += 1
        let jump = jumps
        loading = true
        failed = false
        do {
            let page = try await list.page(offset)
            guard jump == jumps else { return }
            items = page.items
            next = page.next
            end = page.end
        } catch {
            if jump == jumps { failed = true }
        }
        if jump == jumps { loading = false }
    }

    func more() async {
        guard !end, !loading else { return }
        let jump = jumps
        loading = true
        defer { if jump == jumps { loading = false } }
        guard let page = try? await list.page(next), jump == jumps else { return }
        items += page.items
        next = page.next
        end = page.end
    }

    func jump(to letter: String) async {
        let jump = jumps
        guard let offset = try? await list.offset(for: letter), jump == jumps else { return }
        await start(at: offset)
    }
}

struct TVSongsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var window: TVPagedWindow<Song>?
    @FocusState private var focused: String?

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if window?.list.hasRail ?? false {   // Songs in Aurral only have no seek, so no rail (D386)
                TVLetterRail { letter in Task { await window?.jump(to: letter); focused = window?.items.first?.id } }
            }
            Group {
                if let window {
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
            await w.start()
        }
    }
}

struct TVAlbumsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var window: TVPagedWindow<Album>?
    @FocusState private var focused: String?

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if window?.list.hasRail ?? false {   // Songs in Aurral only have no seek, so no rail (D386)
                TVLetterRail { letter in Task { await window?.jump(to: letter); focused = window?.items.first?.id } }
            }
            Group {
                if let window {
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
            await w.start()
        }
    }
}

struct TVArtistsScreen: View {
    @Environment(TVModel.self) private var model
    @FocusState private var focused: String?

    var body: some View {
        TVLoaded(load: { try await model.library.artists() }) { artists in
            HStack(alignment: .top, spacing: 24) {
                TVLetterRail { letter in
                    if let i = TVLetterList<Artist>.index(of: letter, in: artists.map(\.name)) { focused = artists[i].id }
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(220), spacing: 40), count: 7),
                              alignment: .leading, spacing: 48) {
                        ForEach(artists, id: \.id) { artist in
                            TVArtistCard(artist: artist).focused($focused, equals: artist.id)
                        }
                    }
                    .padding(.vertical, 40)
                }
                .focusSection()
            }
            .padding(.horizontal, 60)
        }
        .navigationTitle(TVBrowseCopy.artists)
        .accessibilityIdentifier("tv-artists")
    }
}
