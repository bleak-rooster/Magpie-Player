#if os(iOS) && canImport(CarPlay)
import CarPlay
import MagpieCore
import MediaPlayer
import Observation
import Playback
import UIKit

/// What the CarPlay screens read from the app. The app implements it over its session (with
/// address failover) and its in-memory artwork cache.
@MainActor
public protocol CarPlayLibrary: AnyObject, Sendable, CarPlayCustomisationLibrary {
    func albumList(_ type: AlbumListType, size: Int) async throws -> [Album]
    func album(id: String) async throws -> Album
    func artists() async throws -> [Artist]
    func artist(id: String) async throws -> (Artist, [Album])
    func playlists() async throws -> [Playlist]
    func playlist(id: String) async throws -> (Playlist, [Song])
    /// The library's songs and albums for `query`, and songs from outside it.
    func search(_ query: String) async throws -> CarPlaySearchResult
    /// The cover at least `pixelSide` pixels wide (cached in memory, never on disk), or nil.
    func artwork(coverArtId: String, pixelSide: Int) async -> UIImage?
    /// The library didn't answer at all (as opposed to answering with an error).
    func isOutOfReach(_ error: Error) -> Bool
    /// T3: whether iOS's Local Network setting explains an out-of-reach library.
    var localNetwork: CPLocalNetwork { get }
    var recentSearches: [String] { get }
    func addRecentSearch(_ query: String)
    /// The search template closed: drop what was held for its results (R15: outside art goes with the search).
    func searchClosed()

    // Finds (Task 7.1d). The reads below are observable: the controller follows them with `Observations`.

    /// The phone's Finds shelf (New finds, finds with days left); nil when no Finds library is chosen.
    var findsShelf: CPFindsShelf? { get }
    /// Reads the Finds library again.
    func refreshFinds() async
    /// The song is a find that may be kept now: the phone's Finds row offers Keep for it.
    func mayKeep(songId: String) -> Bool
    /// Keeps the find's release through the phone's Keep (no Bring in more from the car, D5).
    func keep(songId: String) async -> CPKeepResult
    /// Whether a not-yet song can be tried from the car, and how.
    var tryOffer: CPTryOffer { get }
    /// "Try it next" (D6): the phone's Try; with nothing playing, a library mix seeded by the artist starts first.
    func tryNext(_ recording: ExternalRecording) async -> CPTryResult
}

/// What the car can show right now.
public enum CarPlayAvailability: Sendable, Hashable {
    /// A session is saved but the iPhone hasn't been unlocked since it restarted.
    case locked
    case notSetUp
    /// Round 29 E1 fix round 1 (design H2, D379): the library is changing where it plays from.
    case switching
    /// Signed in; `account` changes when a different server or user signs in.
    case ready(account: String)
}

/// Drives the CarPlay templates: tab roots Home · Library · the owner's third tab · Search (all `CPListTemplate`, C3,
/// D12; round 13: the third tab replaced Finds), pushed lists within the depth budget, the system search template, and
/// Now Playing (Keep for finds, Up Next).
///
/// Lists are built as value models off the main thread and applied on it. A list on screen is
/// only ever updated in place (same rows, new text/playing/artwork); a change of shape is held
/// back until the list is off screen, so browsing never jumps (Amperfy #647).
@MainActor
public final class CarPlayController: NSObject {
    let interface: any CarPlayInterface
    let library: any CarPlayLibrary
    let player: Player
    private var sessionConfiguration: CPSessionConfiguration?
    var keyboardLimited = false
    /// Round 47 (D735): the car limits lists now (`CPLimitableUserInterface.lists`); while it is set a page holds at most ten rows, buttons counted (D744, `ListCeiling`).
    var listsLimited = false

    private var availability: CarPlayAvailability?
    var tabBar: CPTabBarTemplate?
    var home: ListBinding?
    var libraryRoot: ListBinding?
    /// Round 13: the third tab, chosen in Settings › CarPlay (Playlists by default).
    var thirdRoot: ListBinding?
    var thirdTab: CarPlayTab?
    private var searchRoot: ListBinding?
    var bindings: [ObjectIdentifier: ListBinding] = [:]
    var watches: [Task<Void, Never>] = []
    /// Follows the owner's Home and Library layout for the tabs shown now (Task 22).
    var layoutWatch: Task<Void, Never>?

