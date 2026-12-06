import Foundation
import MagpieCore
import NavidromeKit
import os

/// Round 32 T4 (owner, 2026-12-06): the one call the TV counts plays with: Navidrome's `scrobble` on the TV's own server
/// (PD17; D478). No ListenBrainz client on the TV (PD10): Navidrome may forward plays there itself.
public protocol TVPlaySending: Sendable {
    func scrobble(songId: String, submission: Bool, at: Date?) async throws
}

extension NavidromeClient: TVPlaySending {}

/// Round 32 T4 (owner, 2026-12-06): counts plays on the TV (PD17; D478, D479).
///
/// - A play goes only when `rule` counts it: never a find (D29), nothing while Count plays is off, the libraries aren't
///   read, or several libraries leave the Finds library unknown. Nothing is queued then either.
/// - "Now playing" is best effort, never queued. A play that couldn't go waits in `TVPendingPlays` (≤ 200) and goes,
///   oldest first, on `drain()`: after the next play that goes, and when a session starts. Each waiting play is checked
///   against the rule again before it goes, and only on the account it was heard on.
public final class TVPlays: Sendable {
    private struct State {
        var rule: TVPlaysRule = .none
        var sender: (any TVPlaySending)?
        var account: String?
        var draining = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    public let pending: TVPendingPlays

    public init(pending: TVPendingPlays) {
        self.pending = pending
    }

    public var rule: TVPlaysRule { state.withLock { $0.rule } }
    public var pendingCount: Int { pending.all.count }

    public func update(_ rule: TVPlaysRule) {
        state.withLock { $0.rule = rule }
    }

    /// The signed-in account's client and scope; nil when signed out. Another account's waiting plays are forgotten.
    public func setSender(_ sender: (any TVPlaySending)?, account: String?) {
        state.withLock { $0.sender = sender; $0.account = account }
        pending.keepOnly(account: account)
    }

    public func record(_ song: Song, submission: Bool, at: Date?) async {
        let (rule, sender, account) = state.withLock { ($0.rule, $0.sender, $0.account) }
        guard rule.counts(song), let sender, let account else { return }
        let heard = at ?? .now
        do {
            try await sender.scrobble(songId: song.id, submission: submission, at: submission ? heard : nil)
        } catch {
            if submission {
                pending.append(.init(songId: song.id, libraryId: song.libraryId, listenedAt: heard, account: account))
            }
            return
        }
        if submission { await drain() }
    }

    /// Sends what is waiting, oldest first, stopping at the first failure. One drain at a time.
    public func drain() async {
        let start = state.withLock { s -> (any TVPlaySending, String)? in
            guard !s.draining, let sender = s.sender, let account = s.account else { return nil }
            s.draining = true
            return (sender, account)
        }
        guard let (sender, account) = start else { return }
        defer { state.withLock { $0.draining = false } }
        pending.keepOnly(account: account)
        var done: [TVPendingPlays.Entry] = []
        for entry in pending.all {
            let rule = self.rule
            // Counting stopped, or not known yet whether it is a find: it waits. A sure find is dropped (D29).
            guard rule.blocked == nil else { continue }
            switch rule.findVerdict(entry.song) {
            case .find: done.append(entry); continue
            case .unknown: continue
            case .notFind: break
            }
            do {
                try await sender.scrobble(songId: entry.songId, submission: true, at: entry.listenedAt)
                done.append(entry)
            } catch {
                break
            }
        }
        pending.remove(done)
    }
}
