import DesignSystem
import MagpieCore
import NavidromeKit
import Observation
import Playback
import SwiftUI

// Round 11 R12: swipe actions on song and collection rows, the notice that confirms them, the collection popup
// ("In order" / "Shuffled") and "Ask before replacing the queue". CarPlay plays through the player directly, so none
// of this reaches the car (D12).

/// Where a swipe puts songs in the queue.
enum QueuePlacement: Equatable { case next, end }

/// An album, playlist or artist a row stands for.
enum CollectionRef: Hashable {
    case album(String)
    case playlist(String)
    case artist(String)
    /// A playlist or an artist as downloaded (Library › Downloads): only their songs on the phone.
    case downloadedPlaylist(String)
    case downloadedArtist(String)
}

// Round 41 A4 (D619): the playlist a queue starts from, for keep playing.
extension CollectionRef {
    var playlistId: String? {
        switch self {
        case .playlist(let id), .downloadedPlaylist(let id): id
        case .album, .artist, .downloadedArtist: nil
        }
    }
}

/// Round 41 A4 fix round 1 (I2, I3; D619): where the songs put in the queue come from, for keep playing; it counts only for
/// the songs that start a queue. A page sets it once for its rows' menus and swipes (`\.queueOrigin`).
struct QueueOrigin: Equatable {
    var playlistId: String?
    /// The list came through Aurral, whatever its songs are.
    var fromAurral = false

    static let discover = QueueOrigin(fromAurral: true)
    static func playlist(_ id: String) -> QueueOrigin { QueueOrigin(playlistId: id) }
}

extension EnvironmentValues {
    @Entry var queueOrigin: QueueOrigin? = nil
}

extension RecentPlay {
    var playlistId: String? { kind == .playlist ? itemId : nil }
}

enum QueueCopy {
    static let playingNext = "Playing next"
    static let addedToQueue = "Added to queue"
    static let replaceTitle = "Replace your queue?"
    static let replace = "Replace"
    static let playNext = "Play next"
    static let addToQueue = "Add to queue"
    static let inOrder = "In order"
    static let shuffled = "Shuffled"
    static let couldntLoad = "Couldn't get those songs. Try again in a moment."
    /// Offline, an album or playlist with nothing on the phone (polish).
    static let nothingDownloaded = "Nothing downloaded"

    /// "Your queue has 12 songs."
    static func replaceMessage(_ count: Int) -> String { "Your queue has \(count) songs." }

    static func toast(_ placement: QueuePlacement) -> String { placement == .next ? playingNext : addedToQueue }

    /// The popup's title for a collection swipe.
    static func collectionTitle(_ placement: QueuePlacement) -> String { placement == .next ? "Play next" : "Add to queue" }

    /// A swipe action's button and picker title (sentence case, the glossary's words).
    static func title(_ action: SwipeAction, favourite: Bool = false) -> String {
        switch action {
        case .playNext: "Play next"
        case .addToQueue: "Add to queue"
        case .addToPlaylist: "Add to playlist…"
        case .download: "Download"
        case .favourite: favourite ? "Unfavourite" : "Favourite"
        case .none: "None"
        }
    }

    static func symbol(_ action: SwipeAction, favourite: Bool = false) -> String {
        switch action {
        case .playNext: "text.line.first.and.arrowtriangle.forward"
        case .addToQueue: "text.line.last.and.arrowtriangle.forward"
        case .addToPlaylist: "text.badge.plus"
        case .download: "arrow.down.to.line"
        case .favourite: favourite ? "star.slash" : "star"
        case .none: "nosign"
        }
    }
}

/// Which buttons a row's swipes show, and whether a full swipe fires the outermost one (R12, appraisal §4: a
/// destructive action keeps its trailing place, both stay on that edge, and that edge never full-swipes).
struct SwipeLayout: Equatable {
    enum Item: Equatable {
        case action(SwipeAction)
        /// The row's own destructive action (Remove from playlist, Remove download, Not for me).
        case destructive(String)
    }

    /// Outermost first.
    var leading: [Item]
    var trailing: [Item]
    var leadingFullSwipe: Bool
    var trailingFullSwipe: Bool

