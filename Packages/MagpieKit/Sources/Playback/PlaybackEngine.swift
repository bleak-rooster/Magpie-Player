import Foundation
import MagpieCore

/// What an engine reports back to `Player`.
public enum EngineEvent: Sendable, Equatable {
    /// The engine moved on to the item with this id (gapless auto-advance or after `setItems`/`next`).
    case itemChanged(UUID)
    /// Playback position of the item with this id; `duration` is nil while unknown (e.g. live
    /// transcodes). Carries the id so a tick buffered from the previous item can be dropped.
    case time(UUID, TimeInterval, duration: TimeInterval?)
    case stalled
    /// Round 41 A4 fix round 1 (I1; D617): the headphones or the car went while nothing was playing. Nothing stops; but what
    /// would have started by itself mustn't, out of the phone's speaker.
    case outputLost
    /// The item with this id can't play. `undecodable`: the file itself is damaged or not audio (a format or decode
    /// error), as opposed to a failure that may pass (an interruption, a media-services reset, the network).
    case failed(UUID, String, undecodable: Bool = false)
    /// The last item the engine holds finished: the entry with this id. `Player` drops one about a list it has since
    /// replaced (a stale end that would otherwise skip songs).
    case ended(UUID)
    /// The engine started or stopped on its own (audio interruption, headphones unplugged).
    case playing(Bool)
}

/// Plays a list of stream URLs. `Player` owns the queue; the engine only sees `(entry id, url)` pairs.
@MainActor
public protocol PlaybackEngine: AnyObject {
    var events: AsyncStream<EngineEvent> { get }
    /// Replaces the engine's list. If the item at `startAt` has the same id *and* URL as the item
    /// playing now, it keeps playing uninterrupted and only the items after it are replaced;
    /// otherwise the engine loads it from the start.
    func setItems(_ urls: [(UUID, URL)], startAt: Int)
    func play()
    func pause()
    func seek(to: TimeInterval)
    func next()
    /// Per-entry volume (ReplayGain), keyed by entry id; applied when an item is enqueued.
    func setVolumes(_ volumes: [UUID: Float])
    /// Overall volume (the sleep timer's fade), on top of the per-entry volumes.
    func setVolume(_ volume: Float)
    /// The URL the engine actually holds for this entry, if it has it enqueued. An enqueued item is kept when
    /// only its URL changed, so this can differ from the URL last sent; nil when unknown.
    func enqueuedURL(for id: UUID) -> URL?
    /// Round 27 P (owner item 11, 2026-11-14): each entry's length as the server's API gives it, keyed by entry id
    /// (unknown lengths left out), sent before `setItems` like the volumes. A converted stream comes chunked with no
    /// length of its own; the engine reads this one to open the next song's stream only near the end (D279).
    func setLengths(_ lengths: [UUID: TimeInterval])
    /// Round 27 P (D277): what the error behind the last `.failed` for this entry said (`PlaybackFailure.cause`);
    /// `.unknown` when the engine can't tell.
    func failureCause(for id: UUID) -> PlaybackFailure.Cause
}

public extension PlaybackEngine {
    func setVolumes(_ volumes: [UUID: Float]) {}
    func setVolume(_ volume: Float) {}
    func enqueuedURL(for id: UUID) -> URL? { nil }
    func setLengths(_ lengths: [UUID: TimeInterval]) {}
    func failureCause(for id: UUID) -> PlaybackFailure.Cause { .unknown }
}

/// Records a play with the server. Sendable so `Player` can call it off the main actor.
public protocol Scrobbler: Sendable {
    func scrobble(_ song: Song, submission: Bool, at: Date?) async throws
}

/// Builds the URL to stream a song from, against whichever server address is active right now.
@MainActor
public protocol StreamURLProvider: AnyObject {
    func streamURL(for song: Song) -> URL
    /// The song untranscoded, for when the server fails to convert it. Nil whenever the song can't be fetched from
    /// the server right now (a local file; offline from Task 14): `Player` tries this fallback before skipping an
    /// unplayable song, so a non-nil answer offline wastes a try.
    func originalURL(for song: Song) -> URL?
    /// Whether `url` already streams the song untranscoded. `Player` takes the fallback only when the URL the song
    /// loaded with isn't original, so a session re-login (new auth salt in the URL) doesn't cause a pointless
    /// fallback and a false hint (an `originalURL` equal to the loaded URL is never a fallback either).
    func isOriginal(_ url: URL) -> Bool
    /// The song's file on the phone failed to play (`undecodable`: the file itself looks damaged). Answers the server
    /// stream to play instead, nil when there is none right now (offline: the song is skipped and its file kept).
    /// `Player` asks once per entry.
    func localFileFailed(_ song: Song, undecodable: Bool) -> URL?
}

public extension StreamURLProvider {
    func originalURL(for song: Song) -> URL? { nil }
    func isOriginal(_ url: URL) -> Bool { false }
    func localFileFailed(_ song: Song, undecodable: Bool) -> URL? { nil }
}
