import AurralKit
import Foundation
import MagpieCore
import Observation
import TVCore

/// Round 33 A1 (owner, 2026-12-08, R4): "Aurral playlists and flows are combined together and are distinct to navidrome
/// playlists. Anything from Aurral should be included in the 'Discover' category but not allow for any new downloads"
/// (D515–D517). Discover's state on the TV: one read of Aurral's flows and playlists (`TVAurral.status`) and of the
/// music server's playlist list, told apart by `TVDiscoverSplit` (the phone's rules). Reads only.
///
/// - Discover (its tab) and Playlists (which leaves Aurral's out) share the read: at most one at a time, again only
///   after 30 s unless forced (the phone's `performDiscoverRead` pace).
/// - D185: before Aurral answers, the ids the last read found keep Aurral's out of Playlists (saved in the TV's
///   UserDefaults: playlist ids only, no secret; forgotten with the Aurral sign-in).
/// - A read that fails keeps what was read before; Discover says it isn't answering only when it never read.
/// - Round 34 D1 (owner, 2026-12-08; proposed D525–D529): two more reads, as the phone's `performDiscoverRead` makes:
///   Aurral's bootstrap (the contract and the user) and, on Aurral 3, the music server's native playlist paths
///   (`filePaths`, set by `TVModel`); a failure of either is no evidence, never a failed Discover. D204's claims and
///   D362's old copies are saved beside the ids (item and playlist ids only) and forgotten with them.
@MainActor @Observable
final class TVDiscoverModel {
    enum Phase: Equatable {
        case loading
        case loaded
        /// Aurral or the music server didn't answer, and nothing was read before.
        case failed
        /// Aurral doesn't let this user see flows (403, `accessFlow` off): Discover says so, quietly.
        case notPermitted
    }

    private(set) var phase: Phase = .loading
    private(set) var split: TVDiscoverSplit
    @ObservationIgnored private let aurral: TVAurral
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// The music server's playlists (set by `TVModel`: its signed-in client; empty signed out).
    @ObservationIgnored var playlists: @MainActor () async throws -> [Playlist] = { [] }
    /// Round 34 D1 (D360): each playlist's file path from the music server's native list (`[id: path]`, "" for no file);
    /// nil when it couldn't be read (set by `TVModel`).
    @ObservationIgnored var filePaths: @MainActor () async -> [String: String]? = { nil }
    /// Fix round 1 (F2, F7): who is signed in to the music server (set by `TVModel`; nil signed out).
    @ObservationIgnored var navidromeUsername: @MainActor () -> String? = { nil }
    /// Round 34 D1: Aurral's bootstrap as last read this session (a failed read keeps it; a sign-in or sign-out forgets it).
    @ObservationIgnored private var bootstrap: AurralBootstrap?
    @ObservationIgnored private var reading: Task<Void, Never>?
    private var readAt: Date?
    @ObservationIgnored private var generation = 0

    static let savedIdsKey = "magpie.tv.aurral.playlistIds"
    static let savedClaimsKey = "magpie.tv.aurral.claims"
    static let savedLeftoversKey = "magpie.tv.aurral.leftovers"
    /// R34D1 fix round 2 (N1): the user's own plain playlists proven by an empty path (ids only).
    static let savedUsersOwnPlainKey = "magpie.tv.aurral.ownPlain"
    static let pace: TimeInterval = 30

    /// Round 34 D1: Discover under the All / Yours choice Playlists shares (`TVLibraryModel.layout.playlistShow`).
    func items(for show: TVPlaylistShow) -> [TVDiscoverItem] { split.items(for: show) }

    init(aurral: TVAurral, defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.aurral = aurral
        self.defaults = defaults
        self.now = now
        split = TVDiscoverSplit(savedAurralPlaylistIds: Set(defaults.stringArray(forKey: Self.savedIdsKey) ?? []))
    }

    /// Aurral is signed in (or asks to sign in again: what was read stays): Discover lists its flows and playlists and
    /// Playlists leaves them out. Fix round 1 (controller ruling, tab bar): the Discover tab itself is always there
    /// while signed in, and says how to connect Aurral when this is false.
    var isActive: Bool { aurral.hasAccount }

    /// Aurral asks to sign in again and nothing was read this session (fix round 1, task review M2): Discover shows only
    /// the sign-in-again state.
    var needsSignInOnly: Bool { aurral.state == .needsSignIn && readAt == nil }

    /// Playlists without Aurral's while Aurral is signed in; unchanged otherwise (R4).
    /// Fix round 2 (R1, nothing unreachable): before a read has succeeded this session, the saved ids hide playlists
    /// only while that read is still to come (Aurral signed in, loading); asked to sign in again, or the read failed or
    /// was refused, Discover can't show them, so Playlists keeps them.
    func playlistsShown(_ playlists: [Playlist]) -> [Playlist] {
        guard aurral.hasAccount else { return playlists }
        if readAt == nil, aurral.state != .signedIn || phase != .loading { return playlists }
        return split.playlistsShown(playlists)
    }

