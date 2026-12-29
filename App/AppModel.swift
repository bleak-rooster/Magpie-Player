import AurralKit
import DesignSystem
import Foundation
import HubKit
import LidarrKit
import ListenBrainzKit
import MagpieCore
import MatchIndex
import NavidromeKit
import Observation
import Playback
import Requests
import Search
#if os(iOS)
import UIKit
#endif

/// A signed-in Navidrome session. Round 29 E1 (owner, 2026-11-23, D377): or Aurral only's library session; the
/// session carries its source, and "signed in" (`session != nil`) means either.
struct Session {
    let client: NavidromeClient
    /// The addresses as entered, in order (what is saved).
    let endpoint: ServerEndpoint
    let credentials: NavidromeCredentials
    /// The address the client is using now.
    var activeBase: URL
    var isAdmin: Bool
    // Round 29 E1
    /// Where the library plays from (D376); Aurral only's endpoint is Aurral's address and its credentials Aurral's.
    var source: LibrarySource = .navidrome
    // Round 29 E1 end
    var username: String { credentials.username }
}

/// Why signing in failed, before any copy is applied (see `ConnectErrorCopy`).
enum SignInError: Error {
    case noAddress
    case invalidAddress(String)
    /// No address answered. One failure per address, in order.
    case unreachable([ProbeFailure])
}

struct ProbeFailure {
    let url: URL
    let error: Error
    /// T3: a connection to `url` was seen held back by iOS's Local Network setting.
    var localNetworkDenied = false
}

