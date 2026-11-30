import Foundation
import MagpieCore
import os
import Playback

/// Round 30 A (owner item 10, 2026-11-30; D401): sits between the player and the scrobble router. Every play the player
/// counts (`submission: true`, the moment the scrobble rule is met; never a find, which the player filters first) is
/// told to `onCounted` before the router sees it, so Quick access follows plays that count whatever Count plays says
/// (Q3 ruled: the router drops the scrobble itself when Count plays is off).
final class CountedPlayTap: Scrobbler, Sendable {
    private let inner: any Scrobbler
    private let handler = OSAllocatedUnfairLock<(@MainActor @Sendable (Song) -> Void)?>(initialState: nil)

    init(_ inner: any Scrobbler) { self.inner = inner }

    /// Set once the app model exists (it owns the player this tap is handed to).
    func setOnCounted(_ onCounted: @escaping @MainActor @Sendable (Song) -> Void) {
        handler.withLock { $0 = onCounted }
    }

    func scrobble(_ song: Song, submission: Bool, at: Date?) async throws {
        if submission, let onCounted = handler.withLock({ $0 }) {
            await onCounted(song)
        }
        try await inner.scrobble(song, submission: submission, at: at)
    }
}
