import Foundation
import MagpieCore
import Observation
import Playback
import TVCore

/// Round 33 N1 (owner, 2026-12-08; R5, D510): the current song's lyrics for the TV's Lyrics view, read from the music
/// server (`NavidromeClient.lyrics`, a read) and kept in memory only: the TV writes nothing to disk (PD12). One song
/// at a time: a later song's request wins, so a slow answer for an earlier song (a quick skip) never lands. A song's
/// answer is kept for the rest of the session (up to `keptLimit` songs), so reopening Lyrics doesn't read again; a
/// failure isn't kept, and Try Again reads afresh. Signing in or out forgets everything (`clear`).
@MainActor @Observable
final class TVLyricsLoader {
    enum State: Equatable {
        case loading
        case loaded(TVLyricsContent)
        case failed
    }

    /// The song whose lyrics are shown (or being read); nil: none asked for.
    private(set) var songId: String?
    private(set) var state: State = .loading

    /// Where lyrics come from: the session's client by default (`TVNowPlayingModel`), an in-memory source in tests.
    @ObservationIgnored var fetch: @MainActor (String) async throws -> Lyrics? = { _ in nil }

    /// Songs' answers already read, newest last (memory only).
    static let keptLimit = 20
    @ObservationIgnored private var kept: [(id: String, content: TVLyricsContent)] = []
    /// Fix round 1 (M2): bumped by every load and by `clear`, so only the latest read lands, even one for the same song
    /// asked again after a sign-out and back in (the song id alone can't tell the accounts apart).
    @ObservationIgnored private var generation = 0

    /// Shows `songId`'s lyrics: from memory when already read (unless `fresh`), otherwise read.
    func load(songId: String?, fresh: Bool = false) async {
        generation += 1
        let started = generation
        self.songId = songId
        guard let songId else { state = .loaded(.none); return }
        if !fresh, let hit = kept.last(where: { $0.id == songId }) {
            state = .loaded(hit.content)
            return
        }
        state = .loading
        let result: State
        do {
            result = .loaded(TVLyricsContent(try await fetch(songId)))
        } catch is CancellationError {
            return
        } catch {
            result = .failed
        }
        guard !Task.isCancelled, generation == started else { return }   // a later read or a sign-out meanwhile
        state = result
        if case .loaded(let content) = result {
            kept.removeAll { $0.id == songId }
            kept = Array((kept + [(songId, content)]).suffix(Self.keptLimit))
        }
    }

    /// Sign-in or sign-out: nothing of the old account's lyrics stays.
    func clear() {
        generation += 1   // M2: a read still waiting from before never lands
        kept = []
        songId = nil
        state = .loading
    }
}
