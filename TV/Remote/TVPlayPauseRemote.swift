import UIKit

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, D475): the Siri Remote's Play/Pause button, taken by the window. A
/// recogniser on the window sees the press before the focused tile, row or button, and cancels it there, so Play/Pause
/// only ever toggles what is playing (nothing queued: nothing) and never starts the focused item, on every tab.
final class TVPlayPauseRemote: UITapGestureRecognizer {
    private let onPress: @MainActor () -> Void

    init(onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(pressed))
        allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        allowedTouchTypes = []
        cancelsTouchesInView = true
    }

    /// Once per window.
    static func install(on window: UIWindow, onPress: @escaping @MainActor () -> Void) {
        guard !(window.gestureRecognizers ?? []).contains(where: { $0 is TVPlayPauseRemote }) else { return }
        window.addGestureRecognizer(TVPlayPauseRemote(onPress: onPress))
    }

    /// What a recognised press does (tests call it; a tap can't be synthesised in a hosted test).
    func fire() { onPress() }

    @objc private func pressed() {
        guard state == .ended else { return }
        fire()
    }
}