    private var searchResults = LatestResults<CPListItem>()
    private var searchTask: Task<Void, Never>?
    private var lastSearch = ""
    /// Artwork loading for the search template's current results.
    private var searchArtwork: ListBinding?
    /// Finds whose Keep (from Now Playing) is running, and finds kept from it, by song id.
    var keeping: Set<String> = []
    var kept: Set<String> = []
    /// Y2: songs whose favourite change from the car's star is with the server.
    var favouriting: Set<String> = []
    /// Y2 (2d): where Now Playing's album/artist button goes for the song playing, and the read that works it out.
    var nowPlayingLinks = CPNowPlayingLinks()
    var linksTask: Task<Void, Never>?
    var favouriteTask: Task<Void, Never>?   // Y2: the star's change with the server (cancelled on disconnect)
    /// The plain record shown for a not-yet row (no cover to put on its label).
    private var blankRecord: UIImage?

    /// The car's list limits now (read at runtime; tests set their own). Z3 review I2.
    /// Round 48 (D744): the ceiling pages are laid out for, `ListCeiling` over what the car reports and whether it limits lists.
    var listLimits: () -> (items: Int, sections: Int) = { (12, 12) }
    /// What the car reports for lists, before `ListCeiling` applies `.lists` (tests set their own).
    var reportedListLimits: () -> (items: Int, sections: Int) = {
        (Int(CPListTemplate.maximumItemCount), Int(CPListTemplate.maximumSectionCount))
    }
    /// R24F fix round 1 (I1): a page is being put in place of the list on screen (+Paging.swift).
    var pageInFlight = false
    /// Round 28 O4 fix round 1 (design H2): how long offline-by-itself lasts before the car's server lists go (15 s;
    /// tests their own), and the wait under way (+Customisation.swift).
    var offlinePopWait: @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(15)) }
    var offlinePopTask: Task<Void, Never>?

    /// Artwork requests in flight per list.
    private static let artworkConcurrency = 4

    public init(interfaceController: any CarPlayInterface, library: any CarPlayLibrary, player: Player) {
        self.interface = interfaceController
        self.library = library
        self.player = player
        super.init()
        interface.delegate = self
        let configuration = CPSessionConfiguration(delegate: self)
        sessionConfiguration = configuration
        keyboardLimited = configuration.limitedUserInterfaces.contains(.keyboard)
        listsLimited = configuration.limitedUserInterfaces.contains(.lists)
        installListCeiling()   // Round 48 (D744), +Limits.swift
        configureNowPlaying()
        watchPlayer()
    }

    /// Shows the tabs when ready, otherwise a list that describes why not. Rebuilds only when the
    /// availability (or the signed-in account) changes.
    public func setAvailability(_ new: CarPlayAvailability) {
        guard new != availability else { return }
        availability = new
        resetBindings()
        switch new {
        case .locked: showStateRoot(.locked)
        case .notSetUp: showStateRoot(.notSetUp)
        case .switching: showStateRoot(.switching)
        case .ready: showTabs()
        }
    }

    /// The car disconnected: stop all work.
    public func disconnect() {
        CPNowPlayingTemplate.shared.remove(self)
        offlinePopTask?.cancel()   // Round 28 O4 fix round 1
        linksTask?.cancel()
        favouriteTask?.cancel()
        watches.forEach { $0.cancel() }
        watches = []
        resetBindings()
        searchArtwork?.cancel()
        searchArtwork = nil
        searchTask?.cancel()
        library.searchClosed()
        interface.delegate = nil
        sessionConfiguration = nil
    }

    // MARK: - Roots

    private func showStateRoot(_ state: CarPlayState) {
        let template = CPListTemplate(title: "Magpie", sections: [])
        let binding = bind(template)
        apply(CarPlayRows.state(state), to: binding, placeholder: true)
        interface.setRootTemplate(template, animated: false, completion: nil)
    }

    func showTabs() {
        let homeList = tabRoot("Home", symbol: "house.fill")
        let libraryList = tabRoot("Library", symbol: "square.stack.fill")
        let searchList = tabRoot("Search", symbol: "magnifyingglass")
        // Four tabs where the car allows four (read at runtime); otherwise the third tab is the one left out.
        let tab = library.carPlayTab
        let thirdList = CPTabBarTemplate.maximumTabCount >= 4 ? tabRoot(tab.title, symbol: tab.symbol) : nil
        let tabs = CPTabBarTemplate(templates: [homeList, libraryList, thirdList, searchList].compactMap { $0 })
        tabs.delegate = self
        tabBar = tabs
        home = bind(homeList)
        libraryRoot = bind(libraryList)
        thirdRoot = thirdList.map(bind)
        thirdTab = thirdList == nil ? nil : tab
        searchRoot = bind(searchList)
        if let libraryRoot {
            let rows = CarPlayRows.libraryRoot(library.libraryRows)
            apply(rows, to: libraryRoot, placeholder: CarPlayRows.isPlaceholder(rows))
        }
        loadThirdTab()
        refreshSearchRoot()
        loadHome()
        watchLayout()
        interface.setRootTemplate(tabs, animated: false, completion: nil)
    }

    /// The third tab shows its screen at the root (depth 1); its lists are read again when the car's limits change.
    func loadThirdTab() {
        guard let thirdRoot, let thirdTab else { return }
        thirdRoot.destination = thirdTab.destination
        load(thirdRoot, fetcher(for: thirdTab.destination, into: thirdRoot))
    }

    private func tabRoot(_ title: String, symbol: String) -> CPListTemplate {
        let template = CPListTemplate(title: title, sections: [])
        template.tabTitle = title
        template.tabImage = UIImage(systemName: symbol)
        template.showsSpinnerWhileEmpty = true
        return template
    }

    private func loadHome() {
        loadCustomHome()
    }

    private func refreshSearchRoot() {
        guard let searchRoot else { return }
        let recents = library.recentSearches
        let limited = keyboardLimited
        searchRoot.content = { _ in CarPlayRows.searchRoot(recents: recents, keyboardLimited: limited) }
        Task { await refresh(searchRoot) }
    }

    // MARK: - Navigation

    /// Browse depth counting the tab root as 1, whichever way the system reports the tab bar.
    var browseDepth: Int {
        let roots = [home, libraryRoot, thirdRoot, searchRoot].compactMap { $0?.template }
        let pushed = interface.templates.filter { t in
            !(t is CPTabBarTemplate) && !(t is CPNowPlayingTemplate) && !roots.contains { $0 === t }
        }
        return 1 + pushed.count
    }

    func perform(_ action: RowAction) {
        switch action {
        case .none: break
        case .open(let destination): open(destination)
        case .play(let request):
            notePlaylistPlay(request)   // Round 27 H (D297), round 47 C2 (D737): the play's context (+Customisation.swift)
            play(request)
        case .tryNext(let recording): offerTry(recording)
        case .onItsWay: showOnItsWay()
        case .queueEntry(let id): playQueueEntry(id)   // round 13: Up Next (CarPlayController+UpNext.swift)
        }
    }

    /// R20: a song already on its way: "On its way" / "It goes next when it's here.", OK. Never a second Try.
    private func showOnItsWay() {
        guard interface.presentedTemplate == nil else { return }
        let ok = CPAlertAction(title: CPOnItsWay.ok, style: .cancel) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true, completion: nil)
        }
        interface.presentTemplate(CPActionSheetTemplate(title: CPOnItsWay.title, message: CPOnItsWay.message, actions: [ok]),
                                  animated: true, completion: nil)
    }

    func open(_ destination: CPDestination) {
        if case .page(let ref) = destination { return openPage(ref) }   // R24F (D232): in place of this page
        guard CPNavigator.allowsPush(atDepth: browseDepth) else {
            Log.logger("carplay").error("refused a push past the depth budget")
            return
        }
        if destination == .search {
            let search = CPSearchTemplate()
            search.delegate = self
            interface.pushTemplate(search, animated: true, completion: nil)
            return
        }
        let template = CPListTemplate(title: destination.title, sections: [])
        template.showsSpinnerWhileEmpty = true
        let binding = bind(template)
        binding.destination = destination
        interface.pushTemplate(template, animated: true, completion: nil)
        load(binding, fetcher(for: destination, into: binding))
    }

    typealias Content = @Sendable (String?) -> [CPSectionModel]

    private func fetcher(for destination: CPDestination, into binding: ListBinding? = nil)
        -> @MainActor () async throws -> Content {
        if let az = azFetcher(for: destination, into: binding) { return az }   // Y2: the A–Z lists (CarPlayController+AZ.swift)
        let library = library
        switch destination {
        case .album(let id, _):
            return {
                let a = try await library.album(id: id)
                let onPhone = library.isOffline   // Round 28 O4 (D347): offline, "<n> of <m> on this iPhone"
                return { CarPlayRows.album(a, playingId: $0, onPhone: onPhone) }
            }
        case .playlist(let id, _):
            return {
                let (p, songs) = try await library.playlist(id: id)
                let onPhone = library.isOffline   // Round 28 O4 (D347)
                return { CarPlayRows.playlist(p, songs: songs, playingId: $0, onPhone: onPhone) }
            }
        case .artist(let id, _):
            let albumsOpen = CPNavigator.allowsPush(atDepth: browseDepth)   // I2: the album page fits below this one
            return {
                let (a, albums) = try await library.artist(id: id)
                if library.isOffline {   // Round 28 O4 fix round 1 (design H5): the phone's page, with their songs
                    let songs = await library.artistSongsOnPhone(id: id)
                    return { _ in
                        CarPlayRows.artistOnPhone(a, albums: albums, songs: songs, albumsOpen: albumsOpen, downloadedPages: false)
                    }
                }
                return { _ in CarPlayRows.artist(a, albums: albums, albumsOpen: albumsOpen) }
            }
        case .searchResults(let query):
            return {
                let r = try await library.search(query)
                let offer = library.tryOffer
                return { CarPlayRows.searchResults(r.library, notYet: r.notYet, offer: offer, onTheirWay: r.onTheirWay,
                                                   playingId: $0) }
            }
        case .search:
            return { { _ in [] } }
        default:
            return customFetcher(for: destination)
        }
    }

    // MARK: - Playback

    private func play(_ request: CPPlayRequest) {
        switch request {
        case .songs(let songs, let index):
            start(songs, at: index, shuffled: false)
        case .album(let id, let shuffled):
            Task {
                do {
                    let album = try await library.album(id: id)
                    start(album.songs ?? [], at: nil, shuffled: shuffled)
                } catch {
                    library.notePlayContext(nil)   // Round 47 C2 fix round 1 (M1): no queue starts, nothing stays armed
                    showUnavailable(error)
                }
            }
        case .artistShuffle(let id), .artistInOrder(let id):
            let shuffled = if case .artistShuffle = request { true } else { false }
            Task {
                do {
                    start(try await artistSongs(id), at: nil, shuffled: shuffled)
                } catch {
                    showUnavailable(error)
                }
            }
        default:
            playCustom(request)
        }
    }

    /// Round 42 (D632): a tapped song passes its `index`; a Play row passes nil (no chosen song); a Shuffle row is a
    /// one-off shuffled play. The player applies the remembered Shuffle, so the car obeys it and never saves it here.
    func start(_ songs: [Song], at index: Int?, shuffled: Bool) {
        guard !songs.isEmpty else {
            library.notePlayContext(nil)   // Round 47 A4 (C2 re-review N1, D743): no queue starts, nothing stays armed
            return
        }
        player.play(songs, startAt: index.map { min(max($0, 0), songs.count - 1) }, shuffle: shuffled ? .once : .remembered)
        showNowPlaying()
    }

    func showNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        if interface.topTemplate === nowPlaying { return }
        if interface.templates.contains(where: { $0 === nowPlaying }) {
            interface.pop(to: nowPlaying, animated: true, completion: nil)
        } else {
            interface.pushTemplate(nowPlaying, animated: true, completion: nil)
        }
    }

    func showUnavailable(_ error: Error) {
        let state = CarPlayState.unavailable(outOfReach: library.isOutOfReach(error), localNetwork: library.localNetwork,
                                             offline: library.isOffline)
        showMessage(CarPlayRows.state(state).flatMap(\.rows).first?.title ?? "Your library didn't send this")
    }

    /// Only in direct response to a tap (critique M3). Describes; never instructs.
    func showMessage(_ title: String) {
        guard interface.presentedTemplate == nil else { return }
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true, completion: nil)
        }
        interface.presentTemplate(CPAlertTemplate(titleVariants: [title], actions: [ok]), animated: true, completion: nil)
    }

    // MARK: - Try it next

    /// A not-yet row: "Try it next" / "Cancel" (modal, no push; CarPlay H3).
    private func offerTry(_ recording: ExternalRecording) {
        guard interface.presentedTemplate == nil,
              let sheet = CarPlayRows.trySheet(recording, offer: library.tryOffer,
                                                queueEmpty: player.queue.current == nil) else { return }
        let confirm = CPAlertAction(title: sheet.confirm, style: .default) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true) { _, _ in
                Task { @MainActor in self?.confirmTry(recording) }
            }
        }
        let cancel = CPAlertAction(title: CPTrySheet.cancel, style: .cancel) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true, completion: nil)
        }
        interface.presentTemplate(CPActionSheetTemplate(title: sheet.title, message: sheet.message, actions: [confirm, cancel]),
                                  animated: true, completion: nil)
    }

    /// Now Playing opens only once real audio starts (the bridge); otherwise nothing more is shown unless Try failed.
    private func confirmTry(_ recording: ExternalRecording) {
        Task {
            switch await library.tryNext(recording) {
            case .bridging: showNowPlaying()
            case .noMix: showMessage(CPTryResult.noMixMessage)
            case .failed(let problem): showMessage(problem.message)
            case .asked, .queued: break
            }
        }
    }

    private struct PlayerModes: Equatable, Sendable {
        var shuffled: Bool
        var repeatMode: RepeatMode
        /// The song playing, and whether it is a find that may be kept (the Keep button).
        var songId: String?
        var mayKeep: Bool
        /// Whether the song is a favourite (the star; Y2).
        var favourite: Bool
    }

    private func watchPlayer() {
        let player = player
        watchNowPlayingLinks()   // 2d (CarPlayController+NowPlayingLinks.swift)
        watches.append(Task { [weak self] in
            let current = Observations { @MainActor in player.queue.current?.song.id }
            var last: String??
            for await id in current where id != last {
                last = id
                guard let self else { return }
                for binding in self.bindings.values where binding.content != nil {
                    await self.refresh(binding)
                }
            }
        })
        let library = library
        watches.append(Task { [weak self] in
            let modes = Observations { @MainActor in
                let id = player.queue.current?.song.id
                return PlayerModes(shuffled: player.isShuffled, repeatMode: player.repeatMode, songId: id,
                                   mayKeep: id.map { library.mayKeep(songId: $0) } ?? false,
                                   favourite: id.map { library.isFavourite(songId: $0) } ?? false)
            }
            var last: PlayerModes?
            for await m in modes where m != last {
                last = m
                self?.updateNowPlayingButtons()
            }
        })
    }

    // MARK: - Lists

    func bind(_ template: CPListTemplate) -> ListBinding {
        let binding = ListBinding(template: template)
        bindings[ObjectIdentifier(template)] = binding
        return binding
    }

    func resetBindings() {
        offlinePopTask?.cancel()   // Round 28 O4 fix round 2 (m1): a pop waiting for these tabs goes with them
        offlinePopTask = nil
        // Z3 review I1: the layout watch goes with the tabs, so it can never bring them back over a state screen.
        if let old = layoutWatch {
            old.cancel()
            watches.removeAll { $0 == old }
            layoutWatch = nil
        }
        for binding in bindings.values { binding.cancel() }
        bindings = [:]
        tabBar = nil
        home = nil
        libraryRoot = nil
        thirdRoot = nil
        thirdTab = nil
        searchRoot = nil
    }

    /// Fetches on the caller's behalf, then builds the rows off the main thread. A failure shows a
    /// state row only when the list has nothing real yet; otherwise what's shown stays.
    func load(_ binding: ListBinding, _ fetch: @escaping @MainActor () async throws -> Content) {
        binding.loadTask?.cancel()
        binding.loadTask = Task { [weak self] in
            do {
                let content = try await fetch()
                guard !Task.isCancelled, let self else { return }
                binding.content = content
                await self.refresh(binding)
            } catch {
                guard !Task.isCancelled, let self, binding.isPlaceholder else { return }
                let state = CarPlayState.unavailable(outOfReach: self.library.isOutOfReach(error),
                                                     localNetwork: self.library.localNetwork, offline: self.library.isOffline)
                self.apply(CarPlayRows.state(state), to: binding, placeholder: true)
            }
        }
    }

    /// Rebuilds the binding's rows (off main) for the song playing now and applies them. A build that finishes after
    /// a newer one started is dropped. Rows that only describe a state stay placeholders, so real rows replace them.
    func refresh(_ binding: ListBinding) async {
        guard let content = binding.content else { return }
        binding.generation += 1
        let generation = binding.generation
        let playing = player.queue.current?.song.id
        let built = await Task.detached(priority: .userInitiated) { content(playing) }.value
        let sections = offlineCopy(built, for: binding)   // Round 28 O4 (D348): "Nothing downloaded yet"
        guard bindings[ObjectIdentifier(binding.template)] === binding, binding.generation == generation else { return }
        apply(sections, to: binding, placeholder: CarPlayRows.isPlaceholder(sections))
    }

    func apply(_ sections: [CPSectionModel], to binding: ListBinding, placeholder: Bool) {
        let fitted = fitPage(sections, for: binding)   // R24F (D231): pages within the car's limits (+Paging.swift)
        // Round 47 (D733; fix round 1 M1): a list the car's new ceiling would cut is laid out again at once
        // (+Limits.swift). The flag is used up by the first real rows, whether or not the shape changed.
        let reshape = binding.reshapeAtOnce && !placeholder
        if !placeholder { binding.reshapeAtOnce = false }
        if !binding.shown.isEmpty, !needsRebuild(old: binding.shown, new: fitted) {
            updateInPlace(binding, fitted)
            binding.isPlaceholder = placeholder
            return
        }
        if !binding.isPlaceholder, isVisible(binding.template), !reshape {
            binding.pending = (fitted, placeholder)   // never reshape a list being browsed
            return
        }
        rebuild(binding, fitted, placeholder: placeholder)
    }

    private func rebuild(_ binding: ListBinding, _ sections: [CPSectionModel], placeholder: Bool) {
        var items: [String: CPListItem] = [:]
        let cpSections = sections.map { section in
            let sectionItems = section.rows.map { row in
                let item = CPListItem(text: row.title, detailText: row.detail)
                configure(item, row)
                if row.statusSymbol != nil { setStatusSymbol(item, row) }
                items[row.id] = item
                return item
            }
            return CPListSection(items: sectionItems, header: section.header, sectionIndexTitle: section.indexTitle)
        }
        binding.items = items
        binding.shown = sections
        binding.isPlaceholder = placeholder
        binding.pending = nil
        binding.artworkKeys = [:]
        binding.template.updateSections(cpSections)
        loadArtwork(binding)
    }

    private func updateInPlace(_ binding: ListBinding, _ sections: [CPSectionModel]) {
        let before = Dictionary(binding.shown.flatMap(\.rows).map { ($0.id, $0.statusSymbol) }, uniquingKeysWith: { a, _ in a })
        for row in sections.flatMap(\.rows) {
            guard let item = binding.items[row.id] else { continue }
            if item.text != row.title { item.setText(row.title) }
            if item.detailText != row.detail { item.setDetailText(row.detail) }
            configure(item, row)   // sets the accessory type: the status symbol goes on after it
            if row.statusSymbol != nil || before[row.id] != nil { setStatusSymbol(item, row) }
        }
        binding.shown = sections
        loadArtwork(binding)
    }

    /// The status symbol beside a find or not-yet row's text (D3).
    private func setStatusSymbol(_ item: CPListItem, _ row: CPRowModel) {
        item.setAccessoryImage(row.statusSymbol.flatMap { UIImage(systemName: $0) })
    }

    private func configure(_ item: CPListItem, _ row: CPRowModel) {
        let action = row.action
        item.isEnabled = action != .none
        if item.isPlaying != row.playing { item.isPlaying = row.playing }
        if case .open = action { item.accessoryType = .disclosureIndicator } else { item.accessoryType = .none }
        item.handler = action == .none ? nil : { [weak self] _, completion in
            self?.perform(action)
            completion()
        }
    }

    /// A list counts as on screen when it is the top template, or the selected tab of the tab
    /// bar at the top.
    func isVisible(_ template: CPTemplate) -> Bool {
        let top = interface.topTemplate
        if top === template { return true }
        if let tabBar, top == nil || top === tabBar, tabBar.selectedTemplate === template { return true }
        return false
    }

    /// Applies a held-back rebuild once its list is off screen (or about to come back).
    private func flushPending(_ binding: ListBinding?, force: Bool = false) {
        guard let binding, let pending = binding.pending else { return }
        guard force || !isVisible(binding.template) else { return }
        rebuild(binding, pending.sections, placeholder: pending.placeholder)
    }

    // MARK: - Artwork

    private static let blankRecordTag = "record"

    /// Loads cover art for rows whose artwork changed, a few at a time, sized and (for not-yet
    /// rows) drawn as records off the main thread.
    private func loadArtwork(_ binding: ListBinding) {
        var wanted: [(rowId: String, key: String, round: Bool)] = []
        let side = CPListItem.maximumImageSize
        let traitScale = interface.carTraitCollection.displayScale
        let scale = traitScale > 0 ? traitScale : 2
        for row in binding.shown.flatMap(\.rows) {
            guard let key = row.artworkKey else {
                // A not-yet song has no cover here: a plain record (D3), drawn once.
                guard row.round, binding.artworkKeys[row.id] != Self.blankRecordTag else { continue }
                binding.artworkKeys[row.id] = Self.blankRecordTag
                let record = blankRecord ?? CarPlayArtwork.blankRecord(size: side, scale: scale)
                blankRecord = record
                binding.items[row.id]?.setImage(record)
                continue
            }
            let tag = "\(key)|\(row.round)"
            guard binding.artworkKeys[row.id] != tag else { continue }
            binding.artworkKeys[row.id] = tag
            if row.round, OutsideArtKey(token: key) != nil {   // R15: the plain record until (or unless) its cover comes
                let record = blankRecord ?? CarPlayArtwork.blankRecord(size: side, scale: scale)
                blankRecord = record
                binding.items[row.id]?.setImage(record)
            }
            wanted.append((row.id, key, row.round))
        }
        guard !wanted.isEmpty else { return }
        let pixelSide = Int((max(side.width, side.height) * scale).rounded(.up))
        let library = library
        let task = Task { [weak binding] in
            await withTaskGroup(of: (String, String, UIImage?).self) { group in
                var next = wanted.makeIterator()
                func enqueue() {
                    guard let w = next.next() else { return }
                    group.addTask {
                        guard let raw = await library.artwork(coverArtId: w.key, pixelSide: pixelSide) else {
                            return (w.rowId, w.key, nil)
                        }
                        return (w.rowId, "\(w.key)|\(w.round)",
                                CarPlayArtwork.prepare(raw, size: side, scale: scale, round: w.round))
                    }
                }
                for _ in 0..<Self.artworkConcurrency { enqueue() }
                for await (rowId, tag, image) in group {
                    enqueue()
                    guard let binding, let image, binding.artworkKeys[rowId] == tag,
                          let item = binding.items[rowId] else { continue }
                    item.setImage(image)
                }
            }
        }
        binding.artworkTasks.append(task)
    }
}

