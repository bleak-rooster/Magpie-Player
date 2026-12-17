import DesignSystem
import SwiftUI

/// Connect when signed out; the tabs when signed in. Magic Tap toggles playback anywhere.
/// Round 32 I1 (PD5, D449): on iPad there may be several windows, each with its own `RootView` and tabs, all sharing the
/// one `AppModel` (one player, queue and settings); what the app does on coming to the front or going to the background
/// follows all of its windows together (`WindowPhases`), so one window going to the background leaves the rest playing.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    /// Round 32 I1 (D449): this window, among the app's windows.
    @State private var window = UUID()

    var body: some View {
        let theme = model.theme
        // Round 32 I3 fix round 1 (I1): one container whatever the screen, so the window's appear and disappear (its
        // place in `AppWindows` and `WindowPhases`) run once per window, not again each time the screen inside swaps
        // (unlock, Connect, the tabs); a Group would hand them to each screen in turn.
        ZStack {
            if model.session == nil, model.isWaitingForUnlock {
                ContentUnavailableView("Unlock to continue", systemImage: "lock",
                                       description: Text("Magpie will pick up where you left off once \(DeviceCopy.yourIPhone) is unlocked."))   // R32 I1/I2: "your iPad" on an iPad
            } else if model.session == nil {
                ConnectView()
            } else {
                MainTabs()
                    .environment(\.songIsDownloaded, model.songIsDownloaded)   // P1: every song row's mark
                    .libraryEditsPresenter()   // R7, R8: Add to playlist from menus, and the library's notices
                    .immersiveArt(coverArtId: model.player.queue.current?.song.coverArtId)   // R13: what's playing colours the app
            }
        }
        // Round 32 I3 (D493): what this window asks for shows here. Fix round 2 (N1): the window leaves the app's
        // phases only when it really closes, never when a full-screen cover (iPad Now Playing) hides its tabs.
        .appWindow(window) { if let phase = WindowPhases.shared.remove(window) { appPhaseChanged(phase) } }
        .magpieTheme(theme)
        .tint(theme.colors(for: scheme).accentInkColor)
        .preferredColorScheme(theme.character == .immersive ? .dark : nil)
        .accessibilityAction(.magicTap) {
            if model.player.queue.current != nil { model.player.toggle() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Round 32 I1 (D449): the app's phase across its windows; with one window (every iPhone), this window's.
            guard let phase = WindowPhases.shared.set(phase, for: window) else { return }
            appPhaseChanged(phase)
        }
        // T3 (spec §8): once per install, whatever the first screen is, so Magpie is listed under Local Network.
        .task { await model.localNetwork.requestAtFirstLaunch() }
    }

    private func appPhaseChanged(_ phase: ScenePhase) {
        model.isForeground = phase == .active
        model.scenePhaseChanged(phase)   // P1: downloads wait while Magpie is in the background
        model.requestsScenePhaseChanged(phase)   // R16: a background pass while requests are on their way
        // T3 fix round 2: each activation (cold launches too) while Local Network is off re-checks silently.
        if phase == .active { Task { await model.localNetwork.recheckIfDenied() } }
        // Round 14 fix M3: Aurral's capabilities and this user's permissions, fresh at launch and on return.
        if phase == .active { Task { await model.refreshAurralCapabilities() } }
    }
}

/// Round 32 I1 (owner, 2026-12-06; PD5, D449): the app's scene phase across its windows. In front while any window is
/// active; in the background only once every window is; otherwise inactive. `set` and `remove` answer the app's phase
/// only when it changed (nil otherwise), so one window behaves exactly as a single-window app always has.
struct WindowPhases {
    @MainActor static var shared = WindowPhases()
    private var phases: [UUID: ScenePhase] = [:]
    private var last: ScenePhase?

    static func combined(_ phases: [ScenePhase]) -> ScenePhase? {
        if phases.isEmpty { return nil }
        if phases.contains(.active) { return .active }
        return phases.allSatisfy { $0 == .background } ? .background : .inactive
    }

    mutating func set(_ phase: ScenePhase, for window: UUID) -> ScenePhase? {
        phases[window] = phase
        return settle()
    }

    mutating func remove(_ window: UUID) -> ScenePhase? {
        phases[window] = nil
        return settle()
    }

    private mutating func settle() -> ScenePhase? {
        let now = Self.combined(Array(phases.values))
        defer { last = now }
        return now == last ? nil : now
    }
}

