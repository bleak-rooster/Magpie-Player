import Foundation
import MagpieCore
import NavidromeKit
import Observation
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV's settings (plan §5.10). Round 32 T4 (owner, 2026-12-06): filled in:
/// Libraries (Main / Finds, on this TV only), Streaming quality, Count plays (PD17), "Use settings from your
/// iPhone" (the offer once after signing in, and Settings › Your settings) and the refused-sign-in state (§5.11;
/// D478–D482). Everything is kept in the TV's own UserDefaults; nothing here writes to a server.
@MainActor @Observable
final class TVSettingsModel {
    static let qualityKey = TVSettingsKeys.streamingQuality

    let defaults: UserDefaults

    /// PD13: one "Streaming quality" setting, Original by default (no mobile data on a TV). Kept in the TV's own
    /// `UserDefaults`; the player reads it through `TVNowPlayingModel`'s quality box on every stream URL.
    var streamingQuality: StreamQuality {
        didSet { defaults.set(streamingQuality.rawValue, forKey: Self.qualityKey); onQualityChange?(streamingQuality) }
    }

    /// Set by `TVModel`: the player picks a changed quality up for the next stream.
    var onQualityChange: ((StreamQuality) -> Void)?

    // MARK: Round 32 T4

    /// Counts plays (PD17); handed to the player as its scrobbler.
    let plays: TVPlays
    let scrobbling: TVScrobbling
    /// Where snapshots are read from (C1's iCloud store in the app; a fake in tests).
    let snapshots: any TVSnapshotSource

    /// Settings › Count plays (on unless turned off or copied off).
    var countPlays: Bool {
        didSet { defaults.set(countPlays, forKey: TVSettingsKeys.countPlays); updatePlaysRule() }
    }

    /// The copied rule for when a play counts (the phone's default until copied); the player reads it (T3's hook).
    private(set) var scrobbleRule: ScrobbleRule
    /// Home's shelves and Library's rows on this TV (T2 reads them).
    private(set) var layout: TVLayout

    /// The signed-in account's libraries; nil when signed out.
    private(set) var libraries: TVLibraries?
    private(set) var session: TVSavedSession?
    /// The Finds library's songs as last read (complete reads only); nil: not known.
    private var findsSongIds: Set<String>?
    private var client: NavidromeClient?
    /// T2's browsing model, given by `TVModel` at sign-in: settings push the layout and the Finds library into it.
    @ObservationIgnored private weak var library: TVLibraryModel?
    /// Bumped on every session change: a read finishing after it changes nothing.
    private var generation = 0

    /// §5.11: the server refused the saved sign-in ("Sign In Again").
    private(set) var signInRefused = false

    /// "Use settings from your iPhone?" waiting to be answered (shown once after signing in when a snapshot exists).
    var offer: TVSnapshotOffer?
    /// Settings › Your settings: what the last read found.
    private(set) var copyRow = TVCopySettingsRow(lookup: .none)
    /// "Settings copied." after a copy, until the row is read again.
    private(set) var copied = false

    /// Fix round 1 (M3): how long after signing in a snapshot arriving from iCloud still brings the offer (C1's 60 s).
    let offerWait: Duration
    /// The store's change observation while `offerWait` runs.
    @ObservationIgnored private var offerWatch: AnyObject?

    init(defaults: UserDefaults, snapshots: any TVSnapshotSource = TVSettingsModel.standardSnapshots(),
         offerWait: Duration = .seconds(60)) {
        self.defaults = defaults
        self.snapshots = snapshots
        self.offerWait = offerWait
        streamingQuality = defaults.string(forKey: Self.qualityKey).flatMap(StreamQuality.init(rawValue:)) ?? .original
        countPlays = defaults.object(forKey: TVSettingsKeys.countPlays) as? Bool ?? true
        scrobbleRule = defaults.data(forKey: TVSettingsKeys.scrobbleRule)
            .flatMap { try? JSONDecoder().decode(ScrobbleRule.self, from: $0) }?.normalised() ?? .standard
        layout = TVLayout.read(defaults) ?? .standard
        plays = TVPlays(pending: TVPendingPlays(defaults: defaults))
        scrobbling = TVScrobbling(plays: plays)
    }