    /// Aurral signed in, out, or the music server's account changed: what was read goes (the saved ids too, unless
    /// `keepSaved`: a launch's restore keeps them until the first read replaces them).
    func sessionChanged(keepSaved: Bool = false) {
        generation += 1
        reading?.cancel()
        reading = nil
        readAt = nil
        phase = .loading
        bootstrap = nil
        if !keepSaved {
            for key in [Self.savedIdsKey, Self.savedClaimsKey, Self.savedLeftoversKey, Self.savedUsersOwnPlainKey] {
                defaults.removeObject(forKey: key)
            }
        }
        split = TVDiscoverSplit(savedAurralPlaylistIds: Set(defaults.stringArray(forKey: Self.savedIdsKey) ?? []))
    }

    /// Reads Aurral and the music server again (joins a read under way; `force` ignores the 30 s pace).
    func refresh(force: Bool = false) async {
        guard aurral.state == .signedIn else {
            if aurral.state == .needsSignIn, phase == .loading { phase = readAt == nil ? .failed : .loaded }
            return
        }
        if let reading { return await reading.value }
        if !force, let readAt, now().timeIntervalSince(readAt) < Self.pace { return }
        let generation = generation
        let task = Task { await self.read(generation: generation) }
        reading = task
        await task.value
        if generation == self.generation { reading = nil }
    }

    private func read(generation: Int) async {
        let status: AurralStatus
        do {
            status = try await aurral.status()
        } catch AurralError.notPermitted {
            guard generation == self.generation else { return }
            phase = .notPermitted
            return
        } catch {
            guard generation == self.generation else { return }
            if readAt == nil { phase = .failed }
            return
        }
        // Round 34 D1 (D361): the contract and the user; a failure keeps the one read before (no evidence otherwise).
        // Fix round 1 (F5): only a bootstrap read in this pass says whose items are listed (exact names).
        var fresh = false
        if let read = try? await aurral.bootstrap(), generation == self.generation { bootstrap = read; fresh = true }
        guard let all = try? await playlists() else {
            if generation == self.generation, readAt == nil { phase = .failed }
            return
        }
        // Round 34 D1 (D360): on Aurral 3 only, each playlist's file path (a read; unreadable is no evidence).
        let listsItems = !(status.flows.isEmpty && status.sharedPlaylists.isEmpty && status.othersPlaylists.isEmpty)
        let paths = bootstrap?.isAurral3 == true && listsItems ? await filePaths() : nil
        guard generation == self.generation else { return }
        let evidence = TVDiscoverEvidence(
            bootstrap: bootstrap, bootstrapIsFresh: fresh, paths: paths,
            savedClaims: defaults.dictionary(forKey: Self.savedClaimsKey) as? [String: String],
            savedLeftovers: defaults.dictionary(forKey: Self.savedLeftoversKey) as? [String: String] ?? [:],
            navidromeUsername: navidromeUsername(),
            savedUsersOwnPlain: Set(defaults.stringArray(forKey: Self.savedUsersOwnPlainKey) ?? []))   // fix round 2 (N1)
        readAt = now()
        phase = .loaded
        // Fix round 1 (task review I1; D202, Z1's fail-closed status): a status listing no items at all (the user isn't
        // known, or Aurral answered empty) reassigns nothing and saves nothing: what was read stays.
        // Fix round 2 (R1): but what is left out must be reachable: with no tiles yet (a launch's saved ids), the ids
        // still on the server become Discover tiles of their own (D75's kept tiles); the saved ids stay as they were.
        // Round 37 A (owner, 2026-12-13, D570): a status for the known user that lists nothing is Aurral's answer (all
        // deleted): it is read as any other, so nothing deleted stays a tile.
        guard listsItems || status.userKnown else {
            if split.items.isEmpty {
                split = TVDiscoverSplit(status: status, playlists: all, keeping: split.aurralPlaylistIds, evidence: evidence)
            }
            return
        }
        // Fix round 1 (M3, D75): what an earlier read left out of Playlists stays out while it is still there.
        split = TVDiscoverSplit(status: status, playlists: all, keeping: split.aurralPlaylistIds, evidence: evidence)
        defaults.set(split.aurralPlaylistIds.sorted(), forKey: Self.savedIdsKey)
        // Round 34 D1 (D204, D362): what this read proved, for the next one.
        if let claims = split.provenClaims { defaults.set(claims, forKey: Self.savedClaimsKey) }
        if let leftovers = split.leftovers {
            if leftovers.isEmpty { defaults.removeObject(forKey: Self.savedLeftoversKey) }
            else { defaults.set(leftovers, forKey: Self.savedLeftoversKey) }
        }
        // Fix round 2 (N1): the user's own plain playlists this pass proved (an empty path); kept while paths can't be read.
        if let own = split.usersOwnPlainToSave {
            if own.isEmpty { defaults.removeObject(forKey: Self.savedUsersOwnPlainKey) }
            else { defaults.set(own.sorted(), forKey: Self.savedUsersOwnPlainKey) }
        }
    }
}
