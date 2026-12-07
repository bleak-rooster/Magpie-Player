import SwiftUI

/// Round 32 T1 (owner, 2026-12-06): set-up until signed in, then the tabs along the top (plan §5.2; D463): Now Playing
/// (only while something is queued), Home, Playlists, Library, Search (the system search tab), Settings. Launch opens
/// Home. Each tab's screen is its own file under `TV/Screens/<Tab>/`, owned by a later workstream.
/// Round 33 P1 (owner, 2026-12-08; R2, D504, D505): music started from browsing opens Now Playing full screen over the
/// tabs at once; Menu comes back to the page. The Now Playing tab (shown while something is queued) is the way back,
/// and now sits between Search and Settings.
struct TVRootView: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        switch model.phase {
        case .signedOut: TVWelcomeView()
        case .signedIn: TVTabs()
        }
    }
}

enum TVTab: Hashable {
    case nowPlaying, home, playlists, library, search, settings
    case discover   // Round 33 A1 (D515)
}

private struct TVTabs: View {
    @Environment(TVModel.self) private var model
    @State private var selection: TVTab = .home

    var body: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house", value: TVTab.home) { TVHomeScreen() }
                .accessibilityIdentifier("tv-tab-home")
            Tab("Playlists", systemImage: "music.note.list", value: TVTab.playlists) { TVPlaylistsScreen() }
                .accessibilityIdentifier("tv-tab-playlists")
            // Round 33 A1 (owner, 2026-12-08, R4; D515): Discover, after Playlists. Fix round 1 (controller ruling, tab
            // bar): always there while signed in (a tab appearing ahead of others rebuilds them and loses their pages);
            // without Aurral it says how to connect it.
            Tab("Discover", systemImage: "sparkles", value: TVTab.discover) { TVDiscoverScreen() }
                .accessibilityIdentifier("tv-tab-discover")
            // Round 33 A1 end
            Tab("Library", systemImage: "square.stack", value: TVTab.library) { TVLibraryScreen() }
                .accessibilityIdentifier("tv-tab-library")
            // Round 33 A1 fix round 1 (controller ruling, tab bar): Search and Settings as icons, the native tvOS
            // pattern, so seven tabs fit unclipped; each keeps its name for VoiceOver.
            Tab(value: TVTab.search, role: .search) { TVSearchScreen() } label: {
                Label("Search", systemImage: "magnifyingglass").labelStyle(.iconOnly)
            }
                .accessibilityIdentifier("tv-tab-search")
            // Round 33 P1 (D505): after every tab music starts from. The system matches a tab's screen by its place
            // in the bar, so a tab appearing ahead of a page rebuilds that tab and loses its page: with Now Playing
            // first, the first song started from an album or playlist sent Menu back to the tab's root.
            if model.nowPlaying.hasQueue {
                // Round 33 A1 fix round 1 (tab bar): an icon too. The bar is capped at about 1,230 pt at 1080p and
                // scrolls what is past it, so with seven tabs and Now Playing's words, Settings was out of sight.
                Tab(value: TVTab.nowPlaying) { TVNowPlayingScreen() } label: {
                    Label("Now Playing", systemImage: "play.circle").labelStyle(.iconOnly)
                }
                    .accessibilityIdentifier("tv-tab-now-playing")
            }
            Tab(value: TVTab.settings) { TVSettingsScreen() } label: {   // Round 33 A1 fix round 1: an icon
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
            }
                .accessibilityIdentifier("tv-tab-settings")
        }
        // Round 32 T3 hook: when the queue empties while Now Playing is chosen, go back to Home.
        .onChange(of: model.nowPlaying.hasQueue) { _, queued in
            if !queued, selection == .nowPlaying { selection = .home }
        }
        .tvSettingsOffer()   // Round 32 T4 (D481): "Use settings from your iPhone?" once after signing in
        // Round 33 P1 (D504, D505): music started from browsing opens Now Playing full screen; the tab stays the way back.
        .tvNowPlayingCover(model)
    }
}

/// Round 32 T1: the frame every placeholder tab shares until its workstream fills it: a heading and one plain line,
/// nothing focusable (no dead buttons).
struct TVPlaceholder: View {
    let title: String
    let line: String
    let symbol: String

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: symbol).font(.system(size: 80)).accessibilityHidden(true)
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(line).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 80)
        .accessibilityElement(children: .combine)
    }
}