/// Home · Library + Search, with the mini player above the tab bar while something is queued.
/// Round 32 I1 (owner, 2026-12-06; PD2–PD6): the same three tabs on iPad, in iPadOS 26's top bar (no other sections);
/// in a regular-width window Now Playing opens full screen instead of as a sheet (D445). Round 32 I3 (iPad design
/// critique M3, D495): the top bar only (`.tabBarOnly`), so a large iPad in landscape never opens a three-item sidebar.
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @State private var navigator = TabNavigator()
    @State private var showNowPlaying = false
    /// Round 32 I1 (D445): this window's size, and whether Now Playing was opened full screen (decided when it opens,
    /// so a window resized while it shows keeps its presentation; the page itself re-lays out for the new width).
    @State private var windowSize = CGSize.zero
    @State private var nowPlayingFullScreen = false

    var body: some View {
        @Bindable var navigator = navigator
        @Bindable var suggestions = model.suggestionsState
        TabView(selection: $navigator.tab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                NavigationStack(path: $navigator.home) { HomeView().magpieRoutes() }
                    .stackSwipeColumn()   // Round 32 I1 fix round 1 (M3): the swipe's edge is this column's
            }
            Tab("Library", systemImage: "square.stack", value: AppTab.library) {
                NavigationStack(path: $navigator.library) { LibraryView().magpieRoutes() }
                    .stackSwipeColumn()
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
                    .stackSwipeColumn()
            }
        }
        .tabViewStyle(.tabBarOnly)   // Round 32 I1 (PD2), I3 (D495): iPadOS 26's top bar, no sidebar; the phone's tab bar is unchanged
        .miniPlayerAccessory(isEnabled: model.player.queue.current != nil || model.previewPlayer.isActive) {
            MiniPlayerAccessory { openNowPlaying() }
        }
        .sheet(isPresented: nowPlayingShown(fullScreen: false)) { nowPlaying }
        .fullScreenCover(isPresented: nowPlayingShown(fullScreen: true)) {
            nowPlaying.environment(\.nowPlayingFullScreen, true)   // Round 32 I3 (D497): swipe down closes it, no grabber
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        .stackSwipeColumn()   // Round 32 I1 (D447): what's presented over the tabs measures from the window
        // Round 32 I1 (PD6, D448): Space, ⌘→, ⌘←, ⌘F; Now Playing carries its own while it shows (fix round 1, M5).
        .iPadKeyCommands(navigator: navigator, isActive: !showNowPlaying)
        .environment(navigator)
        .queueActionsPresenter()   // R12
        .sheet(item: $suggestions.smartRequest) { SmartPlaylistSheet(request: $0) }   // Round 41 A3 (D609): from a song's menu
        .findsKeepFlow(host: FindsLibraryMenuItem.main)   // R18/R20: Keep from a song's long-press menu
        .songActionsPresenter(navigator: navigator)   // round 14 A3: the outside songs' ⋯ menus
        .slskdPagePresenter()   // R24 (D219): the slskd outage notification or banner opens slskd's page
        .task {   // round 15 C3: UI tests only (`-MagpieUITesting YES`)
            await model.runUITestLetGoIfAsked()
            await model.seedUITestLibraryTrialIfAsked()
        }
    }

    private var nowPlaying: some View {
        NowPlayingView().environment(navigator)
            .immersiveArt(coverArtId: model.player.queue.current?.song.coverArtId)   // R13
            .findsKeepFlow(host: FindsLibraryMenuItem.nowPlaying)   // R18/R20: Keep from Now Playing's menus
            .iPadKeyCommands(navigator: navigator) { showNowPlaying = false }   // Round 32 I1 (D448): keys reach past it
    }

    /// Round 32 I1 (PD3, PD4, D445): a regular-width window opens Now Playing full screen; a compact one (every iPhone,
    /// Split View, Slide Over) as the phone's sheet. The width decides, never the device.
    private func openNowPlaying() {
        nowPlayingFullScreen = NowPlayingLayout.arrangement(for: windowSize) != .phone
        showNowPlaying = true
    }

    private func nowPlayingShown(fullScreen: Bool) -> Binding<Bool> {
        Binding(get: { showNowPlaying && nowPlayingFullScreen == fullScreen },
                set: { if !$0, nowPlayingFullScreen == fullScreen { showNowPlaying = false } })
    }
}

private extension View {
    /// The mini player above the tab bar while `isEnabled`. R21 (D166): iOS 26.1 brought the accessory's `isEnabled`;
    /// on iOS 26.0 the accessory is added only while enabled (an empty one would show a bare capsule), so the tabs are
    /// laid out afresh, once, when the first song starts or the queue empties.
    @ViewBuilder
    func miniPlayerAccessory(isEnabled: Bool, @ViewBuilder content: () -> some View) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: isEnabled, content: content)
        } else if isEnabled {
            tabViewBottomAccessory(content: content)
        } else {
            self
        }
    }
}