// MARK: - Delegates

extension CarPlayController: CPInterfaceControllerDelegate {
    public func templateWillAppear(_ aTemplate: CPTemplate, animated: Bool) {
        if aTemplate === tabBar {
            flushPending(tabBar.flatMap { bindings[ObjectIdentifier($0.selectedTemplate ?? $0)] }, force: true)
        } else {
            flushPending(bindings[ObjectIdentifier(aTemplate)], force: true)
        }
    }

    public func templateDidAppear(_ aTemplate: CPTemplate, animated: Bool) {
        retitleIfStale(aTemplate)   // R24F fix round 1 (M3): a page laid out for a new ceiling while covered
    }

    public func templateWillDisappear(_ aTemplate: CPTemplate, animated: Bool) {}

    public func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        if aTemplate is CPSearchTemplate, !interface.templates.contains(where: { $0 === aTemplate }) {
            searchTask?.cancel()
            searchArtwork?.cancel()
            searchArtwork = nil
            library.searchClosed()   // R15: the search closed, so its outside art goes
            return
        }
        let id = ObjectIdentifier(aTemplate)
        guard let binding = bindings[id] else { return }
        let isTabRoot = [home, libraryRoot, thirdRoot, searchRoot].contains { $0 === binding }
        if !isTabRoot, !interface.templates.contains(where: { $0 === aTemplate }) {
            binding.cancel()   // popped
            bindings[id] = nil
            return
        }
        flushPending(binding)
    }
}

