import Foundation
import Observation

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, D473): the Siri Remote's scrub on Now Playing, D428's rule on a TV. A swipe
/// on the touch surface moves a marker with the time while the song plays on; a click commits it, or the marker
/// resting `restDelay` without moving commits it; Back cancels it (and with no marker Back is not the scrub's, so it
/// goes back as usual: never trapped). A click on the left or right edge goes back or forward `edgeSkip` seconds: at once
/// with no marker, or moving the marker while one shows. Pure (the remote's recogniser feeds it), so it tests on macOS;
/// the Playback module's `ScrubSession` is the phone's twin (TVCore links no player).
@MainActor @Observable
public final class TVScrub {
    public enum Edge: Sendable { case back, forward }

    /// Where the marker is; nil when the scrubber follows the song.
    public private(set) var marker: TimeInterval?

    /// Plan §5.9: "resting one second commits".
    public static let restDelay: Duration = .seconds(1)
    public static let edgeSkip: TimeInterval = 10

    @ObservationIgnored private let sleep: @Sendable (Duration) async -> Void
    @ObservationIgnored private var rest: Task<Void, Never>?
    /// The song's length the marker was placed against (an edge click keeps inside it).
    @ObservationIgnored private var length: TimeInterval?

    public init(sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// Seconds a swipe of `translation` points moves, when a swipe across the whole surface (`width`) is the whole song.
    public nonisolated static func seconds(forSwipe translation: Double, across width: Double,
                                           duration: TimeInterval) -> TimeInterval {
        guard width > 0, translation.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return translation / width * duration
    }

    /// A swipe moved `seconds` (negative: back) since the last call: the marker moves from where it is, or from the
    /// song's `position` when there is none. A song of unknown length isn't scrubbed by swiping.
    public func swipe(by seconds: TimeInterval, from position: TimeInterval, duration: TimeInterval?,
                      seek: @escaping @MainActor (TimeInterval) -> Void) {
        guard seconds.isFinite, position.isFinite, let duration, duration.isFinite, duration > 0 else { return }
        place(Self.clamp((marker ?? position) + seconds, duration), length: duration, seek: seek)
    }

    /// A click on the left or right edge of the touch surface.
    public func edgeClick(_ edge: Edge, from position: TimeInterval, duration: TimeInterval?,
                          seek: @escaping @MainActor (TimeInterval) -> Void) {
        let step = edge == .forward ? Self.edgeSkip : -Self.edgeSkip
        let usable = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        if let marker {
            place(Self.clamp(marker + step, usable ?? length), length: usable ?? length, seek: seek)
            return
        }
        guard position.isFinite else { return }
        seek(Self.clamp(position + step, usable))
    }

    /// A click (centre or Select): commits the marker. False when there is none (the screen plays or pauses).
    @discardableResult
    public func click(seek: @MainActor (TimeInterval) -> Void) -> Bool {
        guard let t = marker else { return false }
        clear()
        seek(t)
        return true
    }

    /// Back: forgets the marker. False when there is none, so Back goes back as usual.
    @discardableResult
    public func back() -> Bool {
        guard marker != nil else { return false }
        clear()
        return true
    }

    /// Focus left the scrubber or the song changed: the marker goes, nothing is sought.
    public func cancel() { clear() }

    private func place(_ t: TimeInterval, length: TimeInterval?, seek: @escaping @MainActor (TimeInterval) -> Void) {
        marker = t
        self.length = length
        rest?.cancel()
        let sleep = self.sleep
        rest = Task { [weak self] in
            await sleep(Self.restDelay)
            guard !Task.isCancelled, let self, self.marker == t else { return }
            self.click(seek: seek)
        }
    }

    private func clear() {
        rest?.cancel()
        rest = nil
        marker = nil
        length = nil
    }

    private nonisolated static func clamp(_ t: TimeInterval, _ duration: TimeInterval?) -> TimeInterval {
        let low = max(t, 0)
        guard let duration else { return low }
        return min(low, duration)
    }
}