    static func song(right: SwipeAction, left: SwipeAction, destructive: String? = nil) -> SwipeLayout {
        SwipeLayout(leading: right == .none ? [] : [.action(right)],
                    trailing: (destructive.map { [Item.destructive($0)] } ?? []) + (left == .none ? [] : [.action(left)]),
                    leadingFullSwipe: true, trailingFullSwipe: destructive == nil)
    }

    /// Albums, playlists and artists: right = Add to queue, left = Play next, then the In order / Shuffled popup.
    static let collection = SwipeLayout(leading: [.action(.addToQueue)], trailing: [.action(.playNext)],
                                        leadingFullSwipe: true, trailingFullSwipe: true)
}

/// The R12 state screens share: the queue-replace question and the collection popup. One object, so `AppModel`
/// holds a single property for it. Confirmations ("Playing next") are the library's notices and Add to playlist is
/// the library's sheet (`LibraryEdits`, one presenter for both).
@MainActor @Observable final class QueueActions {
    /// Tapping to play would replace a queue of `queueCount` songs.
    struct PendingReplace: Identifiable {
        let id = UUID()
        let songs: [Song]
        /// Round 42 (D631): nil is a Play button (no chosen song); `shuffle` keeps a Shuffle button's kind of play.
        let startAt: Int?
        var shuffle: PlayShuffle = .remembered
        let queueCount: Int
        /// Round 30 A (D401): the page's tap these songs came from, armed when the answer queues them.
        var quickAccess: RecentPlay? = nil
        /// Round 41 A4 (D619): whose list they came from.
        var origin: QueueOrigin? = nil
    }

    /// A collection swiped: asks In order or Shuffled.
    struct PendingCollection: Identifiable {
        let id = UUID()
        let collection: CollectionRef
        let placement: QueuePlacement
    }

    var pendingReplace: PendingReplace?
    var pendingCollection: PendingCollection?
}

extension AppModel {
    /// The songs in the queue now: what's played, the current song, Up next and the rest.
    var queuedSongCount: Int { player.queue.main.count + player.queue.upNext.count }

    /// Tap to play (R12): replaces the queue, unless "Ask before replacing the queue" is on and the queue holds more
    /// than one song; then it asks first (Replace / Play next / Cancel).
    /// Round 42 (D630, D631): `startAt` nil is a Play button, and `.once` a Shuffle button; the Player applies the
    /// remembered Shuffle (and this one's choice) once, so there is no second shuffle here.
    func play(_ songs: [Song], startAt: Int?, shuffle: PlayShuffle = .remembered, from: QueueOrigin? = nil) {
        let quickAccess = takeQuickAccessPlay()   // Round 30 A (D401): consumed whatever happens next
        let origin = from ?? quickAccess?.playlistId.map(QueueOrigin.playlist)   // Round 41 A4 (D619)
        guard !songs.isEmpty else { return }
        if preferences.playback.askBeforeReplacingQueue, queuedSongCount > 1 {
            queueActions.pendingReplace = .init(songs: songs, startAt: startAt, shuffle: shuffle,
                                                queueCount: queuedSongCount, quickAccess: quickAccess,
                                                origin: origin)
            return
        }
        player.play(songs, startAt: startAt, shuffle: shuffle)
        armQuickAccess(quickAccess, songs: songs)
        keepPlaying.noteStarted(from: origin, model: self)   // Round 41 A4 (D619)
    }

    func shuffle(_ songs: [Song]) {
        play(songs, startAt: nil, shuffle: .once)
    }

    /// Round 41 A4 (ruling, 2026-12-18; D619): a play from a Discover page (Trending, a chart, a genre chart, an editorial
    /// list, an Aurral playlist's page): its list came through Aurral, so keep playing leaves the queue alone, also when
    /// every song is the user's own file.
    func playFromDiscover(_ songs: [Song], startAt: Int?, shuffle: PlayShuffle = .remembered) {
        play(songs, startAt: startAt, shuffle: shuffle, from: .discover)
    }

    enum ReplaceChoice { case replace, playNext }

