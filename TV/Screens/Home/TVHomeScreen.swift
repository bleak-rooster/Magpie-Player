import SwiftUI

/// Round 32 T1: Home's placeholder. Round 32 T2 owns this file (plan §5.4; D465–D471).
struct TVHomeScreen: View {
    var body: some View {
        // Round 32 T2 hook: Home's sections.
        TVPlaceholder(title: "Home", line: "Your music will show here.", symbol: "house")
            .accessibilityIdentifier("tv-home")
    }
}