/// App-wide state: the session, the player and the look. Owns no UI, so the CarPlay scene can share
/// `AppModel.shared` with the phone UI.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel.restore()

    private(set) var session: Session? {
        didSet {
            homeFeedSessionChanged()
            syncLibraryScope()
            syncOfflineGateLibrary()   // Round 29 E1 (D381): the gate's ping and login rule names the active library
        }
    }
    let player: Player
    /// Round 14 A2 (D85): 30-second previews of songs not in the library, on their own engine (`AppModel+Previews`).
    let previewPlayer: PreviewPlayer
    /// What preview links are resolved through (Aurral's open preview route; tests pass a stub).
    @ObservationIgnored let previewTransport: HTTPTransport
    /// Stops a preview when previews can no longer work (`wirePreviews`).
    @ObservationIgnored var previewWatch: Task<Void, Never>?
    /// Sleep timer (fade out, then pause, or stop after the current song).
    let sleepTimer: SleepTimer
    var theme: Theme
    /// Layout, playback, downloads, scrobbling and genres; change it through `updatePreferences`.
    var preferences: Preferences
    @ObservationIgnored let preferencesStore: PreferencesStore
    /// Favourites, playlist edits and their notices (round 11 R7, R8; the queue's copies of songs are not edited).
    let libraryEdits = LibraryEdits()
    /// OpenSubsonic extensions the server advertises (A13), fetched once per session.
    private(set) var advertisedExtensions: Set<String>?
    /// A session is saved but the Keychain can't be read yet (before first unlock). Not signed out:
    /// the UI waits, and the session is restored when protected data becomes available.
    private(set) var isWaitingForUnlock = false
    /// T2 fix C1: a saved session none of whose addresses may get the password yet (see AppModel+Consent).
    var savedSessionAwaitingConsent: SavedSessionAwaitingConsent?
    /// Bumped when consent is given, so views that depend on it (Settings › Lidarr) update.
    var plainHTTPConsentRevision = 0
    /// T3: iOS's Local Network permission (asked at first launch by RootView, and before signing in).
    let localNetwork: LocalNetworkAccess
    // The request/settings state below is set from AppModel+Requests.swift (internal setters); views only read it.

    /// The owner's Lidarr, when connected. Kept in the Keychain next to the session.
    private(set) var lidarr: LidarrConnection?
    /// "Allow Magpie to change Lidarr" (G1): mirrors the write gate's persisted switch. Off by default.
    var changesAllowed: Bool
    /// Provisioning results and the main root folder for the connected Lidarr.
    var lidarrSetup: LidarrSetup? {
        didSet { if oldValue?.rootFolderPath != lidarrSetup?.rootFolderPath { mainLibraryInputsChanged() } }   // Y3 N1
    }
    /// The connected Lidarr's setup as last read (speed tier, root folders). Nil until read.
    var lidarrStatus: LidarrAudit? {
        didSet { if oldValue?.roots.map(\.path) != lidarrStatus?.roots.map(\.path) { mainLibraryInputsChanged() } }   // Y3
    }
    /// Round 34 L1 fix round 1 (M5): Try Again's read of Lidarr while it runs (AppModel+LidarrReach.swift).
    var lidarrRetry: Task<Void, Never>?
    /// Finds mode's setup for this Lidarr and Navidrome account (AppModel+Finds.swift). Nil unless both are connected.
    var findsSetup: FindsSetup? {
        didSet {
            syncFindsIdentity()
            syncLibraryScope()
            // Y3 N1: a Finds library or path mapping that arrived or changed may decide the main library.
            if oldValue?.library != findsSetup?.library || oldValue?.mapping != findsSetup?.mapping { mainLibraryInputsChanged() }
        }
    }
    /// The songs of the Finds library, as last read (`refreshFinds`).
    var findSongs: [Song] = [] { didSet { syncFindsIdentity() } }
    /// Finds let go (Not for me, Task 6.2c) that the Finds library may still list until its scan catches up:
    /// kept off the shelf until a read no longer lists them.
    @ObservationIgnored var lettingGoSongIds: Set<String> = []
    /// Finds already played on this account: they are no longer New finds.
    var playedFinds: Set<String> = []
    /// Try requests, newest last (from the runner).
    var requests: [MagpieRequest] = [] {
        didSet {
            syncRequestFinds()
            forgetEndedStarts()
        }
    }
    /// D6: a find that became ready went next in the queue; the in-app "Play now" banner (AppModel+Landing.swift).
    var playNowBanner: PlayNowBanner?
    /// R17: the library song each Ready request became, so rows showing it turn into it in place (RequestLinks.swift).
    var readySongs: [RequestID: Song] = [:]
    /// Wait screens on screen now, per request (a request's screen may be shown twice, e.g. sheet and Requests).
    @ObservationIgnored var waitScreens: [RequestID: Int] = [:]
    /// Requests already landed (D6): each lands once.
    @ObservationIgnored var landedRequests: Set<RequestID> = []
    /// Car Try it next with nothing to play first (final fix 2 B-M7): these start when they land on a still-idle queue.
    @ObservationIgnored var startsWhenLanded: Set<RequestID> = []
    @ObservationIgnored var bannerWatch: Task<Void, Never>?
    /// G8 "Count plays": scrobbling on (default) or off.
    var countPlays: Bool
    /// Whether an optional ListenBrainz token is saved.
    var hasListenBrainzToken = false
    /// Round 23 (D192): the owner's slskd, when connected (Keychain; AppModel+Slskd), and "Allow Magpie to change
    /// Soulseek" for it (off by default, per slskd).
    var slskd: SlskdConnection?
    var slskdChangesAllowed = false
    @ObservationIgnored var slskdStore: any SlskdConnectionStoring = SlskdConnectionStore.standard {
        didSet { wrapHubStores() }   // Round 43 I2 (D660): a store set later (tests) is switched too
    }
    /// Round 24 (D217–D221): "Keep Soulseek connected" (AppModel+SlskdKeepConnected).
    let slskdKeep = SlskdKeepConnectedState()
    /// Round 41 A2 (D605): the optional AudioMuse-AI connection (AppModel+AudioMuse).
    let audioMuseState = AudioMuseState()
    /// Round 41 A3 (D608–D613): the sets under playlists and the smart playlist's length and sheet (AppModel+Suggestions).
    let suggestionsState = SuggestionsState()
    /// Round 41 A4 (D615–D620): lines songs up behind a queue that is nearly done (AppModel+KeepPlaying).
    let keepPlaying = KeepPlaying()
    #if DEBUG
    /// Round 41 A4 fix round 1 (M2): how often the offline catalogue was built (hosted tests).
    @ObservationIgnored var offlineCatalogBuilds = 0
    #endif
    // Round 32 K1
    /// Round 32 K1 (owner, 2026-12-06, Q3; D436): this device's "Share sign-ins with your other devices" and the moves
    /// it makes (Accounts/AppModel+SignInSharing.swift), and the choice as the switch shows it.
    @ObservationIgnored var signInSharing = SignInSharing.standard
    var sharesSignIns = SignInSharing.standard.isOn
    // Round 32 K1 end
    /// ListenBrainz refused the saved token (401) when plays were sent to it (T17); cleared when one is saved again.
    var listenBrainzRejected = false
    /// Changes whenever the token is saved, replaced or removed: Home's "Made for you" reads again (Task 7.1c).
    var listenBrainzTokenGeneration = 0
    /// Home's "Made for you" shelf for the saved token (AppModel+MadeForYou.swift). Empty without a token.
    var madeForYouShelf: [MadeForYou.Playlist] = []
    /// Home's feed for the signed-in account (P5, HomeFeed.swift).
    @ObservationIgnored var homeFeedSlot: HomeFeed?
    // Round 27 H
    /// Round 27 H (D297): the account's flow plays as last loaded or noted (AppModel+FlowPlays.swift).
    @ObservationIgnored var flowPlaysSlot: (scope: String, plays: [String: Date])?
    // Round 27 H end
    /// B1: recommended artists' pictures (AppModel+OutsideArt.swift).
    @ObservationIgnored var recommendedArtSlot: OutsideArtLoader?
    /// B1: the outside pictures' disk cache (one per account).
    @ObservationIgnored var outsideArtDiskSlot: OutsideArtDiskCache?
    /// B1 fix round: Recommended's pictures, fetched behind its pull to refresh.
    @ObservationIgnored var recommendedPictures: Task<Void, Never>?
    /// Round 14 A6: Home's provided sections (Recommended, Trending…); none until round 14 A4 supplies a provider.
    var homeAurralShelves: any HomeAurralShelves = NoHomeAurralShelves()
    /// Round 14 A4: Trending, Recommended and Discover playlists, each loaded on its own and kept on disk
    /// (AppModel+AurralFeeds.swift); also Home's provider (set in `init`).
    @ObservationIgnored var aurralFeeds: AurralFeeds!
    /// Round 14 A3: the outside songs' menus, the pending playlist adds and this session's previews
    /// (AppModel+SongActions.swift).
    let songActions = SongActions()
    /// Round 15 C3 (D137–D138): a rejected find's playlist clean-ups and their short history (AppModel+FindCleanup.swift).
    let letGo = LetGoState()
    /// Round 15 C3 (D146): the singles switch's journal and switcher for the connected Lidarr (built with the runner).
    @ObservationIgnored var singlesSwitcher: SinglesSwitcher?
    /// Round 12 Y3: the library Home, Library, Search and the car read (`AppModel+LibraryScope.swift`); nil for all.
    var libraryScope: [Int]?
    /// Round 44 L1 (D697): where each letter starts in the server-paged lists, kept for the session (`AppModel+LetterFilter.swift`).
    @ObservationIgnored let letterPositions = LetterPositionStore()
    /// Changes each time the server answers again after it didn't: Home reads what failed (P5).
    var serverAnsweredGeneration = 0
    /// The match-index read a change of library scope started (`syncLibraryScope`), so its requests can be waited for.
    @ObservationIgnored var scopeIndexRefresh: Task<Void, Never>?
    /// The scene is active: requests poll every 5 s, otherwise every 30 s.
    var isForeground = true {
        didSet {
            if isForeground != oldValue { homeFeedForegroundChanged(isForeground) }   // P5: Home's retries
            guard isForeground, !oldValue else { return }
            hubCameToFront()   // Round 43 I2 (D660): `me` again, at most once a minute
            // I3: the Lidarr item may still have been unreadable when the session was restored.
            if session != nil, reloadKeychainItems() { rebuildRunner() }
            pollRequests()
        }
    }

    @ObservationIgnored private let store: any SessionStoring
    @ObservationIgnored private let lidarrStore: any LidarrConnectionStoring
    @ObservationIgnored let tokenStore: any ListenBrainzTokenStoring
    /// Round 12 Y6: Discover (Aurral), AppModel+Discover.swift.
    let discover: DiscoverState
    @ObservationIgnored let setupStore: LidarrSetupStore
    @ObservationIgnored let findsStore: FindsSetupStore
    /// R18: Add with my defaults, When you add an artist, and the Keep a menu asked for (AppModel+NewMusic.swift).
    @ObservationIgnored let newMusic: NewMusicSettings
    @ObservationIgnored let gateDefaultsSuite: String?
    @ObservationIgnored let gateDefaults: UserDefaults
    @ObservationIgnored let appDefaults: UserDefaults
    /// Where the change log, ledger and requests live (Application Support/Magpie).
    @ObservationIgnored let dataDirectory: URL
    /// The ledger and requests of the connected Lidarr (scoped by `LidarrClient.instanceScope`, so another
    /// server's ids are never acted on). Rebuilt with the runner; the ledger re-reads its file on every call.
    @ObservationIgnored var ledger: Ledger?
    @ObservationIgnored var requestStore: RequestStore?
    @ObservationIgnored var gate: LidarrWriteGate?
    @ObservationIgnored var runner: RequestRunner?
    /// Y4 fix I2: Downloads in Lidarr's no-progress clock, per Lidarr (`instanceScope`), kept when the page closes.
    @ObservationIgnored var lidarrDownloadsWatch: (scope: String, watch: QueueStallWatch)?
    /// Y4 fix N2: which downloads Lidarr itself grabbed (history lookups, cached), per Lidarr.
    @ObservationIgnored var lidarrDownloadsGrabs: (scope: String, grabs: GrabCache)?
    /// Y4 fix I3: stalled and failed rows at the page's last read (the Settings row's summary); nil before one.
    var lidarrDownloadsAttention: Int?
    @ObservationIgnored var runnerTasks: [Task<Void, Never>] = []
    @ObservationIgnored var pollTask: Task<Void, Never>?
    @ObservationIgnored var pollGeneration = 0
    @ObservationIgnored let playCounting: PlayCounting
    /// The ReplayGain mode the player levels songs with; kept in step with `preferences.playback.replayGain`.
    @ObservationIgnored let replayGainBox: ReplayGainBox
    /// The scrobbling preferences the player reads at every check (Task 15); built before `player`.
    @ObservationIgnored let scrobbleSettings: ScrobbleSettings
    /// Where plays go (Navidrome and/or ListenBrainz) and the queue of those not sent yet (T17).
    @ObservationIgnored let scrobbles: ScrobbleRouter
    /// D29: what the player treats as a find (never scrobbled). Kept in step with `findsSetup` and `findSongs`.
    @ObservationIgnored let findsIdentity = FindsIdentity()
    /// R12: the swipe toast, the Add to playlist sheet a swipe asks for, the replace question, the collection popup.
    @ObservationIgnored let queueActions = QueueActions()
    @ObservationIgnored var findPlaysWatch: Task<Void, Never>?
    /// The Finds library's song ids for the current account and library, as last read or saved
    /// (`findSongIdsKey`); `ids` nil when never read. Keyed so another account or library reloads it.
    @ObservationIgnored var findIdsCache: (key: String, ids: Set<String>?)?
    @ObservationIgnored let notifications: Bool
    /// The library's match index for the signed-in server and account (nil when signed out).
    @ObservationIgnored private(set) var matchIndex: MatchIndexStore?
    @ObservationIgnored private var matchIndexTask: Task<Void, Never>?
    @ObservationIgnored private let matchIndexDirectory: URL?
    @ObservationIgnored private var musicBrainzClient: MusicBrainzClient?
    @ObservationIgnored private var musicBrainzHubBase: URL?   // Round 43 I2: the mode it was made for
    /// R19: what the outside artist and album pages read from MusicBrainz, in memory for this session only.
    @ObservationIgnored var outsideCatalogStore: OutsideCatalog?
    @ObservationIgnored let lidarrTopSongsSession = LidarrTopSongsSession()   // Round 26 K2 (D264)
    // Round 27 D1: Discover's saved rows and pages (AppModel+DiscoverSnapshot.swift, D283); removed with D90's feeds
    // file in `forgetDiscoverReads` (sign-out, Aurral sign-out, another Aurral user).
    @ObservationIgnored let discoverSnapshots = DiscoverSnapshotStore()
    // Round 27 R
    /// Settings › Lidarr › Missing albums: the last search's answer and a Clear all's run (AppModel+MissingAlbums, D290–D292).
    let missingAlbums = MissingAlbumsState()
    // Round 27 R end
    // Round 27 D2
    /// Round 27 D2 fix round 1 (I3, D319): the chart flows (Aurral playlist ids) being sent right now, by hand (Refresh
    /// now, Songs: N) or by keeping up; one at a time per flow (AppModel+ChartFlows.swift).
    @ObservationIgnored var chartFlowsSending: Set<String> = []
    // Round 27 D2 end
    /// Spaces the app's `api.listenbrainz.org` calls ("Made for you"); labs search never waits on it.
    @ObservationIgnored let listenBrainzLimiter = RateLimiter(perSecond: 2)
    @ObservationIgnored private var unlockObserver: NSObjectProtocol?
    /// What the preferences read as at a launch before first unlock (UserDefaults unreadable); nil otherwise (T23).
    @ObservationIgnored var preferencesReadLocked: Preferences?
    @ObservationIgnored let transport: HTTPTransport
    @ObservationIgnored private let probeTransport: HTTPTransport
    // Round 43 I2 (owner, 2026-12-18; D658–D663): Magpie server mode (App/Hub). The main, probe and preview transports are
    // bound to the server through `HubTransport` (inside the offline gate, so the gate still sees the bare ping and the
    // login); the sign-in stores are switched by `hub.box`.
    let hub: HubState
    #if DEBUG
    /// Tests: the transport a test passed in, under the offline gate's and the Magpie server's wrappers.
    @ObservationIgnored let injectedTransportForTesting: HTTPTransport
    #endif
    // Round 43 I2 end
    @ObservationIgnored private let box: ClientBox
    @ObservationIgnored private var reconnectTask: Task<Bool, Never>?
    @ObservationIgnored private var reconnectGeneration = 0
    /// Bumped by sign-in, a resumed session and sign-out: a sign-out's late clean-up only runs while it is unchanged.
    @ObservationIgnored private var sessionGeneration = 0
    /// This build's ATS allows plain http anywhere (every build since T2; the consent gate is the control). False:
    /// a build without arbitrary loads, where `atsBlocksPlainHTTP` pre-refuses.
    @ObservationIgnored var atsAllowsArbitraryLoads = AppModel.bundleAllowsArbitraryLoads()
    @ObservationIgnored private var errorWatch: Task<Void, Never>?
    /// Hosted tests never meet the system prompt or the host's real connection.
    static let isHostedTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    @ObservationIgnored let network: any NetworkStatusProviding
    /// The quality stream URLs are built with; set before `player`, which is built before `self` is usable.
    @ObservationIgnored let qualityBox = QualityBox(.original)
    @ObservationIgnored var qualityWatch: Task<Void, Never>?
    @ObservationIgnored var hintWatch: Task<Void, Never>?
    @ObservationIgnored var shownTranscodeHint = false
    /// A footnote under the Now Playing scrubber (the transcode fallback); nil when none.
    var playbackHint: String?
    // Round 27 P
    /// The song `playbackHint` was raised for: a new current song clears it (D276, AppModel+Playback.swift).
    @ObservationIgnored var playbackHintSongId: String?
    // End Round 27 P
    // Round 27 L
    /// The lyrics asked for each song played, kept for the pane, and Find lyrics online (D310–D313, AppModel+Lyrics.swift).
    @ObservationIgnored let lyricsKeeper = LyricsKeeper()
    /// The watcher that asks the server for each new song's lyrics (D310).
    @ObservationIgnored var lyricsWatch: Task<Void, Never>?
    // End Round 27 L
    // Round 27 A
    /// The running Automix / Play top songs builder (AppModel+Automix.swift, D304, D307).
    @ObservationIgnored let queueBuilder = QueueBuilder()
    // End Round 27 A
    /// Whether the server answered last time it was tried (Task 14): Automatic offline mode follows it.
    var serverReachable = true { didSet { offlineInputsChanged() } }
    /// Offline as the URLs and the scrobbler read it, and Automatic mode's bookkeeping (AppModel+Offline.swift).
    @ObservationIgnored let offlineBox = OfflineBox()
    @ObservationIgnored let reachability = ReachabilityState()
    // Round 28 O1
    /// Round 28 O1 (owner, 2026-11-15): every transport the app owns sends through this gate (D328, AppModel+Offline).
    @ObservationIgnored let offlineGate = OfflineGate()
    // Round 28 O1 end
    // Round 29 E1
    /// Round 29 E1 (owner, 2026-11-23, D376–D383): Aurral only's state beside the session, and the switch's journal
    /// (AppModel+LibrarySource.swift, AppModel+LibrarySwitch.swift).
    @ObservationIgnored let librarySource: LibrarySourceState
    // Round 29 E1 end
    // Round 32 C1
    /// Round 32 C1 fix round 1 (task review I2, D433): a sign-in is saved (or the locked Keychain can't say yet), so a
    /// launch isn't this install's first sign-in.
    var hasSavedSignIn: Bool { if case .none = store.load() { false } else { true } }
    // Round 32 C1 end
    // Round 29 E3
    /// Round 29 E3 (owner, 2026-11-23, Q4; D389, D390): favourites in Aurral only, mirrored into the Navidrome kept
    /// beside it (AppModel+FavouriteMirror.swift).
    @ObservationIgnored let favouriteMirror = FavouriteMirrorState()
    /// The session's generation: the mirror's work stops at a sign-out or a library switch.
    var favouriteMirrorGeneration: Int { sessionGeneration }
    // Round 29 E3 end
    // Round 29 E4
    /// Round 29 E4 (owner, 2026-11-23, D391–D395): getting music through Aurral in Aurral only: what Magpie knows about
    /// Aurral's sources, the user's activity and the requests this phone sent (AppModel+AurralSources.swift,
    /// AppModel+AurralRequests.swift).
    let aurralGetting = AurralGettingState()
    // Round 29 E4 end
    // Round 30 A
    /// Round 30 A (owner item 10, 2026-11-30; D401): Quick access on plays that count (AppModel+QuickAccessPlays.swift):
    /// a page's tap until its queue starts, then the album or playlist armed for the songs it queued.
    @ObservationIgnored var pendingQuickAccessPlay: RecentPlay?
    @ObservationIgnored var quickAccessArm: QuickAccessArm?
    // Round 30 A end
    // Round 47 C2
    /// Round 47 C2 (owner item 4, 2026-12-29; D738): the played lately entry whose queue is playing; the car's pending
    /// play waits in `quickAccessArm` (AppModel+QuickAccessPlays.swift, AppModel+PlayedLately.swift).
    @ObservationIgnored var playedLatelyQueue: PlayedLatelyQueue?
    // Round 47 C2 end
    // Round 30 D
    /// Round 30 D (owner, 2026-11-30): Your flows' Random order, one per launch, dealt again on Home's pull to refresh
    /// and on choosing Random; the phone's Home and the car's share it (AppModel+FlowPlays.swift, D414).
    @ObservationIgnored var makeFlowsShuffleSeed: () -> UInt64 = { UInt64.random(in: .min ... .max) }
    @ObservationIgnored var flowsShuffleSeed = UInt64.random(in: .min ... .max)
    // Round 30 D end
    // Round 32 I3
    /// Round 32 I3 (owner, 2026-12-06; D493): the app's windows, so each request shows in the window that asked for it
    /// (App/Screens/Shared/AppWindows.swift).
    @ObservationIgnored let windows = AppWindows()
    // Round 32 I3 end
    /// Downloads for the signed-in scope (AppModel+Downloads.swift); nil when signed out.
    @ObservationIgnored var downloads: DownloadManager?
    /// What the player plays from the phone (Task 13); set from `downloads.localFiles`, built before `player`.
    @ObservationIgnored let localFiles = LocalFilesBox()
    @ObservationIgnored var preDownloadWatch: Task<Void, Never>?
    @ObservationIgnored var cacheUpkeep: Task<Void, Never>?
    /// Tests: the cache limit in bytes instead of the preference's.
    @ObservationIgnored var cacheLimitOverride: Int64?
    /// The last queue state the pre-download watcher acted on (tests wait for it).
    @ObservationIgnored var preDownloadSnapshot: PreDownloadSnapshot?
    /// How long eviction waits after a pre-download lands, so a run of them costs one pass (tests shorten it).
    @ObservationIgnored var cacheEvictionDebounce: Duration = .milliseconds(500)
    @ObservationIgnored var cacheEviction: Task<Void, Never>?
    #if DEBUG
    /// Tests: runs at the start of each cache upkeep, before anything is removed.
    @ObservationIgnored var beforeCacheUpkeepForTesting: (@MainActor () async -> Void)?
    #endif
    @ObservationIgnored let audioFetcher: any AudioFetching
    /// R1: the background session's fetcher (nil in hosted tests, unless one is injected).
    @ObservationIgnored let backgroundAudioFetcher: (any ResumableAudioFetching)?
    /// The last stopped manager's cancel-settle-erase; the next manager starts after it.
    @ObservationIgnored var downloadsTeardown: Task<Void, Never>?
    @ObservationIgnored var favouritesSync: Task<Void, Never>?
    /// How long starring pauses before "Keep favourites downloaded" syncs (tests shorten it).
    @ObservationIgnored var favouritesDebounce: Duration = .seconds(2)
    #if os(iOS)
    @ObservationIgnored private var nowPlaying: NowPlayingBridge?
    #endif

    /// - Parameter matchIndexDirectory: where match-index snapshots go (Application Support); nil keeps
    ///   them in memory only (tests).
    /// - Parameter dataDirectory: where the Lidarr change log, ledger and requests go; nil uses a fresh
    ///   temporary folder (tests).
    /// - Parameter gateDefaultsSuite: UserDefaults suite of the "Allow Magpie to change Lidarr" switch (nil: standard).
    init(store: any SessionStoring = SessionStore.standard,
         lidarrStore: any LidarrConnectionStoring = LidarrConnectionStore.standard,
         tokenStore: any ListenBrainzTokenStoring = ListenBrainzTokenStore.standard,
         aurralStore: any AurralConnectionStoring = AurralConnectionStore.standard,
         matchIndexDirectory: URL? = URL.applicationSupportDirectory,
         dataDirectory: URL? = URL.applicationSupportDirectory,
         gateDefaultsSuite: String? = nil,
         transport: HTTPTransport = URLSessionTransport(),
         probeTransport: HTTPTransport = URLSessionTransport(timeout: 6),
         engine: (any PlaybackEngine)? = nil,
         previewEngine: (any PreviewEngine)? = nil,
         previewTransport: HTTPTransport? = nil,
         defaults: UserDefaults = .standard,
         theme: Theme = Theme(),
         systemNowPlaying: Bool = true,
         notifications: Bool = true,
         localNetworkProber: (any LocalNetworkProbing)? = nil,
         network: (any NetworkStatusProviding)? = nil,
         audioFetcher: (any AudioFetching)? = nil,
         backgroundAudioFetcher: (any ResumableAudioFetching)? = nil,
         protectedDataAvailableAtLaunch: Bool? = nil,
         hubStore: (any HubConnectionStoring)? = nil) {
        let box = ClientBox()
        // Round 43 I2 (D659, D660): a saved Magpie server switches the stores before anything below reads them.
        let hubStore = hubStore ?? Self.defaultHubStore()
        let hubBox = HubBox()
        let hubSaved = Self.primeHub(hubBox, from: hubStore, defaults: defaults)
        let store: any SessionStoring = HubSwitchedSessionStore(direct: store, box: hubBox)
        let lidarrStore: any LidarrConnectionStoring = HubSwitchedLidarrStore(direct: lidarrStore, box: hubBox)
        let tokenStore: any ListenBrainzTokenStoring = HubSwitchedTokenStore(direct: tokenStore, box: hubBox)
        let aurralStore: any AurralConnectionStoring = HubSwitchedAurralStore(direct: aurralStore, box: hubBox)
        self.hub = HubState(box: hubBox, store: hubStore,
                            direct: HubDirectStores(session: (store as? HubSwitchedSessionStore)?.direct ?? store,
                                                    lidarr: (lidarrStore as? HubSwitchedLidarrStore)?.direct ?? lidarrStore,
                                                    token: (tokenStore as? HubSwitchedTokenStore)?.direct ?? tokenStore,
                                                    aurral: (aurralStore as? HubSwitchedAurralStore)?.direct ?? aurralStore))
        #if DEBUG
        self.injectedTransportForTesting = transport
        #endif
        // Round 43 I2 end
        self.audioFetcher = audioFetcher ?? URLSessionAudioFetcher()
        self.backgroundAudioFetcher = backgroundAudioFetcher ?? (Self.isHostedTest ? nil : BackgroundAudioFetcher.shared)
        self.store = store
        self.lidarrStore = lidarrStore
        self.tokenStore = tokenStore
        self.discover = DiscoverState(store: aurralStore)
        self.matchIndexDirectory = matchIndexDirectory
        self.lidarr = lidarrStore.load()
        // Round 28 O1 (D328): the main and probe transports through the offline gate.
        // Round 43 I2 (D660): each bound to the Magpie server inside the gate (passes everything through in direct mode).
        let mainHub = HubTransport(transport), probeHub = HubTransport(probeTransport)
        let gatedTransport = GatedTransport(mainHub, gate: offlineGate, role: .main)
        self.transport = gatedTransport
        self.probeTransport = GatedTransport(probeHub, gate: offlineGate, role: .probe)
        // Round 28 O1 end
        self.box = box
        self.theme = theme
        let preferencesStore = PreferencesStore(defaults: defaults)
        self.preferencesStore = preferencesStore
        let preferences = preferencesStore.load()
        self.preferences = preferences
        self.preferencesReadLocked = Self.protectedDataAvailable(protectedDataAvailableAtLaunch) ? nil : preferences
        self.notifications = notifications
        let data = dataDirectory ?? FileManager.default.temporaryDirectory.appending(path: "magpie-\(UUID().uuidString)")
        self.dataDirectory = data
        self.librarySource = LibrarySourceState(journal: LibrarySwitchJournalFile(root: data))   // Round 29 E1 (D379)
        self.gateDefaultsSuite = gateDefaultsSuite
        self.gateDefaults = gateDefaultsSuite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        self.changesAllowed = false
        self.appDefaults = defaults
        // Hosted tests never meet the system prompt (C-I1's environment check).
        let prober = localNetworkProber ?? (Self.isHostedTest ? NotNeededProber() : NWBrowserLocalNetworkProber())
        self.localNetwork = LocalNetworkAccess(prober: prober, defaults: defaults)
        self.setupStore = LidarrSetupStore(defaults: defaults)
        self.findsStore = FindsSetupStore(defaults: defaults)
        self.newMusic = NewMusicSettings(defaults: defaults)
        self.countPlays = defaults.object(forKey: Self.countPlaysKey) as? Bool ?? true
        self.hasListenBrainzToken = tokenStore.load() != nil
        let counting = PlayCounting(on: defaults.object(forKey: Self.countPlaysKey) as? Bool ?? true)
        self.playCounting = counting
        let replayGain = ReplayGainBox(preferences.playback.replayGain)
        self.replayGainBox = replayGain
        let scrobbleSettings = ScrobbleSettings(preferences.scrobbling)
        self.scrobbleSettings = scrobbleSettings
        #if DEBUG
        let pinned = UITestNetworkPin.status(arguments: ProcessInfo.processInfo.arguments)   // UI tests only (T23)
        #else
        let pinned: NetworkStatus? = nil   // review M3: Release never honours the pin
        #endif
        let network = network ?? (Self.isHostedTest ? FixedNetwork() : pinned.map(FixedNetwork.init) ?? NetworkMonitor())
        self.network = network
        let findsIdentity = self.findsIdentity
        let scrobbles = ScrobbleRouter(
            box: box, counting: counting, findsIdentity: findsIdentity, settings: scrobbleSettings,
            queue: ScrobbleQueue(fileURL: ScrobbleQueue.defaultURL(in: data)),
            // Round 28 O1 (D328): the gated transport, not the parameter.
            listenBrainz: { [tokenStore, transport = gatedTransport, listenBrainzLimiter, hubBox] in   // the token is read at send time
            // Round 28 O1 end
                // Round 43 I2 (D660, D-P27): through the Magpie server's ListenBrainz in that mode (its placeholder
                // token; none while direct plays wait for their own account).
                tokenStore.load().map { ListenBrainzClient(transport: transport, token: $0, limiter: listenBrainzLimiter,
                                                           clientVersion: Self.marketingVersion, hubBase: hubBox.active?.base) }
            },
            isOffline: { [offlineBox] in offlineBox.isOffline })
        self.scrobbles = scrobbles
        // Round 30 A (D401): the player's counted plays are seen before the router's Count plays check.
        let countedPlays = CountedPlayTap(scrobbles)
        // Round 30 A end
        self.player = Player(engine: engine ?? AVQueueEngine(),
                             scrobbler: countedPlays,   // Round 30 A (D401)
                             urls: NavidromeStreamURLs(box: box, quality: self.qualityBox,
                                                       localURL: { [localFiles, offlineBox] in
                                                           localFiles.url(for: $0, includingFailed: offlineBox.isOffline)
                                                       },
                                                       localFailed: { [localFiles] in localFiles.markFailed($0, damaged: $1) },
                                                       isOnline: { [offlineBox] in network.status.isConnected && !offlineBox.isOffline },
                                                       isOffline: { [offlineBox] in offlineBox.isOffline }),
                             isFind: { findsIdentity.isFind($0) },
                             gain: { replayGain.mode.volume(for: $0.replayGain) },
                             scrobbleRule: { scrobbleSettings.value.rule },
                             modes: .defaults(defaults))   // Round 42 (D630): Shuffle and Repeat are remembered
        self.sleepTimer = SleepTimer(player: player)
        self.previewPlayer = PreviewPlayer(engine: previewEngine ?? AVPreviewEngine(), mainPlayer: player)
        // Round 28 O1 (D328): previews and Aurral's image proxy through the offline gate.
        // Round 43 I2 (D660): bound to the Magpie server too (Aurral's open routes are the server's in that mode).
        let previewHub = HubTransport(previewTransport ?? PreviewResolver.defaultTransport())
        self.previewTransport = GatedTransport(previewHub, gate: offlineGate, role: .outside)
        // Round 28 O1 end
        // Round 43 I2 (D660): the three transports take the credential together; a `signed_out` answer returns to sign-in.
        for bound in [mainHub, probeHub, previewHub] {
            bound.setOnSignedOut(hubSignedOutHandler)
            hub.bind(bound)
        }
        finishHubLaunch(hubSaved)
        // Round 43 I2 end
        applyEngineWindow()
        countedPlays.setOnCounted { [weak self] in self?.noteCountedPlay($0) }   // Round 30 A (D401)
        localFiles.setOnDamaged { [weak self] in self?.downloads?.dropBadFile(songId: $0) }
        scrobbles.setOnListenBrainzRejected { [weak self] in Task { @MainActor in self?.listenBrainzRejected = true } }
        offlineInputsChanged()   // Offline mode On from the last run
        startReachability()   // Round 28 O1 (D324, D326): the machine, the network and Low Power Mode
        #if os(iOS)
        if systemNowPlaying {
            nowPlaying = NowPlayingBridge(
                player: player,
                artworkURL: { _ in nil },   // superseded by `artworkImage` (P4)
                onLike: { [weak self] song in Task { await self?.toggleStar(song) } },
                isLiked: { [weak self] song in self?.isStarred(song) ?? song.starred },
                artworkImage: { [weak self] song in await self?.nowPlayingArtwork(song) },   // P4
                previewArtwork: { [weak self] item in await self?.previewArtwork(item, side: 200) },   // C1 (D127)
                preview: previewPlayer)   // round 14 A2
        }
        #endif
        watchPlaybackErrors()
        watchPlaybackQuality()
        watchFindPlays()
        watchBanner()
        wirePreviews()
        wireAurralFeeds()   // round 14 A4
        readLidarrPermissions()
        readSlskdConnection()   // R23 (D192)
        readAudioMuseConnection()   // R41 A2 (D605)
        suggestionsState.attach(appDefaults)   // R41 A3 (D613)
        watchLyrics()   // Round 27 L (D310)
        watchAurralConnection()   // Round 29 E1 (D378)
        keepPlaying.attach(self, defaults: defaults)   // Round 41 A4 (D615)
    }

    isolated deinit {
        qualityWatch?.cancel()
        hintWatch?.cancel()
        preDownloadWatch?.cancel()
        lyricsWatch?.cancel()   // Round 27 L (D310)
        // Round 28 O1
        reachability.inputsWatch?.cancel()
        reachability.timer?.cancel()
        // Round 28 O1 end
        librarySource.connectionWatch?.cancel()   // Round 29 E1
    }

    /// The write switch and setup of the connected Lidarr (both are kept per instance).
    private func readLidarrPermissions() {
        // Round 32 K1
        forgetLidarrPermissionsIfChangedElsewhere()   // fix round 1 (KM4): connected again on another device
        // Round 32 K1 end
        if let scope = lidarrScope, let lidarr {
            changesAllowed = gateDefaults.bool(forKey: LidarrWriteGate.enabledKey(scope: scope))
            lidarrSetup = setupStore.load(base: lidarr.base, scope: scope)
        }
    }

    // Round 32 K1
    // Fix round 1: these read the private stores and set the session, so they live here (the rest of sign-in sharing is
    // in Accounts/AppModel+SignInSharing.swift).

    /// Fix round 1 (KM4): the Lidarr in the Keychain isn't the connection this device last saw (connected again on
    /// another device, even at the same address): this device's Allow changes and set-up for it are forgotten before
    /// they are read, so it starts with changes off.
    func forgetLidarrPermissionsIfChangedElsewhere() {
        guard lidarr != nil, lidarrStore.changedElsewhere() else { return }
        forgetLidarrPermissions()
    }

    /// Fix round 1 (TR-M2, KL4): at launch, a sharing device whose account was signed out everywhere, or replaced by
    /// another account, on another device cleans up here exactly as signing out here would (downloads, finds, the queue,
    /// ledgers, artwork, the account's settings, this device's Aurral session), and stays sharing. It removes nothing
    /// from iCloud and sends nothing to the music server.
    ///
    /// Fix round 2 (N2): only on firm evidence (`SessionStoring.accountRead`): both shared items cleanly absent, or a
    /// whole, fingerprint-matched session for another account. A read error, a half-synced pair or junk does nothing.
    /// (m1, m2): the shared flag is never touched; the clean-up runs with the sign-in stores held to this device's own
    /// items in memory (`SignInSharing.whileLocalOnly`), so a kill part-way leaves sharing as it was and no token is
    /// copied anywhere.
    func reconcileSharedAccount() {
        guard session == nil, signInSharing.isOn, let here = store.accountHere() else { return }
        switch store.accountRead() {
        case .absent:
            break
        case .account(let account) where account != here:
            break
        case .account, .unknown:
            return
        }
        let endpoint = ServerEndpoint(bases: [here.base])
        let credentials = NavidromeCredentials(username: here.username, password: "")
        session = Session(client: NavidromeClient(endpoint: endpoint, credentials: credentials, transport: transport),
                          endpoint: endpoint, credentials: credentials, activeBase: here.base, isAdmin: false)
        signInSharing.whileLocalOnly { signOut() }
    }
    // Round 32 K1 end

    /// Final review I3: a launch before first unlock (CarPlay cold start, prewarming) reads the Lidarr connection
    /// and the ListenBrainz token as absent. Reads them again; true when Lidarr turned up (the runner needs rebuilding).
    @discardableResult
    func reloadKeychainItems() -> Bool {
        let hasToken = tokenStore.load() != nil
        if hasToken != hasListenBrainzToken {   // no needless view updates
            hasListenBrainzToken = hasToken
            listenBrainzTokenChanged()
        }
        if slskd == nil { readSlskdConnection() }   // R23 (D192)
        if audioMuseState.connection == nil { readAudioMuseConnection() }   // R41 A2 (D605)
        guard lidarr == nil, let saved = lidarrStore.load() else { return false }
        lidarr = saved
        readLidarrPermissions()
        return true
    }

    /// Builds the shared model from what the Keychain holds. `-MagpieResetState YES` signs out first
    /// (UI tests: a full sign-out, which erases the account's downloads). `-MagpieCharacter classic|signature|immersive` picks the look.
    ///
    /// Final fix 2 C-I1 (G0): as the host of hosted unit tests (`XCTestConfigurationFilePath` set) it resumes no
    /// saved session and builds no runner, so tests never talk to whatever server the simulator is signed in to.
    /// A test opts in with `MAGPIE_TEST_HOST_RESTORE=1`.
    static func restore(store: any SessionStoring = SessionStore.standard, defaults: UserDefaults = .standard,
                        environment: [String: String] = ProcessInfo.processInfo.environment) -> AppModel {
        let uiTesting = defaults.string(forKey: "MagpieUITesting") == "YES"
        let resets = defaults.bool(forKey: "MagpieResetState")
        // Round 32 K1
        if resets { SignInSharing.standard.stopSharingHere(declining: false) }   // fix round 1 (KL6): clears stay local
        // Round 32 K1 end
        if resets { HubConnectionStore.standard.clear() }   // Round 43 I2: no Magpie server sign-in carries over either
        if resets, !uiTesting {
            store.clear()
            LidarrConnectionStore.standard.clear()
            SlskdConnectionStore.standard.clear()
            AudioMuseConnectionStore.standard.clear()   // R41 A2 (D605)
        }
        let model = AppModel(store: store, defaults: defaults, theme: savedTheme(defaults))
        // Round 32 K1
        model.finishSignInSharingMove()   // D437: a move a kill interrupted
        // Round 32 K1 end
        // UI tests (flake fix): a real sign-out of what the last test left, so its downloads (the audio store, pending
        // jobs, the background session's tasks) go too and each test starts with nothing downloaded or waiting.
        if resets, uiTesting {
            model.resumeSavedSession()
            if model.session != nil { model.signOut() }
            Self.forgetLiveChartMemory(defaults)   // Round 40 A3 fix round 2 (D637)
            store.clear()
            LidarrConnectionStore.standard.clear()
            SlskdConnectionStore.standard.clear()
            AudioMuseConnectionStore.standard.clear()   // R41 A2 (D605)
        }
        // UI tests only (with `-MagpieUITesting YES`): Home and Library back to their default layout, so a layout test
        // that failed half-way never leaves a section hidden for the next test.
        if defaults.string(forKey: "MagpieUITesting") == "YES", defaults.bool(forKey: "MagpieResetLayouts") {
            model.updatePreferences { $0.layout = .defaultValue }
        }
        if resumesSavedSession(environment: environment) { model.resumeSavedSession() }
        return model
    }

    /// False while the app is a unit-test host, unless the test opted in (C-I1).
    nonisolated static func resumesSavedSession(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] == nil || environment["MAGPIE_TEST_HOST_RESTORE"] == "1"
    }

    /// Starts using the saved session without waiting for the network, then connects in the background.
    /// If the Keychain is locked, waits for `protectedDataDidBecomeAvailable` and tries again.
    func resumeSavedSession() {
        // Round 29 E1 (D379): a switch a kill left unfinished is finished before any library read or phone list.
        if resumeLibrarySwitchIfNeeded() { return }
        openLibrary()
    }

    /// The saved library, opened (`resumeSavedSession` once no switch is left to finish).
    func openLibrary() {
        // Round 43 I2 (D660): a Magpie server item read once the Keychain is readable; `me` asked fresh.
        guard readHubBeforeOpening() else {
            isWaitingForUnlock = true
            observeUnlock()
            return
        }
        refreshHubMeSoon()
        // Round 43 I2 end
        // Round 32 K1
        reconcileSharedAccount()   // fix round 1 (TR-M2, KL4): an account gone or replaced elsewhere, cleaned up here
        // Round 32 K1 end
        // Round 29 E1
        let saved: SavedSession?
        switch store.load() {
        case .none:
            saved = nil
        case .unavailable:
            isWaitingForUnlock = true
            observeUnlock()
            return
        case .session(let s):
            saved = s
        }
        // D377: Aurral only needs no Navidrome account; its connection is read again if a locked launch missed it.
        if discover.connection == nil {
            if discover.store.isLocked() {
                isWaitingForUnlock = true
                observeUnlock()
                return
            }
            if let connection = discover.store.load() {
                discover.use(connection)
                discover.needsSignIn = connection.password == nil && connection.login == nil
            }
        }
        if librarySourceAtLaunch(navidromeSaved: saved != nil) == .aurralOnly, let connection = discover.connection {
            isWaitingForUnlock = false
            stopObservingUnlock()
            librarySource.navidromeBeside = saved
            guard session == nil else { return }
            return resumeAurralOnly(connection)
        }
        guard let saved else {
            isWaitingForUnlock = false
            return
        }
        // Round 29 E1 end
        isWaitingForUnlock = false
        stopObservingUnlock()
        guard session == nil else { return }
        // T2 fix C1: a saved address may predate consent (build 1, a reinstall); none usable → ask, send nothing.
        guard let made = makeClient(saved.endpoint, saved.credentials) else { return awaitConsent(for: saved) }
        savedSessionAwaitingConsent = nil
        sessionGeneration += 1
        let client = made.client
        session = Session(client: client, endpoint: saved.endpoint, credentials: saved.credentials,
                          activeBase: made.first, isAdmin: false)
        box.set(client)
        // O3: started now, so every call made meanwhile waits for it (`request`): one login per launch.
        let reconnecting = startReconnect(rebuildAlways: true)
        scrobbleQueueBelongs(to: navidromeScope)
        drainScrobblesSoon(after: reconnecting)   // plays queued last time (T17)
        startMatchIndex()
        startDownloads()
        reloadKeychainItems()
        rebuildRunner()
        Task { [weak self] in   // Y3: the server's libraries, once the launch's login is in
            _ = await reconnecting.value
            await self?.refreshMusicFolders()
        }
    }

    /// Protected data (the Keychain) became readable: retry the restore.
    func protectedDataBecameAvailable() {
        // Round 32 K1
        refreshSharesSignIns()   // fix round 2 (N1): the switch reads the flag again
        // Round 32 K1 end
        reloadScrobbleQueue()   // a launch before first unlock couldn't read it (T17 fix round 1)
        reloadPreferences()     // nor the preferences, so the car showed the default layout (T23)
        reloadReachabilityChoice()   // Round 28 O1 fix round 1 (security L5): nor Go offline automatically's choice
        // Round 29 E1 (D379): or a switch's journal, which waited with "Finishing the switch…". Crash hunt R29X2 (hunt
        // 2): only one waiting for unlock or whose run failed; a run under way (Try Again, or in the app) never twice.
        guard isWaitingForUnlock || ((librarySource.waitingForUnlock || librarySource.switchFailed)
                                     && librarySource.resuming == nil) else { return }
        resumeSavedSession()
    }

    // Round 29 E1
    /// D379: a switch's journal can't be read before first unlock: "Finishing the switch…" until then, never the old
    /// library, nothing read or sent.
    func waitForUnlockToFinishSwitch() {
        isWaitingForUnlock = false
        observeUnlock()
    }

    /// D377: Aurral only's library session at launch, as `resumeSavedSession` does for Navidrome. Blocked (signed out
    /// by Aurral, or waiting for the Aurral password's consent), no connect is tried and the phone's songs still play.
    private func resumeAurralOnly(_ connection: AurralConnection) {
        savedSessionAwaitingConsent = nil
        sessionGeneration += 1
        let made = aurralOnlySession(connection)
        session = made
        box.set(libraryBlock == nil ? made.client : nil)
        let reconnecting = libraryBlock == nil ? startReconnect(rebuildAlways: true) : nil
        scrobbleQueueBelongs(to: navidromeScope)
        drainScrobblesSoon(after: reconnecting)
        startMatchIndex()
        startDownloads()
        reloadKeychainItems()
        rebuildRunner()
    }

    /// Where the Navidrome session is kept (Aurral only keeps it for the favourite mirror, D378).
    var sessionStore: any SessionStoring { store }

    /// The client stream and artwork URLs are built from (nil: nothing streams; the phone's songs still play).
    var boxedClient: NavidromeClient? { box.client }
    func setBoxedClient(_ client: NavidromeClient?) { box.set(client) }

    /// A new library session, signed in now (first-run Aurral sign-in, D377): as `signIn` sets it.
    func beginSession(_ new: Session) {
        savedSessionAwaitingConsent = nil
        reconnectTask = nil
        sessionGeneration += 1
        libraryEdits.reset()
        advertisedExtensions = nil
        isWaitingForUnlock = false
        stopObservingUnlock()
        ArtworkCache.shared.removeAll()
        ArtworkReloads.shared.reset()
        session = new
        box.set(new.client)
        scrobbleQueueBelongs(to: navidromeScope)
    }

    /// The same library account's session with a new client (signed in to Aurral again, D378).
    func replaceSession(_ new: Session) {
        reconnectTask = nil
        session = new
        box.set(new.client)
    }

    func startMatchIndexNow() { startMatchIndex() }

    /// D379 (c): a switch ends the library session: playback stops and the queue clears; downloads, pre-downloads,
    /// page reads, the reconnect and the match index stop. Nothing is deleted or sent here.
    func endLibrarySessionForSwitch() {
        sleepTimer.cancel()
        queueBuilder.cancel()
        player.play([], startAt: 0)
        keepPlaying.forget(signingOut: false)   // R41 A4 (D618)
        playbackHint = nil
        stopDownloads(erase: false)
        stopMatchIndex(erase: false)
        reconnectTask = nil
        sessionGeneration += 1
        librarySource.refused = false
        librarySource.busyUntil = nil
        session = nil
        box.set(nil)
        libraryEdits.reset()
        advertisedExtensions = nil
        forgetLyrics()   // fix round 1 (task M5): the kept lyrics and the read under way
        homeFeedSlot?.stop()   // Home's reads of the old library stop (its saved shelves go in (d))
        homeFeedSlot = nil
    }

    // Round 43 I2
    /// Round 43 I2 (owner answer 7; §4.9 step 5, D691): the library ends for a switch between direct sign-ins and a
    /// Magpie server: playback pauses and the queue stays; downloads, pre-downloads, the reconnect and the match index
    /// stop. Nothing is deleted or sent (never `signOut()`).
    func endLibraryForModeSwitch() {
        sleepTimer.cancel()
        queueBuilder.cancel()
        if player.isPlaying { player.toggle() }
        playbackHint = nil
        stopDownloads(erase: false)
        stopMatchIndex(erase: false)
        reconnectTask = nil
        sessionGeneration += 1
        librarySource.refused = false
        librarySource.busyUntil = nil
        session = nil
        box.set(nil)
        libraryEdits.reset()
        advertisedExtensions = nil
        homeFeedSlot?.stop()
        homeFeedSlot = nil
    }

    /// Round 43 I2 (D660): every connection read again through the switched stores (Lidarr, slskd, AudioMuse-AI,
    /// ListenBrainz, Aurral), so each follows the mode. Nothing is written to any store.
    func reloadConnectionsForModeSwitch() {
        lidarr = lidarrStore.load()
        lidarrStatus = nil
        readLidarrPermissions()
        if lidarr == nil { changesAllowed = false; lidarrSetup = nil }
        readSlskdConnection()
        readAudioMuseConnection()
        let hasToken = tokenStore.load() != nil
        if hasToken != hasListenBrainzToken { hasListenBrainzToken = hasToken }
        listenBrainzTokenChanged()
        let aurral = discover.store.load()
        if aurral?.account != discover.connection?.account {
            discover.forgetReads()   // memory only: what is saved per account stays under its keys
            discover.use(aurral)
        }
    }

    /// Round 43 I2 (D659): the saved item read before the stores are (so a Magpie server's connections, never the direct
    /// ones behind them, are what `init` reads).
    /// Round 43 S43 I1 (D682): plain http to a public address without the owner's yes sets no credential (the item stays).
    nonisolated static func primeHub(_ box: HubBox, from store: any HubConnectionStoring, defaults: UserDefaults) -> HubConnection? {
        guard case .connection(let connection) = store.load() else { return nil }
        if connection.credential != nil,
           !PlainHTTPConsent(defaults: defaults, key: hubPasswordConsentKey).allows(connection.base) {
            box.set(.signedOut)
        } else if let credential = connection.credential, let saved = connection.me {
            box.set(.hub(HubBox.Active(base: connection.base, username: connection.username, credential: credential,
                                       me: saved.me(username: connection.username), carried: connection.carried)))
        } else {
            box.set(.signedOut)
        }
        return connection
    }

    /// Round 43 I2: the rest of the launch's Magpie server state, once the model exists.
    private func finishHubLaunch(_ saved: HubConnection?) {
        wrapHubStores()
        hub.connection = saved
        guard let saved else { return }
        if let active = hub.box.active {
            hub.setCredential(HubCredential(base: active.base, token: active.credential.deviceToken))
            syncHubMode()
        } else {
            hub.signedOutNotice = saved.credential == nil
        }
    }

    /// Round 43 I2 (D660): slskd's and AudioMuse-AI's stores are settable (tests); each is switched by `hub.box` too.
    func wrapHubStores() {
        if !(slskdStore is HubSwitchedSlskdStore) { slskdStore = HubSwitchedSlskdStore(direct: slskdStore, box: hub.box) }
        audioMuseState.hubBox = hub.box
    }
    // Round 43 I2 end

    /// D379 (d), fix round 1 (task M3): where the match index's snapshots are (the switch deletes only the old one's).
    var matchIndexDirectoryForSwitch: URL? { matchIndexDirectory }

    /// D381: the gate's ping, login and Aurral-connect allowances name the active library's addresses.
    private func syncOfflineGateLibrary() {
        offlineGate.setLibraryBases(session.map { $0.endpoint.bases })
    }
    // Round 29 E1 end

    private func observeUnlock() {
        #if os(iOS)
        guard unlockObserver == nil else { return }
        unlockObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.protectedDataBecameAvailable() }
            } else {
                Task { @MainActor in self?.protectedDataBecameAvailable() }
            }
        }
        #endif
    }

    private func stopObservingUnlock() {
        if let unlockObserver { NotificationCenter.default.removeObserver(unlockObserver) }
        unlockObserver = nil
    }

    // MARK: - Sign in / out

    /// Tries each address in order; the first that answers is used. Saves to the Keychain on success.
    func signIn(urls: [URL], username: String, password: String) async throws {
        guard !urls.isEmpty else { throw SignInError.noAddress }
        forgetSignedOutHub()   // Round 43 I2 (D-P10): signing in directly leaves a signed-out Magpie server's form
        leaveOfflineModeForSignIn()   // Round 28 O1 fix round 1 (security H1): signing in is an explicit act
        // H4: when ATS would refuse every address, say so before anything is tried.
        let blocked = urls.filter(atsBlocks)
        guard blocked.count < urls.count else {
            throw SignInError.unreachable(blocked.map { ProbeFailure(url: $0, error: Self.atsError($0)) })
        }
        // Security H2: the password never goes over plain http to a public address without the owner's say-so.
        // Every address is checked (T2 fix C1): all of them are saved, and a later build may reach them.
        let unencrypted = urls.filter { !plainHTTPConsent.allows($0) }
        guard unencrypted.isEmpty else { throw PlainHTTPConsentRequired(urls: unencrypted) }
        let endpoint = ServerEndpoint(bases: urls)
        // T3: the Local Network prompt (if not answered yet) comes before the first request to a home address.
        _ = await localNetwork.ensureAccess(for: urls)
        var failures: [ProbeFailure] = []
        var reached: URL?
        for base in urls {
            if atsBlocks(base) {
                failures.append(ProbeFailure(url: base, error: Self.atsError(base)))
            } else if let error = await probe(base) {
                var failure = ProbeFailure(url: base, error: error)
                if ServerAddress.needsLocalNetworkPermission(base), Self.isConnectionError(error) {
                    failure.localNetworkDenied = await localNetwork.checkDenied(for: base)
                }
                failures.append(failure)
            } else {
                reached = base
                break
            }
        }
        guard let base = reached else { throw SignInError.unreachable(failures) }
        let credentials = NavidromeCredentials(username: username, password: password)
        guard let client = makeClient(Self.preferring(base, in: endpoint), credentials)?.client else {
            throw PlainHTTPConsentRequired(urls: urls.filter { !plainHTTPConsent.allows($0) })
        }
        // Round 28 O1 fix round 2 (security SN5): the sign-in ends by the login deadline whatever the transport does.
        let login = try await withReachabilityDeadline(Self.loginDeadline) { try await client.connect() }
        try store.save(endpoint: endpoint, credentials: credentials)
        savedSessionAwaitingConsent = nil
        reconnectTask = nil
        sessionGeneration += 1
        libraryEdits.reset()
        advertisedExtensions = nil
        isWaitingForUnlock = false
        stopObservingUnlock()
        ArtworkCache.shared.removeAll()
        ArtworkReloads.shared.reset()   // P4: nothing reloaded carries over to another sign-in
        session = Session(client: client, endpoint: endpoint, credentials: credentials,
                          activeBase: base, isAdmin: login.isAdmin)
        box.set(client)
        scrobbleQueueBelongs(to: navidromeScope)   // another account's queued plays never go to this one
        noteReachable()
        // Y3: the main library, before anything is listed. Awaited (fix round 1 kept it so): a read left running
        // after sign-in would interleave with whatever the caller sends next.
        await refreshMusicFolders()
        startMatchIndex()
        startDownloads()
        rebuildRunner()
    }

    /// Stops playback, forgets the server and clears the Keychain, recent searches, every Lidarr's requests and the
    /// ledgers with nothing open (`Ledger.forgetFinished`). Keeps the change log.
    func signOut() {
        let retiring = runner, doomed = requestStore
        let signedOutScope = navidromeScope   // R24A fix round 1 (I1): Discover's per-account keys go after `session = nil`
        sleepTimer.cancel()
        queueBuilder.cancel()   // Round 27 A (D307): nothing more is added to the queue
        player.play([], startAt: 0)
        keepPlaying.forget(signingOut: true)   // R41 A4 (D618): its file goes with Home's folder below
        playbackHint = nil
        if let navidromeScope {
            findsStore.clear(navidromeScope: navidromeScope)
            appDefaults.removeObject(forKey: Self.playedFindsKey(navidromeScope))
            appDefaults.removeObject(forKey: Self.findsLibraryKey(navidromeScope))
            appDefaults.removeObject(forKey: Self.musicFoldersKey(navidromeScope))
            appDefaults.removeObject(forKey: Self.autoMainLibraryKey(navidromeScope))
            appDefaults.removeObject(forKey: Self.lidarrLibrariesKey(navidromeScope))
            appDefaults.removeObject(forKey: Self.playlistShowKey(navidromeScope))   // R22P (D180)
            for key in [Self.discoverPlaylistsKey, Self.discoverLibrariesKey, Self.aurralSongsKey, Self.discoverClaimsKey] {   // Y6 fix M7; R24A (D204)
                appDefaults.removeObject(forKey: key(navidromeScope))
            }
            let prefix = Self.findSongIdsKeyPrefix + navidromeScope + "."
            for key in appDefaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
                appDefaults.removeObject(forKey: key)
            }
        }
        startsWhenLanded = []
        findIdsCache = nil
        scrobbles.clearQueue()   // before the finds are forgotten: nothing queued is judged without them (D29)
        forgetScrobbleQueueAccount()
        findsIdentity.forgetAccount()
        findSongs = []
        lettingGoSongIds = []
        playedFinds = []
        eraseArtwork(scope: navidromeScope)   // P4
        stopDownloads(erase: true)
        store.clear()
        session = nil
        libraryEdits.reset()
        songActions.forget()   // round 14 A3
        letGo.forget()   // round 15 C3 (the file goes with the requests: RequestStore.eraseAll)
        PopularSongsCache.removeAll(root: dataDirectory)   // R3
        forgetLidarrTopSongs()   // Round 26 K2 (D263): the saved Top songs and the session's reads
        forgetLyrics()   // Round 27 L (D310): the kept lyrics and the read under way
        advertisedExtensions = nil
        reconnectTask = nil
        noteReachable()   // nothing to reach; the next session starts online
        isWaitingForUnlock = false
        stopObservingUnlock()
        box.set(nil)
        ArtworkCache.shared.removeAll()
        forgetHomeShelves()
        forgetFlowPlays()   // Round 27 H (D297): the file goes with Home's folder above
        forgetOutsideArt()   // B1
        stopMatchIndex(erase: true)
        forgetLidarrPermissions()
        lidarrStore.clear()
        lidarr = nil
        lidarrSetup = nil
        lidarrStatus = nil
        disconnectSlskd()   // R23 (D192)
        disconnectAudioMuse()   // R41 A2 (D605)
        forgetAllSuggestions()   // R41 A3 (D608)
        // Round 29 E1 (D378): everything, Navidrome kept beside Aurral only too (`store.clear()` above)
        librarySource.navidromeBeside = nil
        librarySource.refused = false
        librarySource.refusedLogin = nil
        librarySource.busyUntil = nil
        librarySource.busyWake?.cancel()
        forgetLibrarySourceChoices()   // fix round 1 (task I3): no stale Aurral-only choice for a later sign-in
        // Round 29 E1 end
        // Round 29 E3
        forgetMirrorLedger(scope: signedOutScope)   // D389: the mirror's list and the flow-song note's mark
        // Round 29 E3 end
        rebuildRunner()
        forgetDiscover(scope: signedOutScope)   // Y6; R24A fix round 1 (I1): with the account's scope
        RecentSearches(defaults: appDefaults).clear()   // shared with the car
        // Every Lidarr's requests, and the ledgers with nothing open, now. Never the change log (the owner's undo map).
        let data = dataDirectory
        RequestStore.eraseAll(in: data)
        Ledger.forgetFinished(in: data)
        // Again once the old runner has stopped (a save under way may have rewritten its file), unless a newer
        // session has started meanwhile: its files are never touched.
        sessionGeneration += 1
        let generation = sessionGeneration
        Task { [weak self] in
            await retiring?.stop()
            guard let self, self.sessionGeneration == generation else { return }
            await doomed?.erase()
            guard self.sessionGeneration == generation else { return }
            RequestStore.eraseAll(in: data)
            Ledger.forgetFinished(in: data)
        }
    }

    // MARK: - Requests with failover

    // Round 28 O1
    /// Runs `op` against the current client. On a connection error, re-probes the addresses, moves
    /// to the first that answers (rebuilding the client and the player's stream URLs) and retries once.
    /// Round 28 O1 (owner, 2026-11-15, D325): a server-path failure (502/503/504/511, a non-Subsonic answer, a refused
    /// redirect) is handled like a connection error; any answer from the library ends "suspect"; automatically offline
    /// nothing is asked (D328).
    func request<T: Sendable>(_ op: @Sendable (NavidromeClient) async throws -> T) async throws -> T {
        // A reconnect under way (a resumed launch, a failover) is about to replace the client: use its result, so
        // the client it retires never logs in on its own (O3).
        try requireNotForcedOffline()   // Task 14: Offline mode On sends nothing
        try requireNotAutomaticallyOffline()
        try requireLibraryAskable()   // Round 29 E1 (D378, D382, D383)
        if let pending = reconnectTask { _ = await pending.value }
        guard let client = session?.client else { throw NavidromeError.noReachableServer }
        do {
            return try noteLibraryAnswered(noteLocalSuccess(await op(client)))
        } catch where Self.isConnectionError(error) || Self.isServerPathFailure(error) {
            guard await reconnect(rebuildAlways: false), let retry = session?.client else {
                try rethrowAuthRejection()   // the server answered and refused the login: say so, don't go offline
                if session?.client === client { noteUnreachable() }   // not a session that has since changed
                throw error
            }
            return try noteLibraryAnswered(noteLocalSuccess(await op(retry)))
        } catch {
            noteHubRefusal(error)   // Round 43 I2 (D660): a refusal through a Magpie server asks `me` again
            noteLibraryAnswer(in: error)   // a Subsonic error is an answer (D325)
            noteLibraryBusy(error)   // Round 29 E1 (D382): a 429 is an answer too, and waits
            noteLibraryRefused(error)   // Round 29 E1 (D378): Aurral refused the password: signed out, not a switch
            throw libraryError(error)   // Round 29 E1 fix round 1 (I5): pages say "signed out" in Aurral only
        }
    }

    /// Runs `op` once, for a write that isn't safe to repeat (a playlist edit: round 11 review fix I1). On a
    /// connection error it still moves to an address that answers, for what comes next, but never sends `op` again:
    /// the request may have arrived and only the reply been lost. The caller reads back to learn what happened.
    /// Round 28 O1 (D325): the same for a server-path failure; still never a resend.
    func requestOnce<T: Sendable>(_ op: @Sendable (NavidromeClient) async throws -> T) async throws -> T {
        try requireNotForcedOffline()
        try requireNotAutomaticallyOffline()
        try requireLibraryAskable()   // Round 29 E1 (D378, D382, D383)
        if let pending = reconnectTask { _ = await pending.value }
        guard let client = session?.client else { throw NavidromeError.noReachableServer }
        do {
            return try noteLibraryAnswered(noteLocalSuccess(await op(client)))
        } catch where Self.isConnectionError(error) || Self.isServerPathFailure(error) {
            if await !reconnect(rebuildAlways: false) {
                try rethrowAuthRejection()
                if session?.client === client { noteUnreachable() }
            }
            throw error
        } catch {
            noteHubRefusal(error)   // Round 43 I2 (D660)
            noteLibraryAnswer(in: error)
            noteLibraryBusy(error)   // Round 29 E1 (D382)
            noteLibraryRefused(error)   // Round 29 E1 (D378)
            throw libraryError(error)   // Round 29 E1 fix round 1 (I5)
        }
    }
    // Round 28 O1 end

    // Round 29 E1
    /// Aurral only's library can't be asked now: signed out by Aurral or waiting for consent (the sign-in error; nothing
    /// sent, D378, D383), or busy until its `Retry-After` (D382: an answer, never offline).
    func requireLibraryAskable() throws {
        if let block = libraryBlock { throw LibraryBlocked(block: block) }   // fix round 1 (I5): pages say why
        if isLibraryBusy, let until = librarySource.busyUntil {
            let left = Int(exactly: max(1, until.timeIntervalSince(librarySource.now()).rounded(.up))) ?? 1
            throw NavidromeError.busy(retryAfter: left)
        }
    }
    // Round 29 E1 end

    /// T3: a request to a home address worked, so the Local Network setting is on (fix M1: only an IP literal or a
    /// `.local` name proves it; a single-label name may have gone over Tailscale).
    private func noteLocalSuccess<T>(_ value: T) -> T {
        if let base = session?.activeBase, ServerAddress.provesLocalNetworkAccess(base) { localNetwork.noteLocalSuccess() }
        return value
    }

    nonisolated static func isConnectionError(_ error: Error) -> Bool {
        if let e = error as? NavidromeError { return e == .noReachableServer }
        guard let e = error as? URLError else { return false }
        return [.timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed,
                .notConnectedToInternet, .internationalRoamingOff, .cannotLoadFromNetwork].contains(e.code)
    }

    /// Single-flight. Returns true when the session is on an address that answers.
    @discardableResult
    func reconnect(rebuildAlways: Bool) async -> Bool {
        await startReconnect(rebuildAlways: rebuildAlways).value
    }

    /// The reconnect under way, or a new one; `reconnectTask` is set before this returns.
    @discardableResult
    private func startReconnect(rebuildAlways: Bool) -> Task<Bool, Never> {
        if let task = reconnectTask { return task }
        reconnectGeneration += 1
        let generation = reconnectGeneration
        // Main-actor isolated: it starts after `reconnectTask` is set, and clears it before anyone sees the result.
        let task = Task { [weak self] () -> Bool in
            guard let self else { return false }
            let ok = await self.performReconnect(rebuildAlways: rebuildAlways)
            if self.reconnectGeneration == generation { self.reconnectTask = nil }
            return ok
        }
        reconnectTask = task
        return task
    }

    private func performReconnect(rebuildAlways: Bool) async -> Bool {
        guard let old = session, !isForcedOffline else { return false }   // Offline mode On: no probe, no login
        var reached: URL?
        for base in libraryBases(old) where await probe(base) == nil {   // T2 fix C1; Round 29 E1 (D383)
            reached = base
            break
        }
        guard let base = reached else {
            if session?.client === old.client { reconnectFailed() }   // counts towards Automatic going offline
            return false
        }
        // Round 29 E1 (D378, D383): Aurral only signed out or awaiting consent: the address answers; nothing is signed in.
        if old.source == .aurralOnly, libraryBlock != nil {
            noteReachable()
            return true
        }
        // Round 29 E1 end
        // A blip; the same address answers again. While suspect, a ping isn't enough: the login must work too (B).
        if base == old.activeBase, !rebuildAlways, !reachability.machine.isDown {   // Round 28 O1 fix round 1 (task M1)
            noteReachable()
            return true
        }
        guard let client = makeClient(Self.preferring(base, in: old.endpoint), old.credentials, source: old.source)?.client,
              let login = await reconnectLogin(client, replacing: old.client) else { return false }
        guard let current = session, current.client === old.client else { return false }   // signed out/in meanwhile
        session = Session(client: client, endpoint: old.endpoint, credentials: old.credentials,
                          activeBase: base, isAdmin: login.isAdmin, source: old.source)   // Round 29 E1: its source
        box.set(client)
        if base != old.activeBase {
            Log.logger("session").info("switched server address")
            player.urlsInvalidated()
        }
        noteReachable()
        return true
    }

    /// When the current song fails to stream, check whether another address answers.
    private func watchPlaybackErrors() {
        errorWatch = Task { [weak self, player] in
            let errors = Observations { @MainActor in player.lastError }
            for await error in errors where error != nil {
                guard let self else { return }
                guard self.session != nil else { continue }
                await self.streamCouldNotConnect()   // Round 28 O1 (D325): at most one check each 5 s
            }
        }
    }

    /// Nil when `base` answers `/rest/ping` with 2xx and a Subsonic answer (security H2: a router or captive
    /// portal that answers 200 to anything never gets the password); otherwise the error (URLError, HTTP
    /// status, or `unexpectedResponse`).
    func probe(_ base: URL) async -> Error? {
        guard let url = ServerEndpoint(bases: [base]).url(base, path: "rest/ping", query: [
            URLQueryItem(name: "v", value: "1.16.1"), URLQueryItem(name: "c", value: "Magpie"),
            URLQueryItem(name: "f", value: "json"),
        ]) else { return URLError(.badURL) }
        do {
            // Round 28 O1 fix round 1 (security M2): capped at 16 KiB, and over by `probeDeadline` whatever the transport does.
            let transport = probeTransport, request = URLRequest(url: url)
            let (data, response) = try await withReachabilityDeadline(Self.probeDeadline) {
                try await transport.send(request, maxBytes: NavidromeClient.pingMaxBytes)
            }
            // Round 28 O1 fix round 1 end
            guard (200..<300).contains(response.statusCode) else { return NavidromeError.http(status: response.statusCode) }
            guard SubsonicPing.isServerAnswer(data) else { return NavidromeError.unexpectedResponse }
            reachability.serverPingAt = reachability.clock.now()   // Round 28 O1 fix round 2 (SN6): a bare ping answered as the library
            return nil
        } catch {
            return error
        }
    }

    /// T2 fix C1: the client only ever knows the addresses credentials may go to, so its login, failover, stream
    /// and artwork URLs can't reach any other. Nil when none remains; otherwise the client and its first address.
    // Round 29 E1
    /// Round 29 E1 (D369, D383): Aurral only's client is D's Aurral flavour, on the addresses the Aurral password may
    /// go to (`aurralAllows`).
    private func makeClient(_ endpoint: ServerEndpoint, _ credentials: NavidromeCredentials,
                            source: LibrarySource = .navidrome) -> (client: NavidromeClient, first: URL)? {
        let bases = source == .aurralOnly ? endpoint.bases.filter(aurralAllows) : sendableBases(endpoint)
        guard let first = bases.first else { return nil }
        let flavour: LibraryFlavour = source == .aurralOnly
            ? .aurral(username: credentials.username, password: credentials.password) : .navidrome
        return (NavidromeClient(endpoint: ServerEndpoint(bases: bases), credentials: credentials, transport: transport,
                                flavour: flavour), first)
    }

    /// D381, D383: the addresses a session's reconnect probes: Aurral only's where the Aurral password may go.
    private func libraryBases(_ s: Session) -> [URL] {
        s.source == .aurralOnly ? s.endpoint.bases.filter(aurralAllows) : sendableBases(s.endpoint)
    }
    // Round 29 E1 end

    /// The same addresses with `base` first, so the client tries the one that just answered.
    nonisolated static func preferring(_ base: URL, in endpoint: ServerEndpoint) -> ServerEndpoint {
        ServerEndpoint(bases: [base] + endpoint.bases.filter { $0 != base })
    }

    // MARK: - Match index

    /// Loads the last snapshot for this server and account, then rebuilds the index in the background.
    /// Never blocks the UI; search uses whatever index is complete.
    /// A connection error during the refresh goes through `request`'s failover like any other request.
    private func startMatchIndex() {
        stopMatchIndex(erase: false)
        guard let s = session else { return }
        let url = matchIndexDirectory.map {
            MatchIndexStore.snapshotURL(server: s.endpoint.bases[0].absoluteString, user: s.username, in: $0)
        }
        let store = MatchIndexStore(fileURL: url)
        matchIndex = store
        let fetch = songPages(for: s)
        matchIndexTask = Task {
            await store.loadSnapshot()
            guard !Task.isCancelled else { return }
            do {
                try await store.refresh(fetchPage: fetch)
            } catch {
                Log.logger("matchindex").error("refresh failed: \(Log.category(of: error), privacy: .public)")
            }
        }
    }

    /// `/api/song` pages for this session, through `request`'s failover.
    private func songPages(for s: Session) -> MatchIndexStore.PageFetcher {
        let endpoint = s.endpoint, user = s.username
        return { [weak self] start, end in
            // Never fill this account's index from another session (signed out or in meanwhile).
            guard let self, await self.isSignedIn(to: endpoint, as: user) else { throw CancellationError() }
            let libraries = await self.matchIndexLibraries   // Y3: the main library and Finds, never Discover's
            return try await self.request { try await $0.songsPage(start: start, end: end, libraries: libraries) }
        }
    }

    /// Rebuilds the match index now (a request's song may have landed). Shares a refresh already running.
    func refreshMatchIndex() async throws {
        guard let s = session, let store = matchIndex else { return }
        try await store.refresh(fetchPage: songPages(for: s))
    }

    private func isSignedIn(to endpoint: ServerEndpoint, as user: String) -> Bool {
        session?.endpoint == endpoint && session?.username == user
    }

    /// Waits for the current load-and-refresh to finish (tests).
    func matchIndexSettled() async { await matchIndexTask?.value }

    private func stopMatchIndex(erase: Bool) {
        matchIndexTask?.cancel()
        matchIndexTask = nil
        if erase, let store = matchIndex { Task { await store.erase() } }
        matchIndex = nil
    }

    // MARK: - Lidarr

    /// The connected Lidarr's instance (`LidarrClient.instanceScope`: address + API key), if any.
    /// Read from the saved connection, not `lidarrClient`: nothing is sent, and it stays known while consent is pending.
    var lidarrScope: String? {
        lidarr.map { LidarrClient(base: $0.base, apiKey: $0.apiKey, transport: transport,
                                  instanceScope: hubCarriedLidarrScope).instanceScope }   // Round 43 I2 (D692)
    }

    /// Security M3: the write switch and the setup belong to one Lidarr. Disconnect and sign-out forget both,
    /// so the next Lidarr starts with writes off and is set up afresh.
    func forgetLidarrPermissions() {
        if let scope = lidarrScope {
            gateDefaults.removeObject(forKey: LidarrWriteGate.enabledKey(scope: scope))
            gateDefaults.removeObject(forKey: LidarrWriteGate.monitoringChangesKey(scope: scope))   // R24H fix round 1 I3
            forgetMissingAlbums(scope: scope)   // Round 27 R (D291)
            Ledger.forgetMonitoring(otherThan: scope, in: dataDirectory)   // R24H fix round 3 H-L6
            setupStore.clear(scope: scope)
            findsStore.clear(lidarrScope: scope)
        }
        findsSetup = nil
        gateDefaults.removeObject(forKey: LidarrWriteGate.enabledDefaultsKey)   // unscoped switch of older builds
        changesAllowed = false
    }

    /// H4: this build's App Transport Security would refuse plain http to `url`.
    func atsBlocks(_ url: URL) -> Bool {
        ServerAddress.atsBlocksPlainHTTP(url, allowsArbitraryLoads: atsAllowsArbitraryLoads)
    }

    nonisolated static func atsError(_ url: URL) -> URLError {
        URLError(.appTransportSecurityRequiresSecureConnection, userInfo: [NSURLErrorFailingURLErrorKey: url])
    }

    /// Whether the app's Info.plist allows arbitrary loads with nothing that makes iOS ignore it (every build, T2).
    nonisolated static func bundleAllowsArbitraryLoads(_ bundle: Bundle = .main) -> Bool {
        allowsArbitraryLoads(ats: bundle.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any])
    }

    /// B2: an ATS dictionary allows plain http anywhere only with arbitrary loads and none of the keys that make
    /// iOS ignore it (local networking, web content, media).
    nonisolated static func allowsArbitraryLoads(ats: [String: Any]?) -> Bool {
        guard let ats else { return false }
        return ats["NSAllowsArbitraryLoads"] as? Bool == true && ats["NSAllowsLocalNetworking"] == nil
            && ats["NSAllowsArbitraryLoadsInWebContent"] == nil && ats["NSAllowsArbitraryLoadsForMedia"] == nil
    }

    /// Owner consent to plain http per address (security H2), kept with the app's settings.
    /// Round 43 I2 (D662): in Magpie server mode every address is the server's, so its own consent (per address, the secret
    /// `hubPassword`) is the one asked.
    var plainHTTPConsent: PlainHTTPConsent { hub.box.isActive ? hubPasswordConsent : PlainHTTPConsent(defaults: appDefaults) }

    /// The owner said yes to sending credentials unencrypted to these addresses.
    func allowPlainHTTP(_ urls: [URL]) {
        plainHTTPConsent.grant(urls)
        plainHTTPConsentRevision += 1
    }

    /// A client for the connected Lidarr, if any. T2 fix round 2: nil while its address is plain http to a public
    /// host without consent (a reinstall), so no path can send the API key there (`lidarrAwaitingConsent`).
    var lidarrClient: LidarrClient? {
        guard !lidarrStepsAside else { return nil }   // Round 29 E4 (D391): in Aurral only nothing is sent to Lidarr
        guard let lidarr, plainHTTPConsent.allows(lidarr.base) else { return nil }
        if hubCarriedLidarrScope != nil, !hub.meConfirmed { return nil }   // S43 M1 (D685): no write on a saved `me`
        return LidarrClient(base: lidarr.base, apiKey: lidarr.apiKey, transport: transport,
                            instanceScope: hubCarriedLidarrScope)   // Round 43 I2 (D692): the carried ledger, while proven
    }

    /// Checks the address and key (`/system/status`), reads the setup (audit, no writes) and saves the
    /// connection to the Keychain. Throws `LidarrError.unauthorized` for a wrong key, or the URL error.
    /// A newly connected Lidarr always starts with "Allow Magpie to change Lidarr" off (security M3).
    func connectLidarr(base: URL, apiKey: String) async throws -> LidarrAudit {
        if atsBlocks(base) { throw Self.atsError(base) }   // H4: named before trying
        // Security H2: the API key never goes over plain http to a public address without the owner's say-so.
        guard plainHTTPConsent.allows(base) else { throw PlainHTTPConsentRequired(urls: [base]) }
        let connection = LidarrConnection(base: base, apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        let client = LidarrClient(base: connection.base, apiKey: connection.apiKey, transport: transport)
        _ = try await client.status()
        let audit = await LidarrAudit.run(client)
        // A-M4: the audit read `client`, and `connection` is what is saved and adopted into below (the ids belong to it).
        try lidarrStore.save(connection)
        if lidarr != nil { forgetLidarrPermissions() }   // the one being replaced
        lidarr = connection
        let scope = client.instanceScope
        gateDefaults.removeObject(forKey: LidarrWriteGate.enabledKey(scope: scope))
        changesAllowed = false
        lidarrStatus = audit
        lidarrSetup = setupStore.load(base: connection.base, scope: scope)
        adoptOnlyRoot(audit)
        adoptFindTag(audit)
        adoptLosslessProfile(audit)
        await adoptFoundSetUp(audit, from: client, scope: scope)   // Round 36 F1 (D561): another device's, by reads
        rebuildRunner()
        return audit
    }

    /// The connected Lidarr's setup, read again. Nil when not connected.
    func lidarrAudit() async -> LidarrAudit? {
        guard let client = lidarrClient else { return nil }
        let scope = lidarrScope
        let audit = await LidarrAudit.run(client)
        // Final fix 2 A-M4: only into the Lidarr it read. Another one connected (or none) meanwhile: adopt nothing.
        if lidarrClient != nil, lidarrScope == scope {
            lidarrStatus = audit
            adoptOnlyRoot(audit)
            adoptFindTag(audit)
            adoptLosslessProfile(audit)
            await adoptFoundSetUp(audit, from: client, scope: scope)   // Round 36 F1 (D561): another device's, by reads
        }
        return audit
    }

    func disconnectLidarr() {
        forgetLidarrPermissions()
        lidarrStore.clear()
        lidarr = nil
        lidarrSetup = nil
        lidarrStatus = nil
        rebuildRunner()
    }

    // MARK: - Search

    /// Library search merged with what's outside it: Lidarr (its artists and albums, and its albums' songs, with
    /// ListenBrainz as the songs' backup) and Aurral 2.13's search, when set up (round 14). Built per search so it
    /// follows the current session, connections and match index.
    /// - Parameters:
    ///   - libraryTimeout: the library search's deadline (CarPlay passes a longer one).
    ///   - sourceTimeout: each outside source's deadline (CarPlay passes a shorter one).
    func mergedSearch(libraryTimeout: Duration = MergedSearch.libraryTimeout,
                      sourceTimeout: Duration = MergedSearch.sourceTimeout) -> MergedSearch {
        // Round 14 (A5): which outside sources this setup has (AppModel+CombinedSearch).
        let (sources, outsideMore) = outsideSearchSources(sourceTimeout: sourceTimeout)
        let index = matchIndex
        return MergedSearch(
            // Round 12 (Y1): the whole query and its splits, each a paged search3 (`LibraryQuery` carries it all).
            libraryPage: { [weak self] q in
                guard let self else { throw NavidromeError.noReachableServer }
                return try await self.request {
                    try await $0.search(q.text, songCount: q.songCount, albumCount: q.albumCount, artistCount: q.artistCount,
                                        songOffset: q.songOffset, albumOffset: q.albumOffset, artistOffset: q.artistOffset)
                }
            },
            pageSize: SearchPageSize.override(appDefaults),
            libraryTimeout: libraryTimeout,
            sources: sources,
            outsideMore: outsideMore,
            index: { await index?.index ?? .empty })
    }

    /// The one MusicBrainz client (1 request per second across the whole app), made on first use.
    /// Try (A8), the outside artist and album pages (R19) and Search's album tracklists (round 14, D95: at most three
    /// releases a search, after Lidarr answered) use it; never one call per search row.
    var musicBrainz: MusicBrainzClient {
        // Round 43 I2 (D660): one client per mode (its 1-a-second turn kept within each).
        if let kept = musicBrainzClient, musicBrainzHubBase == hubBase { return kept }
        musicBrainzHubBase = hubBase
        let client = MusicBrainzClient(transport: transport, userAgent: MusicBrainzClient.userAgent(version: Self.marketingVersion),
                                       hubBase: hubBase)   // Round 43 I2 (D660): through the Magpie server in that mode
        musicBrainzClient = client
        return client
    }

    // MARK: - Library helpers

    /// Identifies the server and account cover art belongs to, so cached art never crosses accounts.
    /// Stable across address failover (same server, different route).
    var artworkScope: String? {
        guard let s = session else { return nil }
        if let hubScope = hubArtworkScope { return hubScope }   // Round 43 I2 (D690): carried, or the server's per instance
        return "\(s.endpoint.bases[0].absoluteString)|\(s.username)"
    }

    func coverArtURL(_ id: String?, size: Int) -> URL? {
        guard let id, !isOffline, libraryURLsAllowed, let client = session?.client else { return nil }   // offline: no artwork request; Round 29 E1 (D383): nor blocked
        return client.coverArtURL(id: id, size: size)
    }

    // play(_:startAt:) and shuffle(_:) live in QueueActions.swift (R12: Ask before replacing the queue).

    /// Whether the server advertises the OpenSubsonic extension `name` (e.g. "songLyrics"). Asks once
    /// per session; a failed ask throws and is retried next time.
    func serverAdvertises(_ name: String) async throws -> Bool {
        if let known = advertisedExtensions { return known.contains(name) }
        let found = try await request { try await $0.extensions() }
        advertisedExtensions = found
        return found.contains(name)
    }
}