    /// The answer to "Replace your queue?". Play next puts the tapped song and what follows it ahead of the rest.
    func answer(_ pending: QueueActions.PendingReplace, _ choice: ReplaceChoice) {
        queueActions.pendingReplace = nil
        switch choice {
        case .replace:
            player.play(pending.songs, startAt: pending.startAt, shuffle: pending.shuffle)
            armQuickAccess(pending.quickAccess, songs: pending.songs)   // Round 30 A (D401)
            keepPlaying.noteStarted(from: pending.origin, model: self)   // Round 41 A4 (D619)
        case .playNext:
            let from = min(max(pending.startAt ?? 0, 0), pending.songs.count - 1)
            // Round 42 (D631): a Shuffle button's Play next still puts them in shuffled order.
            let rest = Array(pending.songs[from...])
            let placed = pending.shuffle == .once ? rest.shuffled() : rest
            place(placed, .next)
            armQuickAccess(pending.quickAccess, songs: placed)   // Round 30 A (D401)
        }
    }

    /// Play next or Add to queue, with the toast.
    func place(_ songs: [Song], _ placement: QueuePlacement, from: QueueOrigin? = nil) {
        guard !songs.isEmpty else { return }
        let startsQueue = player.queue.current == nil
        placement == .next ? player.playNext(songs) : player.addToEnd(songs)
        keepPlaying.noteAdded(songs, atEnd: placement == .end, model: self)   // Round 41 A4 (D616): the user's songs first
        if startsQueue, let from { keepPlaying.noteStarted(from: from, model: self) }   // fix round 1 (I2): the queue is the page's
        libraryEdits.notify(QueueCopy.toast(placement),
                          symbol: QueueCopy.symbol(placement == .next ? .playNext : .addToQueue), shown: LibraryNotice.quick)
    }

    /// A song row's swipe.
    func performSwipe(_ action: SwipeAction, on song: Song, from: QueueOrigin? = nil) {
        switch action {
        case .playNext: place([song], .next, from: from)
        case .addToQueue: place([song], .end, from: from)
        case .addToPlaylist: askToAddToPlaylist([song.id])
        case .download:
            download([song], reason: .song)
            libraryEdits.notify("Downloading", symbol: "arrow.down.to.line")
        case .favourite:
            let on = !isFavourite(.song(song.id))
            Task {
                await setFavourite(.song(song.id), on)
                // Confirmed only once it took (a refusal says so through the favourites' own notice).
                if isFavourite(.song(song.id)) == on {
                    libraryEdits.notify(on ? "Added to favourites" : "Removed from favourites", symbol: on ? "star.fill" : "star")
                }
            }
        case .none: break
        }
    }

    /// The songs of a collection, in order (an artist: every album in the artist page's order). Offline, or for a
    /// downloaded playlist, what's on the phone.
    func songs(of collection: CollectionRef) async throws -> [Song] {
        let local: Bool = switch collection {
        case .album(let id), .artist(let id): isOffline || OfflineCatalog.isLocalId(id)
        case .playlist: isOffline
        case .downloadedPlaylist, .downloadedArtist: true
        }
        if local {
            let catalog = await offlineCatalog
            switch collection {
            case .album(let id): return catalog.album(id: id)?.songs ?? []
            case .artist(let id), .downloadedArtist(let id): return catalog.albums(byArtist: id).flatMap { $0.songs ?? [] }
            case .downloadedPlaylist(let id): return catalog.songs(inPlaylist: id)
            // Round 28 O3 fix round 1 (review I3, design H4): offline, a playlist's songs on the phone wherever the phone
            // has it: downloaded or recorded (Q3), else a flow on the phone (D335).
            case .playlist(let id):
                if let page = catalog.playlistPage(id: id) { return page.songs }
                return await offlineFlowPage(id: id)?.songs ?? []
            }
        }
        switch collection {
        case .album(let id): return try await request { try await $0.album(id: id).songs ?? [] }
        case .playlist(let id) where isDiscoverPlaylist(id: id): return try await discoverPage(playlistId: id).songs   // Y6
        case .playlist(let id), .downloadedPlaylist(let id): return try await request { try await $0.playlist(id: id).1 }
        case .downloadedArtist: return []   // read above
        case .artist(let id):
            return try await request { client in
                let ids = try await client.artist(id: id).1.map(\.id)
                // B1 fix round (D120): answers by album id, never by position.
                let byId = try await KeyedGather.values(ids) { id in try await client.album(id: id).songs ?? [] }
                return ids.flatMap { byId[$0] ?? [] }
            }
        }
    }

