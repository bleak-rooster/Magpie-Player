import Foundation
import Observation

/// Round 31 (owner, 2026-12-06, D428): one drag on Now Playing's scrubber. The seek used to go only on the slider's
/// "editing ended", which iOS doesn't always send after a drag (in the sheet the touch can end as a cancel), so the
/// thumb stayed where the finger left it and the song played on until a second tap. Now the seek goes on whichever
/// comes first: the drag's end, or the finger resting `settleDelay` without moving. The player shows the target at
/// once and holds it until the song gets there (D396), so after a settle the thumb stays put under a resting finger,
/// and a further move starts a new scrub.
@MainActor @Observable
public final class ScrubSession {
    /// Where the finger has the thumb; nil when the scrubber follows the player.
    public private(set) var value: TimeInterval?

    public static let settleDelay: Duration = .milliseconds(350)

    @ObservationIgnored private let sleep: @Sendable (Duration) async -> Void
    @ObservationIgnored private var settle: Task<Void, Never>?

    public init(sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// The slider says a drag started (nothing to do but forget a settle from before).
    public func begin() {
        settle?.cancel()
        settle = nil
    }

    /// The finger moved the thumb to `t`: shown at once, sought once the finger rests.
    public func move(to t: TimeInterval, seek: @escaping @MainActor (TimeInterval) -> Void) {
        guard t.isFinite else { return }
        value = t
        settle?.cancel()
        let sleep = self.sleep
        settle = Task { [weak self] in
            await sleep(Self.settleDelay)
            guard !Task.isCancelled, let self, self.value == t else { return }
            self.commit(seek)
        }
    }

    /// The slider says the drag ended: seek now (nothing if a settle already did).
    public func end(seek: @MainActor (TimeInterval) -> Void) {
        commit(seek)
    }

    private func commit(_ seek: @MainActor (TimeInterval) -> Void) {
        settle?.cancel()
        settle = nil
        guard let t = value else { return }
        value = nil
        seek(t)
    }
}
