import Foundation

/// Round 42 (owner, 2026-12-17; D630): the Shuffle and Repeat the listener last chose, kept on this device across new
/// plays, relaunches, accounts and servers. Only the mode controls change them (`Player.setShuffled`, `Player.repeatMode`).
public struct PlaybackModes: Equatable, Sendable {
    public var shuffle = false
    public var repeatMode: RepeatMode = .off

    public init(shuffle: Bool = false, repeatMode: RepeatMode = .off) {
        self.shuffle = shuffle
        self.repeatMode = repeatMode
    }
}

/// How a play treats Shuffle (D631): `.remembered` follows the remembered mode (a tapped song or a Play button);
/// `.once` is a Shuffle button: that one play is shuffled and nothing remembered changes.
public enum PlayShuffle: Sendable, Equatable {
    case remembered, once
}

/// Where the remembered modes live: UserDefaults in the apps, memory in tests. A missing or damaged value reads as off.
public struct PlaybackModeStore {
    public var load: () -> PlaybackModes
    public var save: (PlaybackModes) -> Void

    public init(load: @escaping () -> PlaybackModes, save: @escaping (PlaybackModes) -> Void) {
        self.load = load
        self.save = save
    }

    public static let shuffleKey = "playback.shuffle"
    public static let repeatKey = "playback.repeat"

    public static func defaults(_ defaults: UserDefaults) -> PlaybackModeStore {
        PlaybackModeStore(
            load: {
                PlaybackModes(shuffle: defaults.object(forKey: shuffleKey) as? Bool ?? false,
                              repeatMode: (defaults.object(forKey: repeatKey) as? String).flatMap(RepeatMode.init(rawValue:)) ?? .off)
            },
            save: {
                defaults.set($0.shuffle, forKey: shuffleKey)
                defaults.set($0.repeatMode.rawValue, forKey: repeatKey)
            })
    }

    public static func memory(_ initial: PlaybackModes = .init()) -> PlaybackModeStore {
        final class Box { var value: PlaybackModes; init(_ v: PlaybackModes) { value = v } }
        let box = Box(initial)
        return PlaybackModeStore(load: { box.value }, save: { box.value = $0 })
    }
}