extension CarPlayController: CPTabBarTemplateDelegate {
    public func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        for binding in [home, libraryRoot, thirdRoot, searchRoot] where binding?.template !== selectedTemplate {
            flushPending(binding)
        }
        if selectedTemplate === home?.template {
            loadHome()
        } else if let thirdRoot, selectedTemplate === thirdRoot.template, let thirdTab,
                  thirdTab.reloadsOnSelect || thirdRoot.isPlaceholder {
            loadThirdTab()
        } else if selectedTemplate === searchRoot?.template {
            refreshSearchRoot()
        }
    }
}

extension CarPlayController: CPSearchTemplateDelegate {
    public func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                               completionHandler: @escaping ([CPListItem]) -> Void) {
        searchTask?.cancel()   // the older query completes with what's showing (below)
        let ticket = searchResults.begin()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            completionHandler(searchResults.complete(ticket, with: []))
            return
        }
        searchTask = Task {
            // Stale or cancelled: never hand back [] (it could blank newer results).
            @MainActor func finish(_ items: [CPListItem]) { completionHandler(searchResults.complete(ticket, with: items)) }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, searchResults.isCurrent(ticket) else { return completionHandler(searchResults.stale()) }
            do {
                let result = try await library.search(query)
                guard !Task.isCancelled, searchResults.isCurrent(ticket) else {
                    return completionHandler(searchResults.stale())
                }
                lastSearch = query
                let offer = library.tryOffer
                let rows = await Task.detached(priority: .userInitiated) {
                    CarPlayRows.searchItems(result.library, notYet: result.notYet, offer: offer,
                                            onTheirWay: result.onTheirWay)
                }.value
                // Round 47 (D734): over the ceiling the list ends with "More results…" (the full results, paged).
                let fitted = CarPlayRows.fitSearchItems(rows, maxItems: listLimits().items, query: query)
                let binding = ListBinding(template: CPListTemplate(title: nil, sections: []))
                var items: [String: CPListItem] = [:]
                let list = fitted.map { row in
                    let item = CPListItem(text: row.title, detailText: row.detail)
                    item.userInfo = row.action
                    if row.statusSymbol != nil { setStatusSymbol(item, row) }
                    items[row.id] = item
                    return item
                }
                finish(list)
                guard searchResults.isCurrent(ticket) else { return }
                // Artwork arrives after the results are shown.
                searchArtwork?.cancel()
                searchArtwork = binding
                binding.items = items
                binding.shown = [CPSectionModel(header: nil, rows: fitted)]
                loadArtwork(binding)
            } catch {
                guard !Task.isCancelled, searchResults.isCurrent(ticket) else {
                    return completionHandler(searchResults.stale())
                }
                let state = CarPlayState.unavailable(outOfReach: library.isOutOfReach(error), localNetwork: library.localNetwork,
                                                     offline: library.isOffline)
                finish(CarPlayRows.state(state).flatMap(\.rows).map {
                    CPListItem(text: $0.title, detailText: $0.detail, image: nil,
                               accessoryImage: $0.statusSymbol.flatMap { UIImage(systemName: $0) }, accessoryType: .none)
                })
            }
        }
    }

    public func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                               completionHandler: @escaping () -> Void) {
        if let action = item.userInfo as? RowAction, action != .none {
            rememberSearch()
            perform(action)
        }
        completionHandler()
    }

    public func searchTemplateSearchButtonPressed(_ searchTemplate: CPSearchTemplate) {
        rememberSearch()
    }

    private func rememberSearch() {
        guard !lastSearch.isEmpty else { return }
        library.addRecentSearch(lastSearch)
        refreshSearchRoot()
    }
}