    /// The collection popup's answer: the collection's songs, in order or shuffled, next or at the end.
    func queue(_ collection: CollectionRef, _ placement: QueuePlacement, shuffled: Bool) async {
        do {
            let songs = try await songs(of: collection)
            guard !songs.isEmpty else { return }
            place(shuffled ? songs.shuffled() : songs, placement, from: collection.playlistId.map(QueueOrigin.playlist))
        } catch {
            libraryEdits.notify(QueueCopy.couldntLoad, symbol: "exclamationmark.triangle")
        }
    }
}

// MARK: - Rows

/// A row's own destructive swipe (it keeps its trailing place; R12).
struct RowDestructiveAction {
    let title: String
    let symbol: String
    let action: () -> Void
}

/// Whether the row sits in a `List` (the system's swipe actions) or a scroll view's stack (Magpie's own swipe, with
/// the same buttons, full swipe and VoiceOver actions).
enum SwipeHost { case list, stack }

extension View {
    /// R12 on a song row: the user's swipe right and swipe left actions, plus the row's own destructive one if any.
    /// Round 28 O3 fix round 2 (m5): `serverActions` false on the phone's pages (no Favourite or Add to playlist).
    func songSwipeActions(_ song: Song, in host: SwipeHost, destructive: RowDestructiveAction? = nil,
                          serverActions: Bool = true) -> some View {
        modifier(SongSwipeModifier(song: song, host: host, destructive: destructive, serverActions: serverActions))
    }

    /// R12 on an album, playlist or artist list row: right = Add to queue, left = Play next, then In order or Shuffled.
    func collectionSwipeActions(_ collection: CollectionRef, in host: SwipeHost) -> some View {
        modifier(CollectionSwipeModifier(collection: collection, host: host))
    }

    /// Shows R12's replace question and collection popup. Once, at the root.
    func queueActionsPresenter() -> some View { modifier(QueueActionsPresenter()) }
}

/// One swipe button as drawn.
struct SwipeButtonModel: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void
}

/// Round 28 O3 fix round 2 (m5, ruled with design M10): on the phone's pages (offline, or the phone's copy of a failed
/// read) a row's swipes carry no Favourite or Add to playlist (they need the server); the owner's other choices stay.
enum SongSwipe {
    static func action(_ action: SwipeAction, serverActions: Bool) -> SwipeAction {
        guard !serverActions, action == .favourite || action == .addToPlaylist else { return action }
        return .none
    }
}

private struct SongSwipeModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.queueOrigin) private var origin
    let song: Song
    let host: SwipeHost
    let destructive: RowDestructiveAction?
    var serverActions = true

    /// Round 30 C fix round 3 (R1, D413): no Download swipe while downloads can't start (no dead buttons).
    private var swipePreferences: PlaybackPreferences {
        var prefs = model.preferences.playback
        if model.downloadsUnavailable {
            if prefs.swipeRight == .download { prefs.swipeRight = .none }
            if prefs.swipeLeft == .download { prefs.swipeLeft = .none }
        }
        return prefs
    }

    func body(content: Content) -> some View {
        let prefs = swipePreferences
        let layout = SwipeLayout.song(right: SongSwipe.action(prefs.swipeRight, serverActions: serverActions),
                                      left: SongSwipe.action(prefs.swipeLeft, serverActions: serverActions),
                                      destructive: destructive?.title)
        content.modifier(SwipeRenderer(leading: layout.leading.map(button), trailing: layout.trailing.map(button),
                                       leadingFull: layout.leadingFullSwipe, trailingFull: layout.trailingFullSwipe,
                                       host: host))
    }

    private func button(_ item: SwipeLayout.Item) -> SwipeButtonModel {
        switch item {
        case .destructive(let title):
            return SwipeButtonModel(id: title, title: title, symbol: destructive?.symbol ?? "trash", tint: .red) {
                destructive?.action()
            }
        case .action(let action):
            let favourite = action == .favourite && model.isFavourite(.song(song.id))
            return SwipeButtonModel(id: QueueCopy.title(action), title: QueueCopy.title(action, favourite: favourite),
                                    symbol: QueueCopy.symbol(action, favourite: favourite), tint: Self.tint(action)) {
                model.performSwipe(action, on: song, from: origin)
            }
        }
    }

    static func tint(_ action: SwipeAction) -> Color {
        switch action {
        case .playNext: .indigo
        case .addToQueue: .orange
        case .addToPlaylist: .teal
        case .download: .blue
        case .favourite: .yellow
        case .none: .gray
        }
    }
}

