import DesignSystem
import MagpieCore
import Requests
import SwiftUI

/// Library › Finds (Task 6.2a): New finds (here, not played yet), the other finds with their days left, and
/// finds still on their way. Every find is a round record with a text status, a symbol (D3) and the "Sample"
/// hallmark. Tapping a find plays it; finds are never scrobbled (D29). Keep (Task 6.2b) moves it into the
/// library and says how it went; after a move, "Kept. Add more from <artist>?" follows (D5, R20: the Add sheet). Not for me (Task 6.2c, a
/// swipe, the context menu or the VoiceOver action) asks first, saying whether the files can come back, then lets
/// the find's release go.
struct FindsView: View {
    @Environment(AppModel.self) private var model
    /// Finds a Keep is running for: their row offers no second Keep meanwhile.
    @State private var keeping: Set<RequestID> = []
    @State private var keepMessage: String?
    /// D5 + R20: a Keep moved the find into the library; "Kept. Add more from <artist>?" follows (the Add sheet).
    @State private var addingMore: AddFlowRequest?
    /// Finds a Not for me is asking about or running for: their row offers no second one meanwhile.
    @State private var lettingGo: Set<RequestID> = []
    @State private var asking: NotForMeConfirm?
    /// Round 18: songs whose request is being put back before their Not for me is asked.
    @State private var recovering: Set<String> = []
    /// Round 15 C3 (D147): the library trial whose Not for me is being confirmed, and the ones under way.
    @State private var rejectingTrial: MagpieRequest?
    @State private var trialsBusy: Set<RequestID> = []
    private let themed = Themed()

