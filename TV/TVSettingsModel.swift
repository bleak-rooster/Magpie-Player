import Foundation
import MagpieCore
import Observation
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV's settings (plan §5.10). A stub here; Round 32 T4 owns this file and fills
/// it in: libraries (Main / Finds / Not shown), Count plays (PD17), "Use settings from your iPhone" (C1's snapshot) and
/// About (D478–D482).
@MainActor @Observable
final class TVSettingsModel {
    static let qualityKey = "magpie.tv.streamingQuality"

    let defaults: UserDefaults

    /// PD13: one "Streaming quality" setting, Original by default (no mobile data on a TV). Kept in the TV's own
    /// `UserDefaults`; the player reads it through `TVNowPlayingModel`'s quality box on every stream URL.
    var streamingQuality: StreamQuality {
        didSet { defaults.set(streamingQuality.rawValue, forKey: Self.qualityKey); onQualityChange?(streamingQuality) }
    }

    /// Set by `TVModel`: the player picks a changed quality up for the next stream.
    var onQualityChange: ((StreamQuality) -> Void)?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        streamingQuality = defaults.string(forKey: Self.qualityKey).flatMap(StreamQuality.init(rawValue:)) ?? .original
    }

    // Round 32 T4 hook: libraries, Count plays, settings from your iPhone, About.
}