private struct CollectionSwipeModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let collection: CollectionRef
    let host: SwipeHost

    func body(content: Content) -> some View {
        let layout = SwipeLayout.collection
        content.modifier(SwipeRenderer(leading: layout.leading.map(button), trailing: layout.trailing.map(button),
                                       leadingFull: layout.leadingFullSwipe, trailingFull: layout.trailingFullSwipe,
                                       host: host))
    }

    private func button(_ item: SwipeLayout.Item) -> SwipeButtonModel {
        guard case .action(let action) = item else { preconditionFailure("collections have no destructive swipe") }
        let placement: QueuePlacement = action == .playNext ? .next : .end
        return SwipeButtonModel(id: QueueCopy.title(action), title: QueueCopy.title(action), symbol: QueueCopy.symbol(action),
                                tint: SongSwipeModifier.tint(action)) {
            model.askToQueue(collection, placement)
        }
    }
}

/// Draws the swipes: the system's in a `List`, Magpie's own in a stack. Either way VoiceOver gets each as an action.
private struct SwipeRenderer: ViewModifier {
    let leading: [SwipeButtonModel]
    let trailing: [SwipeButtonModel]
    let leadingFull: Bool
    let trailingFull: Bool
    let host: SwipeHost

    func body(content: Content) -> some View {
        switch host {
        case .list:
            content
                .swipeActions(edge: .leading, allowsFullSwipe: leadingFull) {
                    ForEach(leading) { b in Button(b.title, systemImage: b.symbol, action: b.action).tint(b.tint) }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: trailingFull) {
                    ForEach(trailing) { b in Button(b.title, systemImage: b.symbol, action: b.action).tint(b.tint) }
                }
        case .stack:
            content
                .modifier(StackSwipe(leading: leading, trailing: trailing, leadingFull: leadingFull, trailingFull: trailingFull))
                .accessibilityActions {
                    ForEach(leading + trailing) { b in Button(b.title, action: b.action) }
                }
        }
    }
}

// MARK: - Presenter

/// Round 32 I3 (D493): in the window that asked only (`AppWindows`; one window: as before).
private struct QueueActionsPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.appWindow) private var window
    func body(content: Content) -> some View {
        let actions = model.queueActions
        let windows = model.windows
        content
            .confirmationDialog(QueueCopy.replaceTitle,
                                isPresented: windows.isPresented("pendingReplace", { actions.pendingReplace },
                                                                 identity: { AnyHashable($0.id) }, in: window) {
                                    actions.pendingReplace = nil
                                },
                                titleVisibility: .visible, presenting: actions.pendingReplace) { pending in
                Button(QueueCopy.replace, role: .destructive) { model.answer(pending, .replace) }
                Button(QueueCopy.playNext) { model.answer(pending, .playNext) }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(QueueCopy.replaceMessage(pending.queueCount))
            }
            .confirmationDialog(actions.pendingCollection.map { QueueCopy.collectionTitle($0.placement) } ?? "",
                                isPresented: windows.isPresented("pendingCollection", { actions.pendingCollection },
                                                                 identity: { AnyHashable($0.id) }, in: window) {
                                    actions.pendingCollection = nil
                                },
                                titleVisibility: .visible, presenting: actions.pendingCollection) { pending in
                Button(QueueCopy.inOrder) { Task { await model.queue(pending.collection, pending.placement, shuffled: false) } }
                Button(QueueCopy.shuffled) { Task { await model.queue(pending.collection, pending.placement, shuffled: true) } }
                Button("Cancel", role: .cancel) {}
            }
    }
}