    // MARK: - Session

    /// Round 32 T4 hook target (`TVModel.apply` and `signOut`): the account's libraries, counting plays on its server,
    /// and the settings offer once after signing in.
    func sessionChanged(_ saved: TVSavedSession?, client: NavidromeClient?, library: TVLibraryModel? = nil) {
        if let library { self.library = library }
        generation += 1
        session = saved
        self.client = client
        findsSongIds = nil
        signInRefused = false
        offer = nil
        offerWatch = nil
        guard let saved, let client, let scope = TVAccountScope.scope(saved) else {
            libraries = nil
            plays.setSender(nil, account: nil)
            plays.update(.none)
            pushFindsAndLayout()
            defaults.removeObject(forKey: TVSettingsKeys.offerAnswered)   // the next sign-in offers again
            return
        }
        libraries = TVLibraries(defaults: defaults, accountScope: scope)
        plays.setSender(client, account: scope)
        pushFindsAndLayout()
        updatePlaysRule()
        let generation = generation
        Task { await self.readLibraries(generation: generation) }
        if !defaults.bool(forKey: TVSettingsKeys.offerAnswered) {
            Task { await self.offerOnce(generation: generation) }
        }
    }

    var accountScope: String? { session.flatMap(TVAccountScope.scope) }

    /// Reads the libraries, then the Finds library's songs, then sends what was waiting.
    func readLibraries(generation: Int) async {
        guard let libraries, let client else { return }
        do {
            try await libraries.load(from: client)
        } catch NavidromeError.badCredentials {
            if generation == self.generation { signInRefused = true }
            return
        } catch {
            // Offline or refused: the count kept from the last read stands.
        }
        guard generation == self.generation else { return }
        updatePlaysRule()
        await readFindsSongs(generation: generation)
        await plays.drain()
    }

    /// The Finds library's songs, so a song without a library id can be told apart (D29). A partial or failed read
    /// leaves them unknown: such songs aren't counted.
    private func readFindsSongs(generation: Int) async {
        guard let client, let finds = findsLibrary, session?.source == .navidrome else { return }
        let read = try? await client.songs(inLibrary: finds)
        guard generation == self.generation, findsLibrary == finds else { return }
        findsSongIds = read.flatMap { $0.complete ? Set($0.songs.map(\.id)) : nil }
        updatePlaysRule()
    }

    // MARK: - Libraries and Count plays

    var countPlaysRow: TVCountPlaysRow { TVCountPlaysRow(rule: plays.rule) }

    /// D29: the Finds library: Settings › Libraries' choice for this account (or copied from the iPhone) is the TV's
    /// only source (controller ruling); Now Playing (and, with T2, browsing) is given it.
    var findsLibrary: Int? { libraries?.roles.findsLibrary }

    /// Set by `TVModel`: Now Playing's Finds library (`nowPlaying.findsLibraryId`, T3).
    @ObservationIgnored var onFindsLibraryChange: ((Int?) -> Void)?

    // MARK: - Browsing (T2's library model)

    /// What browsing takes from these settings (T2's `TVBrowseLayout`): nil parts until settings were copied (the phone's
    /// defaults); the Playlists choice copied for this account, else browsing's own.
    func browseLayout(current: TVPlaylistShow) -> TVBrowseLayout {
        let stored = TVLayout.read(defaults)
        var show = current
        if let scope = accountScope, defaults.object(forKey: TVSettingsKeys.playlistShow(scope)) != nil {
            show = defaults.bool(forKey: TVSettingsKeys.playlistShow(scope)) ? .yours : .all
        }
        return TVBrowseLayout(
            home: stored.map { OrderedVisibility($0.home.map { .init(item: $0.item, visible: $0.visible) }) },
            library: stored.map { OrderedVisibility($0.library.map { .init(item: $0.item, visible: $0.visible) }) },
            playlistShow: show,
            genres: defaults.data(forKey: TVSettingsKeys.genres).map { GenrePreferences.decode($0) })
    }