/// The design-system mini player fed from `Player`. While a find that just became ready waits next in the queue
/// (D6), the accessory offers it instead: "<song> is ready", Play now.
private struct MiniPlayerAccessory: View {
    @Environment(AppModel.self) private var model
    let open: () -> Void

    var body: some View {
        let player = model.player
        if model.previewPlayer.isActive {
            PreviewMiniPlayerAccessory()   // round 14 A2: the preview playing, with Stop
        } else if let banner = model.visibleBanner {
            PlayNowBannerView(banner: banner, open: open)
        } else if let song = player.queue.current?.song {
            let preview = model.previewPlayer
            Artwork(song.coverArtId, side: 36) { image in
                // Round 14 A2: previews paused this song; Resume plays it on (nothing resumes it by itself).
                MiniPlayer(title: song.title, artist: song.artist, artwork: image, isPlaying: player.isPlaying,
                           onPlayPause: { preview.offersResume ? preview.resumeMain() : player.toggle() },
                           onNext: { player.next() }, onOpen: open, offersResume: preview.offersResume)
            }
            .accessibilityIdentifier("mini-player")
        }
    }
}

/// D6: the in-app "Play now" banner. Text and symbol, not shape alone (D3); Play now and Not now are their own
/// buttons. It stands in for the mini player, so it keeps what the mini player gives (final fix 2 B-M4): a tap on
/// its text opens Now Playing, and while another song plays, a pause button. For VoiceOver it is one element whose
/// default action is Play now (B-M9); Open Now Playing, Pause or Play, and Not now are its named actions.
private struct PlayNowBannerView: View {
    @Environment(AppModel.self) private var model
    let banner: PlayNowBanner
    let open: () -> Void
    /// R17: the banner's "Show request" opens the request's page over it.
    @State private var showsRequest = false
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        let player = model.player
        // The idle landing: the find itself is loaded and Play now plays it; nothing else to pause.
        let showsPause = !banner.idle && player.queue.current != nil
        let titles = VStack(alignment: .leading, spacing: 1) {
            Text(LandingCopy.title(banner.song)).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(LandingCopy.upNext).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        HStack(spacing: 4) {
            // V-fix: the title truncates; when even a short title wouldn't fit beside it, the record icon goes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    // R16: the song's cover (it's in the library now: the P4 cache), the record symbol until then.
                    Artwork(banner.song.coverArtId, side: 30) { art in
                        if let art {
                            SleeveArt(image: art, side: 30)
                        } else {
                            Image(systemName: "record.circle").font(.title2).foregroundStyle(p.accentInkColor)
                        }
                    }
                    .frame(width: 30, height: 36)
                    .accessibilityHidden(true)
                    titles.frame(minWidth: 0, idealWidth: 96, maxWidth: .infinity, alignment: .leading)
                }
                titles.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: Tokens.minHitSize)
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            if showsPause {
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.body)
                        .frame(width: Tokens.minHitSize, height: Tokens.minHitSize).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("play-now-banner-pause")
            }
            // Y7: the design system's filled capsule, not iOS's bordered style.
            CapsuleButton(LandingCopy.playNow, style: .fill) { model.playNow(banner) }
                .fixedSize()
            Button { model.dismissBanner() } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold))
                    .frame(width: Tokens.minHitSize, height: Tokens.minHitSize).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(minHeight: 52)
        // The accessory is a fixed-height bar: like the mini player, its text stops growing at xxxLarge (H3 I3).
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer { Text(LandingCopy.title(banner.song)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(LandingCopy.title(banner.song)). \(LandingCopy.upNext)")
        .accessibilityAddTraits([.isButton, .startsMediaSession])
        .accessibilityHint("Plays it now.")
        .accessibilityAction { model.playNow(banner) }
        .accessibilityAction(named: LandingCopy.playNow) { model.playNow(banner) }
        .accessibilityAction(named: "Open Now Playing", open)
        .accessibilityActions {
            if showsPause {
                Button(player.isPlaying ? "Pause" : "Play") { player.toggle() }
            }
        }
        .accessibilityAction(named: "Not now") { model.dismissBanner() }
        .accessibilityAction(named: BannerCopy.showRequest) { showsRequest = true }
        .contextMenu {   // R17: back to its request (a tap still opens Now Playing, B-M4)
            Button(BannerCopy.showRequest, systemImage: "tray.and.arrow.down") { showsRequest = true }
        }
        .sheet(isPresented: $showsRequest) {
            NavigationStack {
                RequestDetailView(requestId: banner.request)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showsRequest = false } }
                    }
                    .magpieRoutes()
            }
        }
        .accessibilityIdentifier("play-now-banner")
    }
}

enum BannerCopy {
    static let showRequest = "Show request"
}