extension CarPlayController: CPSessionConfigurationDelegate {
    public nonisolated func sessionConfiguration(_ sessionConfiguration: CPSessionConfiguration,
                                                 limitedUserInterfacesChanged limitedUserInterfaces: CPLimitableUserInterface) {
        let limited = limitedUserInterfaces.contains(.keyboard)
        let listsLimited = limitedUserInterfaces.contains(.lists)
        Task { @MainActor in
            self.limitsChanged(listsLimited: listsLimited, keyboardLimited: limited)   // Y2, round 47 (D733, D735): lists, Home and the log (+Limits.swift)
            guard limited != self.keyboardLimited else { return }
            self.keyboardLimited = limited
            self.refreshSearchRoot()   // same rows: updated in place
        }
    }
}

// MARK: - Support

/// One `CPListTemplate` and what it shows.
@MainActor
final class ListBinding {
    let template: CPListTemplate
    /// What a pushed list shows (Y2: the A–Z lists are read again when the car's limits change).
    var destination: CPDestination?
    /// Z3 review I2: the list limits an A–Z list was laid out for, and how to lay out what was read for other limits.
    var limits: (items: Int, sections: Int)?
    var relayout: ((_ items: Int, _ sections: Int) async -> [CPSectionModel])?
    /// The models currently on screen (after clamping).
    var shown: [CPSectionModel] = []
    /// Showing loading or a state row, not real content: may be replaced even while on screen.
    var isPlaceholder = true
    /// A rebuild held back while the list is on screen.
    var pending: (sections: [CPSectionModel], placeholder: Bool)?
    /// Round 47 (D733): the car's ceiling now cuts what this list shows, so its next real rows replace it at once.
    var reshapeAtOnce = false
    var items: [String: CPListItem] = [:]
    /// Row id → artwork tag requested for it.
    var artworkKeys: [String: String] = [:]
    /// Rebuilds the rows for the song playing now (nil when nothing has loaded).
    var content: (@Sendable (String?) -> [CPSectionModel])?
    /// Counts refreshes; only the newest one's rows are applied.
    var generation = 0
    var loadTask: Task<Void, Never>?
    var artworkTasks: [Task<Void, Never>] = []

    init(template: CPListTemplate) { self.template = template }

    func cancel() {
        loadTask?.cancel()
        artworkTasks.forEach { $0.cancel() }
        artworkTasks = []
    }
}

enum CarPlayArtwork {
    /// A record with a plain label, for a not-yet row without a cover.
    nonisolated static func blankRecord(size: CGSize, scale: CGFloat) -> UIImage {
        let label = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor(white: 0.55, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return RoundArt.render(label, size: size, scale: scale)
    }

    /// Square cover (aspect-filled) or record, at the list's image size and the car's scale.
    nonisolated static func prepare(_ image: UIImage, size: CGSize, scale: CGFloat, round: Bool) -> UIImage {
        if round { return RoundArt.render(image, size: size, scale: scale) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
            var rect = CGRect(origin: .zero, size: size)
            if aspect > 1 { rect.size.width = size.height * aspect } else { rect.size.height = size.width / aspect }
            rect.origin = CGPoint(x: (size.width - rect.width) / 2, y: (size.height - rect.height) / 2)
            image.draw(in: rect)
        }
    }
}

public extension CarPlayLibrary {
    func searchClosed() {}
}
#endif
