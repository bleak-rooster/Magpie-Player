import UIKit

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, D475): the Siri Remote's Play/Pause button, taken by the window. A
/// recogniser on the window sees the press before the focused tile, row or button, and cancels it there, so Play/Pause
/// only ever toggles what is playing (nothing queued: nothing) and never starts the focused item, on every tab.
final class TVPlayPauseRemote: UITapGestureRecognizer {
    private let onPress: @MainActor () -> Void
    /// Fix round 1 (M3): who installed it (the app's one model), so each owner adds one and removes its own.
    let owner: ObjectIdentifier?

    init(owner: ObjectIdentifier? = nil, onPress: @escaping @MainActor () -> Void) {
        self.owner = owner
        self.onPress = onPress
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(pressed))
        allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        allowedTouchTypes = []
        cancelsTouchesInView = true
    }

    /// Once per window and owner; the recogniser added, or nil when the window already has the owner's.
    @discardableResult
    static func install(on window: UIWindow, owner: ObjectIdentifier? = nil,
                        onPress: @escaping @MainActor () -> Void) -> TVPlayPauseRemote? {
        let existing = (window.gestureRecognizers ?? []).compactMap { $0 as? TVPlayPauseRemote }
        guard !existing.contains(where: { $0.owner == owner }) else { return nil }
        let recogniser = TVPlayPauseRemote(owner: owner, onPress: onPress)
        window.addGestureRecognizer(recogniser)
        return recogniser
    }

    /// What a recognised press does (tests call it; a tap can't be synthesised in a hosted test).
    func fire() { onPress() }

    @objc private func pressed() {
        guard state == .ended else { return }
        fire()
    }
}