    /// Hands the account's Finds library to Now Playing and browsing, and the layout to browsing (at sign-in and launch,
    /// after a copy, after a Libraries choice; nil on sign-out).
    private func pushFindsAndLayout() {
        let finds = findsLibrary
        onFindsLibraryChange?(finds)
        guard let library else { return }
        if session != nil { library.apply(browseLayout(current: library.layout.playlistShow)) }
        if library.findsLibraryId != finds { library.setFindsLibrary(finds) }
    }

    /// Settings › Libraries: kept on this TV only (D480).
    func choose(_ role: TVLibraryRole, for library: Int) {
        guard let libraries else { return }
        let findsBefore = libraries.roles.findsLibrary
        libraries.choose(role, for: library)
        pushFindsAndLayout()
        if libraries.roles.findsLibrary != findsBefore {
            findsSongIds = nil
            updatePlaysRule()
            let generation = generation
            Task { await self.readFindsSongs(generation: generation) }
        }
    }

    func updatePlaysRule() {
        guard let roles = libraries?.roles else { plays.update(.none); return }
        plays.update(TVPlaysRule(countPlays: countPlays, libraryCount: roles.libraryCount,
                                 findsLibrary: findsLibrary, findsSongIds: findsSongIds))
    }

    // MARK: - Settings from your iPhone

    /// Once after signing in: offered only when a snapshot exists. Fix round 1 (M3): remembered only once it was shown
    /// (so a later sign-in or launch asks if it never was); a snapshot that arrives from iCloud within `offerWait` of
    /// signing in still brings it, as C1's phone offer does.
    private func offerOnce(generation: Int) async {
        guard await !tryOffer(generation: generation), generation == self.generation else { return }
        offerWatch = snapshots.observeChanges { [weak self] in
            Task { @MainActor in _ = await self?.tryOffer(generation: generation) }
        }
        let wait = offerWait
        Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, self.generation == generation else { return }
            self.offerWatch = nil
        }
    }

    /// True when nothing more is to be done (offered, already answered, or the session changed).
    private func tryOffer(generation: Int) async -> Bool {
        guard !defaults.bool(forKey: TVSettingsKeys.offerAnswered) else { return true }
        let lookup = await snapshots.newest()
        guard generation == self.generation, session != nil else { return true }
        copyRow = TVCopySettingsRow(lookup: lookup)
        guard case .offer(let found) = lookup, !defaults.bool(forKey: TVSettingsKeys.offerAnswered) else { return false }
        offer = found
        defaults.set(true, forKey: TVSettingsKeys.offerAnswered)
        offerWatch = nil
        return true
    }

    /// Settings › Your settings reads the snapshots again.
    func refreshCopyRow() async {
        let generation = generation
        let lookup = await snapshots.newest()
        guard generation == self.generation else { return }
        copyRow = TVCopySettingsRow(lookup: lookup)
        copied = false
    }

    /// "Use Settings": the snapshot replaces the TV's copies of those settings (PD20). The account check derives a key
    /// (slow by design), so the mapping runs off the main actor.
    func use(_ found: TVSnapshotOffer) async {
        offer = nil
        let scope = accountScope
        let values = found.values
        let mapped = await Task.detached { TVSettingsMapping.map(values, accountScope: scope) }.value
        guard scope == accountScope else { return }   // signed out or switched meanwhile
        TVSettingsMapping.apply(mapped, to: defaults, accountScope: scope)
        reloadFromDefaults()
        copied = true
        let generation = generation
        Task { await self.readFindsSongs(generation: generation) }
    }

    /// "Not Now".
    func declineOffer() {
        offer = nil
    }

    private func reloadFromDefaults() {
        streamingQuality = defaults.string(forKey: Self.qualityKey).flatMap(StreamQuality.init(rawValue:)) ?? .original
        countPlays = defaults.object(forKey: TVSettingsKeys.countPlays) as? Bool ?? true
        scrobbleRule = defaults.data(forKey: TVSettingsKeys.scrobbleRule)
            .flatMap { try? JSONDecoder().decode(ScrobbleRule.self, from: $0) }?.normalised() ?? .standard
        layout = TVLayout.read(defaults) ?? .standard
        if let scope = accountScope {
            libraries = TVLibraries(defaults: defaults, accountScope: scope)
        }
        pushFindsAndLayout()
        findsSongIds = nil
        updatePlaysRule()
    }
}