    var body: some View {
        let shelf = model.findsShelf()
        List {
            // Round 18 (owner): finds as they were asked for: songs, and albums (Try this album) as one row each.
            section("New songs", shelf.newSongs, all: shelf)
            section("Songs", shelf.songs, all: shelf)
            if !shelf.albums.isEmpty {
                Section {
                    ForEach(shelf.albums) { album in albumRow(album, all: shelf) }
                } header: {
                    header("Albums")
                }
            }
            if !shelf.onTheirWay.isEmpty {
                Section {
                    ForEach(shelf.onTheirWay.reversed()) { request in
                        NavigationLink(value: Route.request(request.id)) {
                            RequestRow(request: request, context: model.waitContext)
                        }
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    header("On their way")
                }
            }
            // Round 15 C3 (D147): releases of library artists on trial, with Keep and Not for me.
            if !model.libraryTrials.isEmpty {
                Section {
                    ForEach(model.libraryTrials) { request in trialRow(request) }
                } header: {
                    header(LibraryFindsCopy.onTrialHeader)
                }
            }
            // Round 15 C3 (D138): what Not for me took out of your playlists, the latest few.
            let letGo = model.letGo.history.prefix(5)
            if !letGo.isEmpty {
                Section {
                    ForEach(Array(letGo)) { job in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(job.title).font(.body).foregroundStyle(themed.palette.inkColor)
                            Text(FindCleanupCopy.historyLine(job)).font(.footnote).foregroundStyle(themed.palette.ink2Color)
                            if let at = job.finishedAt {
                                Text(at, format: .relative(presentation: .named)).font(.caption).foregroundStyle(themed.palette.ink2Color)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("finds-let-go-\(job.title)")
                    }
                } header: {
                    header(FindCleanupCopy.recentlyLetGo)
                }
            }
        }
        .listStyle(.plain)
        // Over the list, not a row in it, so no separators frame it (final fix 2 B-M10, as Requests).
        .overlay {
            if shelf.isEmpty, model.letGo.history.isEmpty, model.libraryTrials.isEmpty {
                ContentUnavailableView("No finds yet", systemImage: "record.circle",
                                       description: Text("New artists you try land here first, so you can try them before they join your library. Songs by artists you have go straight into your library."))
                    .accessibilityIdentifier("finds-empty")
            }
        }
        .navigationTitle("Finds")
        .magpieScreen()
        .cleanUpMenu("finds-more", variants: [.requestsAndFinds])   // Round 30 E (D420)
        .refreshable { await model.refreshFinds() }
        .task { await model.refreshFinds() }
        .addFlow($addingMore) { keepMessage = $0.message }
        .alert(keepMessage ?? "", isPresented: Binding(get: { keepMessage != nil }, set: { if !$0 { keepMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog(NotForMeCopy.confirmTitle, isPresented: Binding(get: { asking != nil }, set: { shown in
            if !shown, let confirm = asking {
                asking = nil
                lettingGo.remove(confirm.request)
            }
        }), titleVisibility: .visible, presenting: asking) { confirm in
            Button(NotForMeCopy.action, role: .destructive) { letGo(confirm) }
            Button("Cancel", role: .cancel) {}
        } message: { confirm in
            Text(confirm.message)
        }
        .confirmationDialog(LibraryFindsCopy.rejectTitle, isPresented: Binding(get: { rejectingTrial != nil },
                                                                                set: { if !$0 { rejectingTrial = nil } }),
                            titleVisibility: .visible, presenting: rejectingTrial) { request in
            Button(NotForMeCopy.action, role: .destructive) { trialAction(request) { await model.rejectLibraryTrial(request) } }
                .accessibilityIdentifier("trial-reject-confirm")
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(LibraryFindsCopy.rejectMessage)
        }
    }

    /// A library trial: its song, "On trial · until <date>", Keep and Not for me (the same words as a find's).
    private func trialRow(_ request: MagpieRequest) -> some View {
        let song = model.trialSong(request)
        let busy = trialsBusy.contains(request.id)
        return VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            Text(song.title).font(.body).foregroundStyle(themed.palette.inkColor)
                .accessibilityIdentifier("finds-trial-\(song.title)")
            Text(song.artist).font(.subheadline).foregroundStyle(themed.palette.ink2Color)
            Text(LibraryFindsCopy.status(.onTrial, removeOn: model.trialEnds(request)))
                .font(.footnote).foregroundStyle(themed.palette.ink2Color)
            HStack(spacing: Tokens.Spacing.m) {
                Button(LibraryFindsCopy.keep) { trialAction(request) { await model.keepLibraryTrial(request) } }
                    .buttonStyle(.bordered).disabled(busy)
                    .accessibilityIdentifier("trial-keep")
                Button(NotForMeCopy.action, role: .destructive) { rejectingTrial = request }
                    .buttonStyle(.bordered).disabled(busy)
                    .accessibilityIdentifier("trial-reject")
            }
        }
        .padding(.vertical, Tokens.Spacing.xs)
        .listRowBackground(Color.clear)
    }

    private func trialAction(_ request: MagpieRequest, _ run: @escaping () async -> String) {
        rejectingTrial = nil
        trialsBusy.insert(request.id)
        Task {
            keepMessage = await run()
            trialsBusy.remove(request.id)
        }
    }

    /// Round 18: an album asked for with Try this album: its cover, title, artist and songs; tap to open its songs (each
    /// plays from there). Not for me lets the whole album go, as on any of its songs.
    private func albumRow(_ album: FindsShelf.AlbumGroup, all: FindsShelf) -> some View {
        DisclosureGroup {
            ForEach(album.items) { item in
                Artwork(item.song.coverArtId, side: 40) {
                    SongRow(song: item.song, state: item.state, artwork: $0, quality: item.quality, onKeep: keepAction(item))
                }
                .onTapGesture { play(item, in: all) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { play(item, in: all) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("find-\(item.song.title)")
            }
        } label: {
            HStack(spacing: Tokens.Spacing.m) {
                Artwork(album.coverArtId, side: 48) { SleeveArt(image: $0, side: 48) }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.title).font(.body).foregroundStyle(themed.palette.inkColor).lineLimit(2)
                    Text(album.artist).font(.subheadline).foregroundStyle(themed.palette.ink2Color).lineLimit(1)
                    Text(FindsAlbumCopy.status(album)).font(.caption).foregroundStyle(themed.palette.accentInkColor)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .modifier(NotForMeAlbumActions(action: album.items.first.flatMap(notForMeAction)))
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("finds-album-\(album.title)")
    }

    @ViewBuilder private func section(_ title: String, _ items: [FindsShelf.Item], all: FindsShelf) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    // Not a Button: the row's own Keep button must take its taps. Tap (or VoiceOver's default
                    // action) plays; Keep is the row's named action.
                    Artwork(item.song.coverArtId, side: 48) {
                        SongRow(song: item.song, state: item.state, artwork: $0, quality: item.quality,
                                onKeep: keepAction(item))
                    }
                    .onTapGesture { play(item, in: all) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { play(item, in: all) }
                    .modifier(NotForMeActions(song: item.song, action: notForMeAction(item)))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("find-\(item.song.title)")
                }
            } header: {
                header(title)
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).magpieDisplay(.title3).foregroundStyle(themed.palette.inkColor)
            .textCase(nil).accessibilityAddTraits(.isHeader)
    }

    /// Keep, when the find has a ready request and no Keep is running for it (else the row offers none).
    private func keepAction(_ item: FindsShelf.Item) -> (() -> Void)? {
        guard let id = item.keepRequest, !keeping.contains(id), !lettingGo.contains(id),
              !model.newMusic.keepsRunning.contains(id) else { return nil }
        return {
            keeping.insert(id)
            Task {
                let reply = await model.keep(id)
                if reply.bringsInMore {
                    addingMore = model.afterKeepRequest(id, artist: item.song.artist, kept: reply.message)
                } else {
                    keepMessage = reply.message
                }
                keeping.remove(id)
            }
        }
    }

    /// Not for me, when the find has a ready request it can go through and nothing is running for it. Asks the
    /// runner first (a fresh read, nothing written) so the sheet can say whether the files can come back.
    /// Round 18: a find no request is on any more puts its request back first (`notForMeAsk(recovering:)`).
    private func notForMeAction(_ item: FindsShelf.Item) -> (() -> Void)? {
        guard !recovering.contains(item.song.id) else { return nil }
        guard let id = item.notForMeRequest else {
            guard item.needsRecovery else { return nil }
            return {
                recovering.insert(item.song.id)
                Task {
                    switch await model.notForMeAsk(recovering: item.song) {
                    case .confirm(let confirm):
                        lettingGo.insert(confirm.request)
                        asking = confirm
                    case .message(let text): keepMessage = text
                    }
                    recovering.remove(item.song.id)
                }
            }
        }
        guard !lettingGo.contains(id), !keeping.contains(id) else { return nil }
        return {
            lettingGo.insert(id)
            Task {
                switch await model.notForMeAsk(id) {
                case .confirm(let confirm): asking = confirm
                case .message(let text):
                    keepMessage = text
                    lettingGo.remove(id)
                }
            }
        }
    }

    private func letGo(_ confirm: NotForMeConfirm) {
        asking = nil
        lettingGo.insert(confirm.request)   // however the dialog's dismissal was ordered
        Task {
            keepMessage = await model.notForMe(confirm)
            lettingGo.remove(confirm.request)
        }
    }

    /// Plays the shelf from this find: new finds first, then the rest.
    private func play(_ item: FindsShelf.Item, in shelf: FindsShelf) {
        let songs = (shelf.newFinds + shelf.finds).map(\.song)
        guard let index = songs.firstIndex(of: item.song) else { return }
        model.play(songs, startAt: index)
    }
}

/// Not for me on a find row: a trailing swipe, the context menu and a named VoiceOver action (no extra swipe stop).
/// R12: the row's swipe actions come with it; Not for me keeps the trailing edge's outer place, never on a full swipe.
private struct NotForMeActions: ViewModifier {
    let song: Song
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content
                .songSwipeActions(song, in: .list,
                                  destructive: RowDestructiveAction(title: NotForMeCopy.action, symbol: "hand.thumbsdown", action: action))
                .contextMenu {
                    Button(NotForMeCopy.action, systemImage: "hand.thumbsdown", role: .destructive, action: action)
                }
                .accessibilityAction(named: NotForMeCopy.action, action)
        } else {
            content.songSwipeActions(song, in: .list)
        }
    }
}

/// Round 18: an album find's line under its title.
enum FindsAlbumCopy {
    static func status(_ album: FindsShelf.AlbumGroup) -> String {
        let songs = album.items.count == 1 ? "1 song" : "\(album.items.count) songs"
        return album.isNew ? "\(songs) · New" : "\(songs) · \(album.daysLeft == 1 ? "1 day" : "\(album.daysLeft) days") left"
    }
}

/// Not for me on an album find: a trailing swipe, the context menu and a named VoiceOver action.
private struct NotForMeAlbumActions: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(NotForMeCopy.action, systemImage: "hand.thumbsdown", role: .destructive, action: action)
                }
                .contextMenu {
                    Button(NotForMeCopy.action, systemImage: "hand.thumbsdown", role: .destructive, action: action)
                }
                .accessibilityAction(named: NotForMeCopy.action, action)
        } else {
            content
        }
    }
}
