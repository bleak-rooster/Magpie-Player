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
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var readAt: Date?
    @ObservationIgnored private var generation = 0

    static let savedIdsKey = "magpie.tv.aurral.playlistIds"
    static let pace: TimeInterval = 30

    init(aurral: TVAurral, defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.aurral = aurral
        self.defaults = defaults
        self.now = now
        split = TVDiscoverSplit(savedAurralPlaylistIds: Set(defaults.stringArray(forKey: Self.savedIdsKey) ?? []))
    }

    /// Discover's tab shows only while Aurral is signed in (or asks to sign in again: what was read stays).
    var isShown: Bool { aurral.hasAccount }

    /// Playlists without Aurral's while Aurral is signed in; unchanged otherwise (R4).
    func playlistsShown(_ playlists: [Playlist]) -> [Playlist] {
        aurral.hasAccount ? split.playlistsShown(playlists) : playlists
    }

    /// Aurral signed in, out, or the music server's account changed: what was read goes (the saved ids too, unless
    /// `keepSaved`: a launch's restore keeps them until the first read replaces them).
    func sessionChanged(keepSaved: Bool = false) {
        generation += 1
        reading?.cancel()
        reading = nil
        readAt = nil
        phase = .loading
        if !keepSaved { defaults.removeObject(forKey: Self.savedIdsKey) }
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
        guard let all = try? await playlists() else {
            if generation == self.generation, readAt == nil { phase = .failed }
            return
        }
        guard generation == self.generation else { return }
        split = TVDiscoverSplit(status: status, playlists: all)
        readAt = now()
        phase = .loaded
        defaults.set(split.aurralPlaylistIds.sorted(), forKey: Self.savedIdsKey)
    }
}
