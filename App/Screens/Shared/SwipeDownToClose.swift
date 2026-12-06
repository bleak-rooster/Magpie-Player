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
}

extension EnvironmentValues {
    /// Round 32 I3 (D497): Now Playing is shown full screen, not as the phone's sheet.
    @Entry var nowPlayingFullScreen = false
}

extension View {
    /// A downward swipe here calls `close` while `isEnabled` (a full-screen page); nothing otherwise.
    func closesOnSwipeDown(_ isEnabled: Bool, reduceMotion: Bool, close: @escaping () -> Void) -> some View {
        simultaneousGesture(
            DragGesture(minimumDistance: 20).onEnded { drag in
                guard SwipeDownToClose.closes(translation: drag.translation, predictedEnd: drag.predictedEndTranslation)
                else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = reduceMotion
                withTransaction(transaction, close)
            },
            isEnabled: isEnabled)
    }
}
