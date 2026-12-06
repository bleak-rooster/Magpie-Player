import SwiftUI

/// Round 32 I3 (owner, 2026-12-06; iPad design critique M5, D497): Now Playing shown full screen (a regular-width iPad
/// window) has no sheet to drag down, so a downward swipe on its top bar or its cover closes it, as the phone's sheet
/// does; under Reduce Motion it closes without the slide. The phone's sheet keeps the system's own drag (nothing is
/// added there), and the lyrics, the scrubber and the buttons keep theirs: only a mostly vertical, downward drag of
/// at least `distance` (or one flicked that far) counts.
enum SwipeDownToClose {
    static let distance: CGFloat = 80

    static func closes(translation: CGSize, predictedEnd: CGSize) -> Bool {
        let down = max(translation.height, predictedEnd.height)
        return down >= distance && translation.height > 0 && translation.height > abs(translation.width)
    }

    /// Fix round 1 (I2): whether a page lets the swipe close it.
    /// A page that scrolls takes a downward drag as a scroll, so only one that doesn't is closed by it.
    static func isEnabled(fullScreen: Bool, pageScrolls: Bool) -> Bool { fullScreen && !pageScrolls }
}

extension EnvironmentValues {
    /// Round 32 I3 (D497): Now Playing is shown full screen, not as the phone's sheet.
    @Entry var nowPlayingFullScreen = false
    /// Fix round 1 (I2): Now Playing's page scrolls (accessibility sizes, or the short wide window's fallback).
    @Entry var nowPlayingPageScrolls = false
}

extension View {
    /// A downward swipe here calls `close` on a full-screen page that doesn't scroll (`SwipeDownToClose.isEnabled`,
    /// read from the environment); nothing otherwise.
    func closesOnSwipeDown(close: @escaping () -> Void) -> some View { modifier(SwipeDownToCloseModifier(close: close)) }
}

private struct SwipeDownToCloseModifier: ViewModifier {
    @Environment(\.nowPlayingFullScreen) private var fullScreen
    @Environment(\.nowPlayingPageScrolls) private var pageScrolls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let close: () -> Void

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 20).onEnded { drag in
                guard SwipeDownToClose.closes(translation: drag.translation, predictedEnd: drag.predictedEndTranslation)
                else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = reduceMotion
                withTransaction(transaction, close)
            },
            isEnabled: SwipeDownToClose.isEnabled(fullScreen: fullScreen, pageScrolls: pageScrolls))
    }
}
